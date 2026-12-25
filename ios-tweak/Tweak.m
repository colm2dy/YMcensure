// YMcensure для нативной Яндекс Музыки (iOS): подменяет звук зацензуренных треков по базе FckCensor.
// Как работает: перехватывает ответы file-info, находит в них треки из списка замен и вместо
// ссылки на звук подставляет ссылку на оригинал (transport "raw", без ключа шифрования).
// Журнал: Документы приложения → YMcensure.log (виден в «Файлах»).
#import <Foundation/Foundation.h>
#import <JavaScriptCore/JavaScriptCore.h>
#import <objc/runtime.h>
#include <unistd.h>
#include <execinfo.h>
#include <signal.h>
#include <fcntl.h>
#include <string.h>
#include <stdio.h>
#include "ParseLib.h"
#include "fishhook.h"
#import "YMCUI.h"
#import "YMCHistory.h"
#import "YMCRevive.h"
#import "YMCExtras.h"
#import <Security/Security.h>

static NSString *const kHandled = @"YMCHandled";
static char kInternalKey;
static NSInteger gApiSeen, gFileInfoSeen;
static BOOL gKeychainOK, gGroupOK, gUrlGuardOK;

#pragma mark - журнал

static dispatch_queue_t LogQueue(void) {
    static dispatch_queue_t q; static dispatch_once_t o;
    dispatch_once(&o, ^{ q = dispatch_queue_create("ymc.log", DISPATCH_QUEUE_SERIAL); });
    return q;
}

static void YMLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void YMLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *text = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    dispatch_sync(LogQueue(), ^{
        NSString *dir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        NSString *path = [dir stringByAppendingPathComponent:@"YMcensure.log"];
        NSFileManager *fm = [NSFileManager defaultManager];
        NSDictionary *at = [fm attributesOfItemAtPath:path error:nil];
        if ([at fileSize] > 512 * 1024) [fm removeItemAtPath:path error:nil];
        NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [NSDate date], text];
        NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!h) { [line writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:nil]; return; }
        [h seekToEndOfFile];
        [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [h closeFile];
    });
}

void YMCLogExt(NSString *text) { YMLog(@"%@", text); }

NSDictionary *YMCDiagnostics(void) {
    return @{@"apiSeen": @(gApiSeen), @"fileInfoSeen": @(gFileInfoSeen),
             @"keychain": @(gKeychainOK), @"group": @(gGroupOK), @"url": @(gUrlGuardOK)};
}


#pragma mark - сеть без перехвата

static NSURLSession *InternalSession(void) {
    static NSURLSession *s; static dispatch_once_t o;
    dispatch_once(&o, ^{
        NSURLSessionConfiguration *c = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        c.protocolClasses = @[];
        c.timeoutIntervalForRequest = 30;
        c.HTTPCookieStorage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
        c.HTTPShouldSetCookies = YES;
        objc_setAssociatedObject(c, &kInternalKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        s = [NSURLSession sessionWithConfiguration:c];
    });
    return s;
}

#pragma mark - список замен

@interface YMCList : NSObject
+ (instancetype)shared;
- (void)start;
- (void)refresh;
- (void)refreshExtra;
- (NSString *)anyURL;
- (NSString *)urlForTrack:(NSString *)tid;
- (NSDictionary *)meta;
@end

@implementation YMCList {
    NSDictionary<NSString *, NSString *> *_map;
    NSDictionary *_meta;
    NSDictionary<NSString *, NSString *> *_extra;
    NSString *_extraCachePath;
    JSContext *_ctx;
    dispatch_queue_t _q;
    NSString *_cachePath;
}

+ (instancetype)shared {
    static YMCList *l; static dispatch_once_t o;
    dispatch_once(&o, ^{ l = [YMCList new]; });
    return l;
}

- (instancetype)init {
    if ((self = [super init])) {
        _q = dispatch_queue_create("ymc.list", DISPATCH_QUEUE_SERIAL);
        NSString *dir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
        _cachePath = [dir stringByAppendingPathComponent:@"ymc_list_v2.json"];
        _extraCachePath = [dir stringByAppendingPathComponent:@"ymc_list_extra.json"];
    }
    return self;
}

- (void)start {
    NSString *cached = [NSString stringWithContentsOfFile:_cachePath encoding:NSUTF8StringEncoding error:nil];
    if (cached.length) [self ingest:cached source:@"кэш" extra:NO];
    NSString *ec = YMCExtraListURL().length ? [NSString stringWithContentsOfFile:_extraCachePath encoding:NSUTF8StringEncoding error:nil] : nil;
    if (ec.length) [self ingest:ec source:@"доп. кэш" extra:YES];
    [self refresh];
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSTimer scheduledTimerWithTimeInterval:600 repeats:YES block:^(NSTimer *t) { [self refresh]; }];
    });
}

- (void)refresh {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:YMCListURL()]
                                                     cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60];
    [[InternalSession() dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *resp, NSError *e) {
        NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)resp statusCode] : 0;
        if (e || code != 200 || !d.length) { YMLog(@"список: не скачался (HTTP %ld, %@)", (long)code, e.localizedDescription);
            YMCNoteList(-1, code ? [NSString stringWithFormat:@"HTTP %ld", (long)code] : @"нет сети"); return; }
        NSString *text = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
        if (!text.length) return;
        [d writeToFile:self->_cachePath atomically:YES];
        [self ingest:text source:@"сеть" extra:NO];
    }] resume];
    [self refreshExtra];
}

- (void)refreshExtra {
    NSString *eu = YMCExtraListURL();
    if (!eu.length) {
        @synchronized (self) { _extra = @{}; }
        YMCNoteList((NSInteger)[self totalCount], nil);
        return;
    }
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:eu]
                                                     cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60];
    [[InternalSession() dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *resp, NSError *e) {
        NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)resp statusCode] : 0;
        if (e || code != 200 || !d.length) { YMLog(@"доп. список: не скачался (HTTP %ld)", (long)code); return; }
        NSString *text = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
        if (!text.length) return;
        [d writeToFile:self->_extraCachePath atomically:YES];
        [self ingest:text source:@"сеть" extra:YES];
    }] resume];
}

- (NSUInteger)totalCount {
    @synchronized (self) { return _map.count + _extra.count + (NSUInteger)YMCUserSubsCount(); }
}

- (void)ingest:(NSString *)text source:(NSString *)source extra:(BOOL)isExtra {
    dispatch_async(_q, ^{
        if (!self->_ctx) {
            self->_ctx = [JSContext new];
            self->_ctx.exceptionHandler = ^(JSContext *c, JSValue *ex) { YMLog(@"JS: %@", ex); };
            [self->_ctx evaluateScript:[NSString stringWithUTF8String:kYMCParseJS]];
        }
        self->_ctx[@"__ymcText"] = text;
        [self->_ctx evaluateScript:@"function __ymcBoth(t){var p=parseListV2(JSON.parse(t));var o={};for(var k in p.replacements)o[k]=p.replacements[k].url;return JSON.stringify({r:o,m:p.meta});}"];
        NSString *json = [[self->_ctx evaluateScript:@"__ymcBoth(__ymcText)"] toString];
        NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
        id both = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        id obj = [both isKindOfClass:[NSDictionary class]] ? both[@"r"] : nil;
        if (![obj isKindOfClass:[NSDictionary class]]) { YMLog(@"список: не разобрался"); return; }
        id meta = both[@"m"];
        @synchronized (self) {
            if (isExtra) self->_extra = obj;
            else { self->_map = obj; self->_meta = [meta isKindOfClass:[NSDictionary class]] ? meta : @{}; }
        }
        YMLog(@"%@ (%@): треков %lu", isExtra ? @"доп. список" : @"список", source, (unsigned long)[(NSDictionary *)obj count]);
        YMCNoteList((NSInteger)[self totalCount], nil);
    });
}

- (NSString *)anyURL {
    @synchronized (self) { return _map.allValues.firstObject; }
}

- (NSString *)urlForTrack:(NSString *)tid {
    NSString *mine = YMCUserSubURL(tid);
    if (mine) return mine;
    @synchronized (self) { return _extra[tid] ?: _map[tid]; }
}
- (NSDictionary *)meta {
    @synchronized (self) { return _meta ?: @{}; }
}
@end

NSString *YMCAnyReplacementURL(void) { return [[YMCList shared] anyURL]; }

NSDictionary *YMCMeta(void) { return [[YMCList shared] meta]; }
NSString *YMCReplacementURL(NSString *tid) { return [[YMCList shared] urlForTrack:tid]; }


#pragma mark - подмена ответа file-info

static NSString *CodecFor(NSString *url) {
    NSString *ext = [[[NSURL URLWithString:url] pathExtension] lowercaseString];
    if ([ext isEqualToString:@"flac"]) return @"flac";
    if ([ext isEqualToString:@"m4a"] || [ext isEqualToString:@"aac"] || [ext isEqualToString:@"mp4"]) return @"aac";
    return @"mp3";
}

static void Walk(id node, int *count) {
    if ([node isKindOfClass:[NSMutableDictionary class]]) {
        NSMutableDictionary *d = node;
        id t = d[@"trackId"];
        NSString *tid = [t isKindOfClass:[NSString class]] ? t : ([t isKindOfClass:[NSNumber class]] ? [t stringValue] : nil);
        NSString *url = tid ? [[YMCList shared] urlForTrack:tid] : nil;
        if (url && (d[@"urls"] || d[@"url"] || d[@"transport"] || d[@"codec"] || d[@"key"])) {
            [d removeObjectForKey:@"key"];
            d[@"trackId"] = tid;
            d[@"realId"] = tid;
            d[@"codec"] = CodecFor(url);
            d[@"bitrate"] = @320;
            d[@"transport"] = @"raw";
            d[@"gain"] = @NO;
            d[@"urls"] = @[url];
            d[@"url"] = url;
            if (!d[@"quality"]) d[@"quality"] = @"nq";
            (*count)++;
            YMLog(@"SUBSTITUTE file-info tid=%@ -> %@", tid, url);
            YMCNoteSubstitution(tid);
            YMCHistoryAdd(tid, YMCStatusReplaced);
        }
        else if (tid && !url && (d[@"urls"] || d[@"url"] || d[@"transport"] || d[@"codec"] || d[@"key"])) {
            YMCHistoryAdd(tid, YMCStatusNone);
        }
        for (id k in [d allKeys]) Walk(d[k], count);
    } else if ([node isKindOfClass:[NSMutableArray class]]) {
        for (id x in node) Walk(x, count);
    }
}

// схема ответа без значений: для разбора формата по журналу
static void Shape(id n, int depth, NSMutableString *out) {
    if (out.length > 1800) return;
    if ([n isKindOfClass:[NSDictionary class]]) {
        [out appendString:@"{"];
        for (id k in [(NSDictionary *)n allKeys]) {
            [out appendFormat:@"%@:", k];
            id v = n[k];
            if ([v isKindOfClass:[NSString class]]) {
                NSString *s = v;
                [out appendFormat:@"\"%@%@\"", [s substringToIndex:MIN((NSUInteger)10, s.length)], s.length > 10 ? @"…" : @""];
            } else Shape(v, depth + 1, out);
            [out appendString:@","];
        }
        [out appendString:@"}"];
    } else if ([n isKindOfClass:[NSArray class]]) {
        NSArray *a = n;
        [out appendFormat:@"[%lu:", (unsigned long)a.count];
        if (a.count) Shape(a[0], depth + 1, out);
        [out appendString:@"]"];
    } else [out appendFormat:@"%@", n];
}


NSString *YMCShapeString(id obj) { NSMutableString *s = [NSMutableString string]; Shape(obj, 0, s); return s; }

#pragma mark - метки «подменён» в названиях треков

static NSString *const kMarkSuffix = @" ✓";

static NSString *ArtistsOf(NSDictionary *d) {
    NSMutableArray *names = [NSMutableArray array];
    id arts = d[@"artists"];
    if ([arts isKindOfClass:[NSArray class]]) {
        for (id a in arts) if ([a isKindOfClass:[NSDictionary class]] && [a[@"name"] isKindOfClass:[NSString class]]) [names addObject:a[@"name"]];
    }
    return [[names subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)3, names.count))] componentsJoinedByString:@", "];
}

static NSString *CoverOf(NSDictionary *d) {
    id c = d[@"coverUri"] ?: d[@"ogImage"];
    if ([c isKindOfClass:[NSString class]]) return c;
    id al = d[@"albums"];
    if ([al isKindOfClass:[NSArray class]] && [al count] && [al[0] isKindOfClass:[NSDictionary class]]) {
        id c2 = al[0][@"coverUri"];
        if ([c2 isKindOfClass:[NSString class]]) return c2;
    }
    return nil;
}

static void Scan(id node, int *count, BOOL doMark) {
    if ([node isKindOfClass:[NSMutableDictionary class]]) {
        NSMutableDictionary *d = node;
        id idv = d[@"id"]; id title = d[@"title"];
        NSString *tid = nil;
        if (idv) {
            tid = [idv isKindOfClass:[NSString class]] ? idv : ([idv isKindOfClass:[NSNumber class]] ? [idv stringValue] : nil);
            NSRange colon = [tid rangeOfString:@":"];
            if (colon.location != NSNotFound) tid = [tid substringToIndex:colon.location];
        }
        if (tid.length) {
            BOOL hasTitle = [title isKindOfClass:[NSString class]];
            BOOL looksLikeTrack = hasTitle && (d[@"durationMs"] || d[@"albums"] || d[@"artists"] || d[@"realId"] || d[@"storageDir"]);
            BOOL stubTrack = !hasTitle && d[@"error"] && (YMCReplacementURL(tid) || YMCHasTrackMeta(tid));
            if (looksLikeTrack && !stubTrack && tid.length && [tid longLongValue] < 600000000000000LL) {
                YMCNoteTrackIdType(idv);
                if (d[@"durationMs"]) YMCNoteRealTrackShape(YMCShapeString(d));
            }
            if (looksLikeTrack || stubTrack) {
                if (YMCReviveEnabled() && YMCFixTrack(d, tid)) { (*count)++; title = d[@"title"]; }
                // Локальный текст — точное соответствие ID; чтобы штатная кнопка
                // текстов появилась даже у трека без текста у Яндекса.
                NSDictionary *local = YMCUserLyrics(tid);
                if (local) {
                    NSDictionary *flags = @{@"hasAvailableTextLyrics": @YES, @"hasAvailableSyncLyrics": @([local[@"synced"] length] > 0)};
                    if (![d[@"lyricsInfo"] isEqual:flags] || ![d[@"lyricsAvailable"] isEqual:@YES]) {
                        d[@"lyricsInfo"] = flags; d[@"lyricsAvailable"] = @YES; (*count)++;
                    }
                }
                title = d[@"title"];
                if ([title isKindOfClass:[NSString class]]) {
                    NSString *clean = [title hasSuffix:kMarkSuffix] ? [title substringToIndex:[title length] - kMarkSuffix.length] : title;
                    YMCHistoryNoteMeta(tid, clean, ArtistsOf(d), CoverOf(d));
                    YMCSeenNote(tid, clean, ArtistsOf(d), [d[@"durationMs"] integerValue]);
                    if (doMark && YMCReplacementURL(tid) && ![title hasSuffix:kMarkSuffix]) {
                        d[@"title"] = [title stringByAppendingString:kMarkSuffix];
                        (*count)++;
                    }
                }
            } else if (!hasTitle && d[@"error"] && YMCReviveEnabled() && YMCFixAlbumStub(d)) {
                (*count)++;
            }
        }
        for (id k in [d allKeys]) Scan(d[k], count, doMark);
    } else if ([node isKindOfClass:[NSMutableArray class]]) {
        for (id x in node) Scan(x, count, doMark);
    }
}

// Для «своих» (возвращённых) треков Яндекс не знает файла: достраиваем запись file-info сами
static NSData *SynthFileInfo(NSURL *url, NSInteger st, NSData *data) {
    NSMutableArray<NSString *> *want = [NSMutableArray array];
    NSURLComponents *c = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    for (NSURLQueryItem *q in c.queryItems) {
        if (![q.name.lowercaseString containsString:@"track"] || !q.value.length) continue;
        for (NSString *p in [q.value componentsSeparatedByString:@","]) {
            NSString *tid = [p componentsSeparatedByString:@":"].firstObject;
            if (tid.length && [tid longLongValue] >= 600000000000000LL && [[YMCList shared] urlForTrack:tid]) [want addObject:tid];
        }
    }
    if (!want.count) return nil;
    BOOL batch = [url.path.lowercaseString hasSuffix:@"/batch"];
    NSMutableDictionary *root = nil;
    if (st == 200 && data.length) {
        id j = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers | NSJSONReadingMutableLeaves error:nil];
        if ([j isKindOfClass:[NSMutableDictionary class]]) root = j;
    }
    NSMutableArray *list = nil;
    if (batch) {
        root = root ?: [NSMutableDictionary dictionary];
        list = [root[@"fileInfos"] isKindOfClass:[NSMutableArray class]] ? root[@"fileInfos"] : [NSMutableArray array];
        root[@"fileInfos"] = list;
    }
    NSMutableSet *have = [NSMutableSet set];
    for (id e in list) if ([e isKindOfClass:[NSDictionary class]] && e[@"trackId"]) [have addObject:[e[@"trackId"] description]];
    int n = 0; NSMutableDictionary *single = nil;
    for (NSString *tid in want) {
        if ([have containsObject:tid]) continue;
        NSString *u = [[YMCList shared] urlForTrack:tid];
        NSMutableDictionary *e = [@{@"urls": @[u], @"trackId": tid, @"codec": CodecFor(u), @"transport": @"raw", @"size": @0,
                                    @"gain": @0, @"quality": @"nq", @"bitrate": @320, @"r128": @{@"i": @-8.0, @"tp": @0.0}} mutableCopy];
        if (batch) [list addObject:e]; else if (!single) single = e;
        n++;
    }
    if (!n) return nil;
    YMLog(@"file-info: достроил %d записей для возвращённых треков (%@, исходный ответ HTTP %ld)", n, url.path, (long)st);
    return [NSJSONSerialization dataWithJSONObject:(batch ? root : single) options:NSJSONWritingWithoutEscapingSlashes error:nil];
}

static NSData *Rewrite(NSData *data, NSURL *url) {
    if (!YMCEnabled()) return nil; // подмена выключена в настройках мода
    BOOL isFileInfo = [url.path.lowercaseString containsString:@"file-info"];
    if (!isFileInfo) { // обычные ответы API: ставим метку в названия подменяемых треков
        if (data.length > 6 * 1024 * 1024) return nil;
        id r = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers | NSJSONReadingMutableLeaves error:nil];
        if (!r) return nil;
        int mc = 0; Scan(r, &mc, YMCMarksEnabled());
        if (!mc) return nil;
        static int mlogged = 0;
        if (mlogged < 15) { mlogged++; YMLog(@"метки: %d треков в %@", mc, url.path); }
        return [NSJSONSerialization dataWithJSONObject:r options:NSJSONWritingWithoutEscapingSlashes error:nil];
    }
    static int dumped = 0;
    NSError *err = nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers | NSJSONReadingMutableLeaves error:&err];
    if (!root) {
        YMLog(@"file-info %@: не JSON (%lu байт)", url.path, (unsigned long)data.length);
        return nil;
    }
    if (dumped < 6) {
        dumped++;
        NSMutableString *shape = [NSMutableString string];
        Shape(root, 0, shape);
        YMLog(@"file-info %@ форма: %@", url.path, shape);
    }
    int count = 0;
    Walk(root, &count);
    if (!count) return nil;
    return [NSJSONSerialization dataWithJSONObject:root options:NSJSONWritingWithoutEscapingSlashes error:nil];
}

static NSString *TrackIdFromURL(NSURL *u) {
    NSURLComponents *c = [NSURLComponents componentsWithURL:u resolvingAgainstBaseURL:NO];
    for (NSURLQueryItem *q in c.queryItems) {
        NSString *n = q.name.lowercaseString;
        if ([n isEqualToString:@"trackid"] || [n isEqualToString:@"track_id"] || [n isEqualToString:@"track-id"]) {
            NSString *v = q.value; NSRange r = [v rangeOfString:@":"];
            return r.location == NSNotFound ? v : [v substringToIndex:r.location];
        }
    }
    return nil;
}

#pragma mark - перехват запросов

@interface YMCProtocol : NSURLProtocol
@end

@implementation YMCProtocol {
    NSURLSessionDataTask *_task;
}

+ (BOOL)canInitWithRequest:(NSURLRequest *)r {
    if ([NSURLProtocol propertyForKey:kHandled inRequest:r]) return NO;
    NSURL *u = r.URL;
    NSString *h = u.host.lowercaseString;
    if (!h.length) return NO;
    if (![h hasSuffix:@"yandex.net"] && ![h hasSuffix:@"yandex.ru"] && ![h hasSuffix:@"yandex.com"]) return NO;
    if (YMCBlockAnalytics() && YMCIsAnalyticsHost(h)) return YES;
    if ([h hasPrefix:@"api.music."]) __atomic_add_fetch(&gApiSeen, 1, __ATOMIC_RELAXED);
    // какие адреса вообще видим (без параметров), по разу — чтобы понять, как устроено приложение
    static NSMutableSet *seen; static dispatch_once_t o;
    dispatch_once(&o, ^{ seen = [NSMutableSet set]; });
    if (![h containsString:@"avatars"] && ![h containsString:@"strm.yandex"] && ![h containsString:@"s3.yandex"] && ![h containsString:@"cdn.yandex"]) {
        static NSRegularExpression *numRe; static dispatch_once_t o2;
        dispatch_once(&o2, ^{ numRe = [NSRegularExpression regularExpressionWithPattern:@"[0-9]{3,}" options:0 error:nil]; });
        NSString *np = [numRe stringByReplacingMatchesInString:u.path options:0 range:NSMakeRange(0, u.path.length) withTemplate:@"#"];
        NSString *key = [NSString stringWithFormat:@"%@ %@%@", r.HTTPMethod, h, np];
        @synchronized (seen) {
            if (seen.count < 600 && ![seen containsObject:key]) { [seen addObject:key]; YMLog(@"запрос: %@", key); }
        }
    }
    NSString *lp = u.path.lowercaseString;
    if ([lp containsString:@"file-info"]) return YES;
    // метки в названиях: только JSON-API музыки, не медиа и не загрузки
    if (YMCEnabled() && [h hasPrefix:@"api.music."] &&
        ![lp containsString:@"download"] && ![lp containsString:@"stream"] && ![lp containsString:@"get-file"]) return YES;
    return NO;
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)r { return r; }

- (void)startLoading {
    NSURL *u0 = self.request.URL;
    if (YMCBlockAnalytics() && YMCIsAnalyticsHost(u0.host)) {
        YMCNoteBlocked();
        NSHTTPURLResponse *r0 = [[NSHTTPURLResponse alloc] initWithURL:u0 statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Content-Length": @"0"}];
        [self.client URLProtocol:self didReceiveResponse:r0 cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        [self.client URLProtocolDidFinishLoading:self];
        return;
    }
    if ([u0.host.lowercaseString hasPrefix:@"api.music."]) YMCNoteApiRequest(self.request);
    if ([u0.path.lowercaseString containsString:@"file-info"]) __atomic_add_fetch(&gFileInfoSeen, 1, __ATOMIC_RELAXED);
    NSURL *u = self.request.URL;
    if (YMCEnabled() && YMCIsLyricsURL(u)) {
        __weak YMCProtocol *w = self;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            YMCProtocol *s = w;
            if (!s) return;
            NSData *body = YMCUserLyricsResponse(u);
            if (!body && YMCReviveEnabled()) body = YMCLyricsResponse(u);
            if (!body) { [s startUpstream]; return; }
            NSHTTPURLResponse *nr = [[NSHTTPURLResponse alloc] initWithURL:u statusCode:200 HTTPVersion:@"HTTP/1.1"
                headerFields:@{@"Content-Type": @"application/json; charset=utf-8", @"Content-Length": [NSString stringWithFormat:@"%lu", (unsigned long)body.length]}];
            [s.client URLProtocol:s didReceiveResponse:nr cacheStoragePolicy:NSURLCacheStorageNotAllowed];
            [s.client URLProtocol:s didLoadData:body];
            [s.client URLProtocolDidFinishLoading:s];
        });
        return;
    }
    [self startUpstream];
}

- (void)startUpstream {
    NSMutableURLRequest *req = [self.request mutableCopy];
    [NSURLProtocol setProperty:@YES forKey:kHandled inRequest:req];
    [req setValue:nil forHTTPHeaderField:@"Accept-Encoding"]; // сжатие снимет сама сессия
    __weak YMCProtocol *w = self;
    _task = [InternalSession() dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        YMCProtocol *s = w;
        if (!s) return;
        if (err || ![resp isKindOfClass:[NSHTTPURLResponse class]]) {
            YMLog(@"%@: ошибка сети %@", s.request.URL.path, err.localizedDescription);
            if ([s.request.URL.path.lowercaseString containsString:@"file-info"]) YMCHistoryAdd(TrackIdFromURL(s.request.URL), YMCStatusError);
            [s.client URLProtocol:s didFailWithError:err ?: [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorUnknown userInfo:nil]];
            return;
        }
        // дальше — на отдельной очереди: возврату удалённых треков нужны свои запросы к API
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            YMCProtocol *s2 = w;
            if (!s2) return;
            NSHTTPURLResponse *hr = (NSHTTPURLResponse *)resp;
            NSURL *url = s2.request.URL;
            NSInteger st = hr.statusCode;
            NSData *out = data ?: [NSData data];
            if (YMCEnabled() && YMCReviveEnabled()) {
                NSData *rv = YMCReviveResponse(url, &st, out, s2.request);
                if (rv) out = rv;
            }
            BOOL lrReplaced = NO;
            if (YMCEnabled() && YMCLyricsSource().length && YMCIsLyricsURL(url) && !YMCLyricsUpstreamOK(st, out)) {
                NSData *lr = YMCSourceLyricsResponse(url);
                if (lr) { out = lr; st = 200; lrReplaced = YES; }
            }
            if (YMCEnabled() && [url.path.lowercaseString containsString:@"file-info"]) {
                NSData *syn = SynthFileInfo(url, st, out);
                if (syn) { out = syn; st = 200; lrReplaced = YES; }
            }
            if (st == 200 && out.length) {
                NSData *re = Rewrite(out, url);
                if (re) out = re;
            } else {
                YMLog(@"%@: HTTP %ld", url.path, (long)st);
                if ([url.path.lowercaseString containsString:@"file-info"]) YMCHistoryAdd(TrackIdFromURL(url), YMCStatusError);
            }
            NSMutableDictionary *hdr = [NSMutableDictionary dictionary];
            for (id k in hr.allHeaderFields) {
                NSString *ks = [k description];
                if ([ks caseInsensitiveCompare:@"Content-Encoding"] == NSOrderedSame ||
                    [ks caseInsensitiveCompare:@"Content-Length"] == NSOrderedSame) continue;
                hdr[ks] = hr.allHeaderFields[k];
            }
            hdr[@"Content-Length"] = [NSString stringWithFormat:@"%lu", (unsigned long)out.length];
            if (lrReplaced) hdr[@"Content-Type"] = @"application/json; charset=utf-8";
            NSHTTPURLResponse *nr = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:st
                                                              HTTPVersion:@"HTTP/1.1" headerFields:hdr];
            [s2.client URLProtocol:s2 didReceiveResponse:nr cacheStoragePolicy:NSURLCacheStorageNotAllowed];
            [s2.client URLProtocol:s2 didLoadData:out];
            [s2.client URLProtocolDidFinishLoading:s2];
        });
    }];
    [_task resume];
}

- (void)stopLoading { [_task cancel]; }
@end

#pragma mark - подключение перехвата к сессиям приложения

static NSURLSessionConfiguration *Patched(NSURLSessionConfiguration *c) {
    if (!c || c.identifier || objc_getAssociatedObject(c, &kInternalKey)) return c; // свои запросы и фоновые загрузки не трогаем
    NSURLSessionConfiguration *n = [c copy];
    NSArray *pc = n.protocolClasses ?: @[];
    if (![pc containsObject:[YMCProtocol class]]) {
        n.protocolClasses = [@[[YMCProtocol class]] arrayByAddingObjectsFromArray:pc];
    }
    return n;
}

static IMP gOrig1, gOrig3;
static id new_session1(id self, SEL _cmd, NSURLSessionConfiguration *c) {
    return ((id (*)(id, SEL, id))gOrig1)(self, _cmd, Patched(c));
}
static id new_session3(id self, SEL _cmd, NSURLSessionConfiguration *c, id d, id q) {
    return ((id (*)(id, SEL, id, id, id))gOrig3)(self, _cmd, Patched(c), d, q);
}

static int gCrashFD = -1;
static void CrashHandler(int sig) {
    if (gCrashFD >= 0) {
        char b[64];
        int n = snprintf(b, sizeof b, "\n*** CRASH signal %d\n", sig);
        write(gCrashFD, b, n);
        void *bt[64];
        int c = backtrace(bt, 64);
        backtrace_symbols_fd(bt, c, gCrashFD);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}
static void ExceptionHandler(NSException *e) {
    YMLog(@"*** ИСКЛЮЧЕНИЕ %@: %@\n%@", e.name, e.reason, e.callStackSymbols);
}
static void InstallCrashHandlers(void) {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    gCrashFD = open([[dir stringByAppendingPathComponent:@"YMcensure.log"] fileSystemRepresentation], O_WRONLY | O_APPEND | O_CREAT, 0644);
    int sigs[] = {SIGSEGV, SIGABRT, SIGBUS, SIGILL, SIGTRAP};
    for (size_t i = 0; i < sizeof sigs / sizeof *sigs; i++) signal(sigs[i], CrashHandler);
    NSSetUncaughtExceptionHandler(ExceptionHandler);
}

#pragma mark - обход краша без App Group
// Приложение, установленное без привилегий разработчика, не получает общую папку (App Group):
// containerURLForSecurityApplicationGroupIdentifier: даёт nil, и встроенная аналитика (AppMetrica)
// падает на nil-пути. Подставляем обычную папку внутри песочницы, как делал и YMNight.
static IMP gOrigContainer, gOrigInitFile, gOrigInitFileDir;

static NSURL *new_container(id self, SEL _cmd, NSString *gid) {
    NSURL *u = ((NSURL *(*)(id, SEL, id))gOrigContainer)(self, _cmd, gid);
    if (u) return u;
    NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *dir = [[base stringByAppendingPathComponent:@"YMCGroups"] stringByAppendingPathComponent:gid.length ? gid : @"default"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    static NSMutableSet *logged; static dispatch_once_t o;
    dispatch_once(&o, ^{ logged = [NSMutableSet set]; });
    @synchronized (logged) {
        if (![logged containsObject:gid ?: @""]) { [logged addObject:gid ?: @""]; YMLog(@"app group %@: нет доступа, подставляю %@", gid, dir); }
    }
    return [NSURL fileURLWithPath:dir isDirectory:YES];
}

// последняя страховка: nil-путь в NSURL бросает исключение и убивает приложение
static id new_initFile(id self, SEL _cmd, NSString *p) {
    if (!p) { YMLog(@"initFileURLWithPath:nil → nil (%@)", [NSThread callStackSymbols].count > 3 ? [NSThread callStackSymbols][2] : @""); return nil; }
    return ((id (*)(id, SEL, id))gOrigInitFile)(self, _cmd, p);
}
static id new_initFileDir(id self, SEL _cmd, NSString *p, BOOL d) {
    if (!p) { YMLog(@"initFileURLWithPath:isDirectory: nil → nil"); return nil; }
    return ((id (*)(id, SEL, id, BOOL))gOrigInitFileDir)(self, _cmd, p, d);
}

#pragma mark - вход в аккаунт: связка ключей
// После переподписи приложения группа доступа к связке ключей (TeamID.bundle) другая, и запросы
// с прежней группой дают ошибку -34018: вход в аккаунт не сохраняется. Убираем kSecAttrAccessGroup
// из запросов: система сама использует группу приложения.
static OSStatus (*orig_SecItemAdd)(CFDictionaryRef, CFTypeRef *);
static OSStatus (*orig_SecItemCopyMatching)(CFDictionaryRef, CFTypeRef *);
static OSStatus (*orig_SecItemUpdate)(CFDictionaryRef, CFDictionaryRef);
static OSStatus (*orig_SecItemDelete)(CFDictionaryRef);

static CFDictionaryRef StripGroup(CFDictionaryRef d) { // новая копия без группы или NULL, если группы нет
    if (!d || !CFDictionaryContainsKey(d, kSecAttrAccessGroup)) return NULL;
    CFMutableDictionaryRef m = CFDictionaryCreateMutableCopy(NULL, 0, d);
    CFDictionaryRemoveValue(m, kSecAttrAccessGroup);
    return m;
}

static void NoteKeychain(const char *fn, OSStatus st, BOOL stripped) {
    static int n = 0;
    if (n >= 40) return;
    if (st != errSecSuccess && st != errSecItemNotFound) { n++; YMLog(@"keychain %s: OSStatus %d (группа убрана: %d)", fn, (int)st, stripped); }
    else if (stripped && n < 8) { n++; YMLog(@"keychain %s: убрал access group, результат %d", fn, (int)st); }
}

static OSStatus my_SecItemAdd(CFDictionaryRef a, CFTypeRef *r) {
    CFDictionaryRef s = StripGroup(a);
    OSStatus st = orig_SecItemAdd(s ?: a, r);
    if (s) CFRelease(s);
    NoteKeychain("Add", st, s != NULL);
    return st;
}
static OSStatus my_SecItemCopyMatching(CFDictionaryRef q, CFTypeRef *r) {
    CFDictionaryRef s = StripGroup(q);
    OSStatus st = orig_SecItemCopyMatching(s ?: q, r);
    if (s) CFRelease(s);
    NoteKeychain("Copy", st, s != NULL);
    return st;
}
static OSStatus my_SecItemUpdate(CFDictionaryRef q, CFDictionaryRef u) {
    CFDictionaryRef s = StripGroup(q), su = StripGroup(u);
    OSStatus st = orig_SecItemUpdate(s ?: q, su ?: u);
    if (s) CFRelease(s);
    if (su) CFRelease(su);
    NoteKeychain("Update", st, s != NULL || su != NULL);
    return st;
}
static OSStatus my_SecItemDelete(CFDictionaryRef q) {
    CFDictionaryRef s = StripGroup(q);
    OSStatus st = orig_SecItemDelete(s ?: q);
    if (s) CFRelease(s);
    NoteKeychain("Delete", st, s != NULL);
    return st;
}

static void InstallKeychainFix(void) {
    struct rebinding rb[] = {
        {"SecItemAdd", (void *)my_SecItemAdd, (void **)&orig_SecItemAdd},
        {"SecItemCopyMatching", (void *)my_SecItemCopyMatching, (void **)&orig_SecItemCopyMatching},
        {"SecItemUpdate", (void *)my_SecItemUpdate, (void **)&orig_SecItemUpdate},
        {"SecItemDelete", (void *)my_SecItemDelete, (void **)&orig_SecItemDelete},
    };
    int rc = rebind_symbols(rb, 4);
    gKeychainOK = (rc == 0);
    YMLog(@"связка ключей: перехват %@ (rc=%d)", rc == 0 ? @"✓" : @"✗", rc);
}

static void InstallCrashGuards(void) {
    Method m = class_getInstanceMethod([NSFileManager class], @selector(containerURLForSecurityApplicationGroupIdentifier:));
    if (m) gOrigContainer = method_setImplementation(m, (IMP)new_container);
    Method a = class_getInstanceMethod([NSURL class], @selector(initFileURLWithPath:));
    if (a) gOrigInitFile = method_setImplementation(a, (IMP)new_initFile);
    Method b = class_getInstanceMethod([NSURL class], @selector(initFileURLWithPath:isDirectory:));
    if (b) gOrigInitFileDir = method_setImplementation(b, (IMP)new_initFileDir);
    gGroupOK = (m != NULL); gUrlGuardOK = (a != NULL && b != NULL);
    YMLog(@"страховки от краша: group %@, url %@ %@", m ? @"✓" : @"✗", a ? @"✓" : @"✗", b ? @"✓" : @"✗");
    InstallKeychainFix();
}

__attribute__((constructor)) static void YMCInit(void) {
    @autoreleasepool {
#ifndef YMC_BUILD_SHA
#define YMC_BUILD_SHA "unknown"
#endif
#ifndef YMC_BUILD_DATE
#define YMC_BUILD_DATE "unknown"
#endif
        YMLog(@"=== YMcensure сборка %s от %s (by t.me/censuregram), pid %d", YMC_BUILD_SHA, YMC_BUILD_DATE, getpid());
        InstallCrashHandlers();
        InstallCrashGuards(); // всегда, в том числе в безопасном режиме
        // Если прошлый запуск упал, не дойдя до метки «успешный старт», в этот раз
        // работаем в безопасном режиме: без перехвата, чтобы приложение хотя бы открылось
        NSString *flag = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ymc_booting"];
        NSFileManager *fm = [NSFileManager defaultManager];
        if ([fm fileExistsAtPath:flag]) {
            [fm removeItemAtPath:flag error:nil];
            YMLog(@"БЕЗОПАСНЫЙ РЕЖИМ: прошлый запуск упал до метки успеха, перехват отключён на этот запуск");
            YMCUIStart(YES);
            return;
        }
        [@"1" writeToFile:flag atomically:YES encoding:NSUTF8StringEncoding error:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [[NSFileManager defaultManager] removeItemAtPath:flag error:nil];
            YMLog(@"успешный старт: 20 с без падения");
        });
        YMLog(@"шаг 1: регистрирую перехват");
        [NSURLProtocol registerClass:[YMCProtocol class]];
        YMLog(@"шаг 2: подменяю фабрики сессий");
        Method m1 = class_getClassMethod([NSURLSession class], @selector(sessionWithConfiguration:));
        if (m1) gOrig1 = method_setImplementation(m1, (IMP)new_session1);
        Method m3 = class_getClassMethod([NSURLSession class], @selector(sessionWithConfiguration:delegate:delegateQueue:));
        if (m3) gOrig3 = method_setImplementation(m3, (IMP)new_session3);
        YMLog(@"перехват сессий: %@ %@", m1 ? @"1✓" : @"1✗", m3 ? @"3✓" : @"3✗");
        YMLog(@"шаг 3: запускаю список");
        [[YMCList shared] start];
        YMCSetRefreshHandler(^{ [[YMCList shared] refresh]; });
        YMCUIStart(NO);
        YMLog(@"шаг 4: конструктор закончен");
    }
}
