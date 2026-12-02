#import "YMCExtras.h"
#import "YMCUI.h"
#import "YMCRevive.h"
#import <MediaPlayer/MediaPlayer.h>
#import <CoreMedia/CoreMedia.h>
#import <objc/runtime.h>

NSString *const YMCExtrasChanged = @"YMCExtrasChanged";

static NSUserDefaults *UD(void) { return [NSUserDefaults standardUserDefaults]; }

static void Notify(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ [[NSNotificationCenter defaultCenter] postNotificationName:YMCExtrasChanged object:nil]; });
}

static NSString *SupportDir(void) {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    [[NSFileManager defaultManager] createDirectoryAtPath:base withIntermediateDirectories:YES attributes:nil error:nil];
    return base;
}

#pragma mark - сеть

static NSURLSession *Net(void) {
    static NSURLSession *s; static dispatch_once_t o;
    dispatch_once(&o, ^{
        NSURLSessionConfiguration *c = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        c.protocolClasses = @[];
        c.timeoutIntervalForRequest = 15;
        s = [NSURLSession sessionWithConfiguration:c];
    });
    return s;
}

static NSData *SyncGet(NSURLRequest *r, NSInteger *status) {
    __block NSData *out = nil;
    __block NSInteger st = 0;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [[Net() dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *resp, NSError *e) {
        if ([resp isKindOfClass:[NSHTTPURLResponse class]]) st = [(NSHTTPURLResponse *)resp statusCode];
        if (!e && st == 200) out = d;
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 16 * NSEC_PER_SEC));
    if (status) *status = st;
    return out;
}

NSInteger YMCHeadStatus(NSString *url) {
    NSURL *u = [NSURL URLWithString:url];
    if (!u) return 0;
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:u];
    r.HTTPMethod = @"HEAD";
    NSInteger st = 0;
    SyncGet(r, &st);
    return st;
}

#pragma mark - подпись и версия

NSInteger YMCProvisionDaysLeft(void) {
    NSString *p = [[NSBundle mainBundle] pathForResource:@"embedded" ofType:@"mobileprovision"];
    NSData *d = p ? [NSData dataWithContentsOfFile:p] : nil;
    if (!d.length) return NSIntegerMax;
    NSData *start = [@"<?xml" dataUsingEncoding:NSASCIIStringEncoding];
    NSData *end = [@"</plist>" dataUsingEncoding:NSASCIIStringEncoding];
    NSRange a = [d rangeOfData:start options:0 range:NSMakeRange(0, d.length)];
    NSRange b = [d rangeOfData:end options:0 range:NSMakeRange(0, d.length)];
    if (a.location == NSNotFound || b.location == NSNotFound || b.location < a.location) return NSIntegerMax;
    NSData *plist = [d subdataWithRange:NSMakeRange(a.location, NSMaxRange(b) - a.location)];
    id obj = [NSPropertyListSerialization propertyListWithData:plist options:0 format:NULL error:nil];
    NSDate *exp = [obj isKindOfClass:[NSDictionary class]] ? obj[@"ExpirationDate"] : nil;
    if (![exp isKindOfClass:[NSDate class]]) return NSIntegerMax;
    return (NSInteger)floor([exp timeIntervalSinceNow] / 86400.0);
}

NSString *YMCAppVersion(void) {
    NSString *v = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    return v.length ? v : @"?";
}

// версии Яндекс Музыки, под которые собран мод
BOOL YMCAppVersionVerified(void) {
    NSString *v = YMCAppVersion();
    return [v isEqualToString:@"809"] || [v isEqualToString:@"823"];
}

#pragma mark - виденные треки

static NSMutableDictionary<NSString *, NSDictionary *> *gSeen;
static NSObject *gSeenLock;
static BOOL gSeenDirty, gSeenSaving;

static NSString *SeenPath(void) { return [SupportDir() stringByAppendingPathComponent:@"ymc_seen.json"]; }

static void EnsureSeen(void) {
    static dispatch_once_t o;
    dispatch_once(&o, ^{
        gSeenLock = [NSObject new];
        gSeen = [NSMutableDictionary dictionary];
        NSData *d = [NSData dataWithContentsOfFile:SeenPath()];
        id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        if ([j isKindOfClass:[NSDictionary class]]) [gSeen addEntriesFromDictionary:j];
    });
}

static void ScheduleSeenSave(void) {
    if (gSeenSaving) return;
    gSeenSaving = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSData *d = nil;
        @synchronized (gSeenLock) {
            gSeenSaving = NO;
            if (gSeenDirty) { d = [NSJSONSerialization dataWithJSONObject:gSeen options:0 error:nil]; gSeenDirty = NO; }
        }
        if (d) [d writeToFile:SeenPath() atomically:YES];
    });
}

void YMCSeenNote(NSString *tid, NSString *title, NSString *artist, NSInteger durationMs) {
    if (!tid.length || !title.length) return;
    EnsureSeen();
    @synchronized (gSeenLock) {
        if (gSeen.count > 20000) [gSeen removeAllObjects];
        gSeen[tid] = @{@"t": title, @"a": artist ?: @"", @"d": @(durationMs)};
        gSeenDirty = YES;
    }
    ScheduleSeenSave();
}

NSDictionary *YMCSeenInfo(NSString *tid) {
    if (!tid.length) return nil;
    EnsureSeen();
    @synchronized (gSeenLock) { return gSeen[tid]; }
}

static NSString *Norm(NSString *s) {
    NSString *t = s.lowercaseString;
    if ([t hasSuffix:@" ✓"]) t = [t substringToIndex:t.length - 2];
    return [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static NSDictionary *NowPlayingBasic(void) {
    NSDictionary *i = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo;
    NSString *t = i[MPMediaItemPropertyTitle], *a = i[MPMediaItemPropertyArtist];
    if (![t isKindOfClass:[NSString class]] || !t.length) return nil;
    return @{@"t": t, @"a": [a isKindOfClass:[NSString class]] ? a : @""};
}

NSString *YMCSeenIdForNowPlaying(void) {
    NSDictionary *np = NowPlayingBasic();
    if (!np) return nil;
    EnsureSeen();
    NSString *t = Norm(np[@"t"]), *a = Norm(np[@"a"]);
    NSString *best = nil;
    @synchronized (gSeenLock) {
        for (NSString *tid in gSeen) {
            NSDictionary *e = gSeen[tid];
            if (![Norm(e[@"t"]) isEqualToString:t]) continue;
            NSString *ea = Norm(e[@"a"]);
            if (!a.length || !ea.length || [ea containsString:a] || [a containsString:ea]) { best = tid; break; }
        }
    }
    return best;
}

NSString *YMCCensorReportText(void) {
    NSDictionary *np = NowPlayingBasic();
    if (!np) return nil;
    NSString *tid = YMCSeenIdForNowPlaying();
    NSMutableString *s = [NSMutableString stringWithFormat:@"Цензура не заменена: %@%@%@", np[@"a"], [np[@"a"] length] ? @" — " : @"", Norm(np[@"t"]).length ? [np[@"t"] stringByReplacingOccurrencesOfString:@" ✓" withString:@""] : np[@"t"]];
    if (tid) [s appendFormat:@"\nhttps://music.yandex.ru/track/%@", tid];
    [s appendFormat:@"\nYMcensure · Яндекс Музыка %@", YMCAppVersion()];
    return s;
}

#pragma mark - заголовки приложения (для экспорта)

static NSObject *gApiLock;
static NSString *gApiUid;
static NSDictionary *gApiHeaders;

void YMCNoteApiRequest(NSURLRequest *req) {
    static dispatch_once_t o;
    dispatch_once(&o, ^{ gApiLock = [NSObject new]; });
    NSDictionary *h = req.allHTTPHeaderFields;
    NSString *uid = nil;
    NSArray *parts = [req.URL.path componentsSeparatedByString:@"/"];
    for (NSUInteger i = 0; i + 1 < parts.count; i++) {
        if ([parts[i] isEqualToString:@"users"]) {
            NSString *c = parts[i + 1];
            if (c.length && [c rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound) uid = c;
            break;
        }
    }
    BOOL hasAuth = NO;
    for (NSString *k in h) if ([k caseInsensitiveCompare:@"Authorization"] == NSOrderedSame && [h[k] length]) hasAuth = YES;
    @synchronized (gApiLock) {
        if (hasAuth) gApiHeaders = [h copy];
        if (uid) gApiUid = uid;
    }
}

static NSMutableURLRequest *ApiReq(NSDictionary *headers, NSString *pathAndQuery) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[@"https://api.music.yandex.net" stringByAppendingString:pathAndQuery]]];
    r.HTTPMethod = @"GET";
    for (NSString *k in headers) {
        NSString *lk = k.lowercaseString;
        if ([lk hasPrefix:@"content-"] || [lk isEqualToString:@"accept-encoding"] || [lk isEqualToString:@"range"] || [lk isEqualToString:@"if-none-match"]) continue;
        [r setValue:headers[k] forHTTPHeaderField:k];
    }
    return r;
}

static NSString *IdOnly(id v) {
    NSString *s = [v isKindOfClass:[NSString class]] ? v : ([v isKindOfClass:[NSNumber class]] ? [v stringValue] : nil);
    NSRange c = [s rangeOfString:@":"];
    return c.location == NSNotFound ? s : [s substringToIndex:c.location];
}

static NSString *ArtistsString(NSDictionary *t) {
    NSMutableArray *names = [NSMutableArray array];
    id arts = t[@"artists"];
    if ([arts isKindOfClass:[NSArray class]]) for (id a in arts) if ([a isKindOfClass:[NSDictionary class]] && [a[@"name"] isKindOfClass:[NSString class]]) [names addObject:a[@"name"]];
    return [names componentsJoinedByString:@", "];
}

#pragma mark - «Мне нравится» в файл

static NSString *CsvCell(NSString *s) {
    return [NSString stringWithFormat:@"\"%@\"", [(s ?: @"") stringByReplacingOccurrencesOfString:@"\"" withString:@"\"\""]];
}

void YMCExportLikes(BOOL json, UIViewController *presenter, void (^done)(NSString *message)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        void (^finish)(NSString *) = ^(NSString *m) { dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(m); }); };
        NSString *uid; NSDictionary *hdr;
        @synchronized (gApiLock) { uid = gApiUid; hdr = gApiHeaders; }
        if (!uid.length || !hdr.count) { finish(@"Приложение ещё не показало данные аккаунта. Откройте раздел «Мне нравится» и повторите."); return; }
        NSInteger st = 0;
        NSData *d = SyncGet(ApiReq(hdr, [NSString stringWithFormat:@"/users/%@/likes/tracks", uid]), &st);
        id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        id res = [j isKindOfClass:[NSDictionary class]] ? j[@"result"] : nil;
        id lib = [res isKindOfClass:[NSDictionary class]] ? res[@"library"] : nil;
        id arr = [lib isKindOfClass:[NSDictionary class]] ? lib[@"tracks"] : ([res isKindOfClass:[NSDictionary class]] ? res[@"tracks"] : nil);
        if (![arr isKindOfClass:[NSArray class]]) { finish([NSString stringWithFormat:@"Не удалось получить «Мне нравится» (ответ сервера: %ld).", (long)st]); return; }
        NSMutableArray<NSString *> *ids = [NSMutableArray array];
        for (id e in arr) {
            NSString *tid = IdOnly([e isKindOfClass:[NSDictionary class]] ? e[@"id"] : e);
            if (tid.length) [ids addObject:tid];
        }
        if (!ids.count) { finish(@"В «Мне нравится» нет треков."); return; }
        // недостающие названия — запросом к API (не больше 2000)
        NSMutableArray *missing = [NSMutableArray array];
        for (NSString *t in ids) if (!YMCSeenInfo(t)) [missing addObject:t];
        if (missing.count > 2000) [missing removeObjectsInRange:NSMakeRange(2000, missing.count - 2000)];
        for (NSUInteger i = 0; i < missing.count; i += 40) {
            NSArray *chunk = [missing subarrayWithRange:NSMakeRange(i, MIN((NSUInteger)40, missing.count - i))];
            NSData *td = SyncGet(ApiReq(hdr, [@"/tracks?track-ids=" stringByAppendingString:[chunk componentsJoinedByString:@","]]), NULL);
            id tj = td ? [NSJSONSerialization JSONObjectWithData:td options:0 error:nil] : nil;
            id tr = [tj isKindOfClass:[NSDictionary class]] ? tj[@"result"] : nil;
            if ([tr isKindOfClass:[NSArray class]]) for (id t in tr) {
                if (![t isKindOfClass:[NSDictionary class]] || ![t[@"title"] isKindOfClass:[NSString class]]) continue;
                YMCSeenNote(IdOnly(t[@"id"]), t[@"title"], ArtistsString(t), [t[@"durationMs"] integerValue]);
            }
        }
        NSMutableArray *rows = [NSMutableArray array];
        for (NSString *tid in ids) {
            NSDictionary *e = YMCSeenInfo(tid);
            [rows addObject:@{@"id": tid, @"title": e[@"t"] ?: @"", @"artist": e[@"a"] ?: @"",
                              @"url": [@"https://music.yandex.ru/track/" stringByAppendingString:tid]}];
        }
        NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"yyyy-MM-dd";
        NSString *name = [NSString stringWithFormat:@"YMcensure-likes-%@.%@", [f stringFromDate:[NSDate date]], json ? @"json" : @"csv"];
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
        NSData *out;
        if (json) {
            out = [NSJSONSerialization dataWithJSONObject:rows options:NSJSONWritingPrettyPrinted | NSJSONWritingWithoutEscapingSlashes error:nil];
        } else {
            NSMutableString *csv = [NSMutableString stringWithString:@"id,title,artist,url\n"];
            for (NSDictionary *r in rows) [csv appendFormat:@"%@,%@,%@,%@\n", r[@"id"], CsvCell(r[@"title"]), CsvCell(r[@"artist"]), r[@"url"]];
            NSMutableData *m = [NSMutableData dataWithBytes:"\xEF\xBB\xBF" length:3]; // BOM — чтобы Excel понял кириллицу
            [m appendData:[csv dataUsingEncoding:NSUTF8StringEncoding]];
            out = m;
        }
        [out writeToFile:path atomically:YES];
        YMCLogExt([NSString stringWithFormat:@"экспорт лайков: %lu треков, %@", (unsigned long)rows.count, name]);
        dispatch_async(dispatch_get_main_queue(), ^{
            UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
            vc.popoverPresentationController.sourceView = presenter.view;
            vc.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(presenter.view.bounds), CGRectGetMidY(presenter.view.bounds), 1, 1);
            [presenter presentViewController:vc animated:YES completion:nil];
            if (done) done(nil);
        });
    });
}

#pragma mark - плеер: скорость и таймер сна

// Музыку в приложении играет не AVPlayer, а AVSampleBufferAudioRenderer под управлением
// AVSampleBufferRenderSynchronizer: скорость задаётся его rate, громкость — у рендерера.
static NSHashTable<AVSampleBufferRenderSynchronizer *> *gSyncs;
static IMP gOrigSyncRate, gOrigSyncRateTime, gOrigSyncRateTimeHost, gOrigSyncAddRenderer;
static int gSyncLogged;

static NSArray<AVSampleBufferRenderSynchronizer *> *AllSyncs(void) {
    static dispatch_once_t o; dispatch_once(&o, ^{ gSyncs = [NSHashTable weakObjectsHashTable]; });
    @synchronized (gSyncs) { return gSyncs.allObjects; }
}
static void RegisterSync(AVSampleBufferRenderSynchronizer *s) {
    AllSyncs();
    @synchronized (gSyncs) { [gSyncs addObject:s]; }
}
static void ApplyPitch(id renderer) {
    if ([renderer respondsToSelector:@selector(setAudioTimePitchAlgorithm:)])
        [(AVSampleBufferAudioRenderer *)renderer setAudioTimePitchAlgorithm:AVAudioTimePitchAlgorithmSpectral]; // темп без смены тона
}
static float MapRate(float rate) {
    float s = YMCSpeed();
    return (fabsf(rate - 1.0f) < 0.001f && s != 1.0f) ? s : rate;   // обычное «играть» превращаем в выбранную скорость
}
static void LogRate(const char *fn, float from, float to) {
    if (gSyncLogged < 20) { gSyncLogged++; YMCLogExt([NSString stringWithFormat:@"синхронизатор %s: %.2f → %.2f", fn, from, to]); }
}
static void new_syncRate(AVSampleBufferRenderSynchronizer *self, SEL _cmd, float rate) {
    RegisterSync(self);
    float r = MapRate(rate); LogRate("setRate:", rate, r);
    ((void (*)(id, SEL, float))gOrigSyncRate)(self, _cmd, r);
}
static void new_syncRateTime(AVSampleBufferRenderSynchronizer *self, SEL _cmd, float rate, CMTime t) {
    RegisterSync(self);
    float r = MapRate(rate); LogRate("setRate:time:", rate, r);
    ((void (*)(id, SEL, float, CMTime))gOrigSyncRateTime)(self, _cmd, r, t);
}
static void new_syncRateTimeHost(AVSampleBufferRenderSynchronizer *self, SEL _cmd, float rate, CMTime t, CMTime h) {
    RegisterSync(self);
    float r = MapRate(rate); LogRate("setRate:time:atHostTime:", rate, r);
    ((void (*)(id, SEL, float, CMTime, CMTime))gOrigSyncRateTimeHost)(self, _cmd, r, t, h);
}
static void new_syncAddRenderer(AVSampleBufferRenderSynchronizer *self, SEL _cmd, id renderer) {
    RegisterSync(self);
    ((void (*)(id, SEL, id))gOrigSyncAddRenderer)(self, _cmd, renderer);
    ApplyPitch(renderer);
}

static void InstallSyncHooks(void) {
    Class c = [AVSampleBufferRenderSynchronizer class];
    Method m1 = class_getInstanceMethod(c, @selector(setRate:));
    if (m1) gOrigSyncRate = method_setImplementation(m1, (IMP)new_syncRate);
    Method m2 = class_getInstanceMethod(c, @selector(setRate:time:));
    if (m2) gOrigSyncRateTime = method_setImplementation(m2, (IMP)new_syncRateTime);
    Method m3 = class_getInstanceMethod(c, @selector(setRate:time:atHostTime:));
    if (m3) gOrigSyncRateTimeHost = method_setImplementation(m3, (IMP)new_syncRateTimeHost);
    Method m4 = class_getInstanceMethod(c, @selector(addRenderer:));
    if (m4) gOrigSyncAddRenderer = method_setImplementation(m4, (IMP)new_syncAddRenderer);
    YMCLogExt([NSString stringWithFormat:@"перехват синхронизатора звука: rate %@ %@ %@, addRenderer %@",
               m1 ? @"✓" : @"✗", m2 ? @"✓" : @"✗", m3 ? @"✓" : @"✗", m4 ? @"✓" : @"✗"]);
}

static NSHashTable<AVPlayer *> *gPlayers;
static NSObject *gPlayersLock;
static float gSpeed;
static IMP gOrigPlay;

static void EnsurePlayers(void) {
    static dispatch_once_t o;
    dispatch_once(&o, ^{ gPlayersLock = [NSObject new]; gPlayers = [NSHashTable weakObjectsHashTable]; });
}

static NSArray<AVPlayer *> *AllPlayers(void) {
    EnsurePlayers();
    @synchronized (gPlayersLock) { return gPlayers.allObjects; }
}

void YMCPlayerRegister(AVPlayer *p) {
    if (!p) return;
    EnsurePlayers();
    @synchronized (gPlayersLock) { [gPlayers addObject:p]; }
}

float YMCSpeed(void) {
    if (gSpeed <= 0) {
        id v = [UD() objectForKey:@"ymc_speed"];
        float s = v ? [v floatValue] : 1.0f;
        gSpeed = (s >= 0.5f && s <= 2.5f) ? s : 1.0f;
    }
    return gSpeed;
}

void YMCPlayerItemHook(AVPlayerItem *item) {
    if (item && YMCSpeed() != 1.0f) item.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmSpectral; // скорость без смены тона
}

void YMCSpeedSet(float s) {
    gSpeed = s;
    [UD() setFloat:s forKey:@"ymc_speed"];
    dispatch_async(dispatch_get_main_queue(), ^{
        for (AVPlayer *p in AllPlayers()) {
            if (@available(iOS 16.0, *)) p.defaultRate = s;
            YMCPlayerItemHook(p.currentItem);
            if (p.rate > 0) p.rate = s;
        }
        for (AVSampleBufferRenderSynchronizer *sy in AllSyncs()) {
            for (AVSampleBufferAudioRenderer *r in sy.renderers) ApplyPitch(r);
            if (sy.rate > 0) sy.rate = s;   // хук сохранит выбранную скорость
        }
    });
    YMCLogExt([NSString stringWithFormat:@"скорость воспроизведения: %.2f", s]);
    Notify();
}

static void hookPlay(AVPlayer *self, SEL _cmd) {
    YMCPlayerRegister(self);
    ((void (*)(id, SEL))gOrigPlay)(self, _cmd);
    float s = YMCSpeed();
    if (s != 1.0f) {
        YMCPlayerItemHook(self.currentItem);
        self.rate = s;
    }
}

void YMCInstallPlayHook(void) {
    if (gOrigPlay) return;
    InstallSyncHooks();
    Method m = class_getInstanceMethod([AVPlayer class], @selector(play));
    if (m) gOrigPlay = method_setImplementation(m, (IMP)hookPlay);
    YMCLogExt([NSString stringWithFormat:@"перехват play: %@", m ? @"✓" : @"✗"]);
}

static NSDate *gSleepEnd;
static NSTimer *gSleepTimer;

static void SetVolume(float v) {
    for (AVPlayer *p in AllPlayers()) p.volume = v;
    for (AVSampleBufferRenderSynchronizer *sy in AllSyncs()) for (AVSampleBufferAudioRenderer *r in sy.renderers) r.volume = v;
}

static void SleepTick(void) {
    NSTimeInterval rem = gSleepEnd ? [gSleepEnd timeIntervalSinceNow] : 0;
    if (rem <= 0) {
        for (AVPlayer *p in AllPlayers()) if (p.rate > 0) [p pause];
        for (AVSampleBufferRenderSynchronizer *sy in AllSyncs()) if (sy.rate > 0) sy.rate = 0;
        SetVolume(1);
        [gSleepTimer invalidate]; gSleepTimer = nil; gSleepEnd = nil;
        YMCLogExt(@"таймер сна: воспроизведение остановлено");
    } else if (rem <= 10) {
        SetVolume((float)MAX(0.05, rem / 10.0)); // плавное затухание
    }
    Notify();
}

void YMCSleepSet(NSInteger minutes) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [gSleepTimer invalidate]; gSleepTimer = nil;
        SetVolume(1);
        if (minutes <= 0) { gSleepEnd = nil; YMCLogExt(@"таймер сна выключен"); Notify(); return; }
        gSleepEnd = [NSDate dateWithTimeIntervalSinceNow:minutes * 60.0];
        gSleepTimer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) { SleepTick(); }];
        YMCLogExt([NSString stringWithFormat:@"таймер сна: %ld мин", (long)minutes]);
        Notify();
    });
}

NSTimeInterval YMCSleepRemaining(void) { return gSleepEnd ? MAX(0, [gSleepEnd timeIntervalSinceNow]) : 0; }

#pragma mark - аналитика

static NSInteger gBlocked;

BOOL YMCBlockAnalytics(void) {
    id v = [UD() objectForKey:@"ymc_block_analytics"];
    return v ? [v boolValue] : NO;
}
void YMCSetBlockAnalytics(BOOL on) { [UD() setBool:on forKey:@"ymc_block_analytics"]; YMCLogExt(on ? @"блокировка аналитики включена" : @"блокировка аналитики выключена"); Notify(); }

BOOL YMCIsAnalyticsHost(NSString *host) {
    NSString *h = host.lowercaseString;
    if (!h.length) return NO;
    return [h hasSuffix:@"appmetrica.yandex.net"] || [h hasSuffix:@"appmetrica.yandex.com"] ||
           [h isEqualToString:@"mc.yandex.ru"] || [h isEqualToString:@"mc.yandex.com"];
}

void YMCNoteBlocked(void) { __atomic_add_fetch(&gBlocked, 1, __ATOMIC_RELAXED); Notify(); }
NSInteger YMCBlockedCount(void) { return gBlocked; }

#pragma mark - тексты с lrclib

BOOL YMCLrclibEnabled(void) {
    id v = [UD() objectForKey:@"ymc_lrclib"];
    return v ? [v boolValue] : YES;
}
void YMCSetLrclibEnabled(BOOL on) { [UD() setBool:on forKey:@"ymc_lrclib"]; YMCLogExt(on ? @"тексты lrclib включены" : @"тексты lrclib выключены"); }

NSDictionary *YMCLrclibLyrics(NSString *tid) {
    NSDictionary *info = YMCSeenInfo(tid);
    if (!info) return nil;
    static NSCache *cache; static dispatch_once_t o;
    dispatch_once(&o, ^{ cache = [NSCache new]; });
    id cached = [cache objectForKey:tid];
    if (cached) return [cached isKindOfClass:[NSDictionary class]] && [cached count] ? cached : nil;

    NSString *artist = [[info[@"a"] componentsSeparatedByString:@","].firstObject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSURLComponents *c = [NSURLComponents componentsWithString:@"https://lrclib.net/api/search"];
    NSMutableArray *q = [NSMutableArray arrayWithObject:[NSURLQueryItem queryItemWithName:@"track_name" value:info[@"t"]]];
    if (artist.length) [q addObject:[NSURLQueryItem queryItemWithName:@"artist_name" value:artist]];
    c.queryItems = q;
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:c.URL];
    [r setValue:@"YMcensure (https://t.me/censuregram)" forHTTPHeaderField:@"User-Agent"];
    NSData *d = SyncGet(r, NULL);
    id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    NSDictionary *best = nil;
    double want = [info[@"d"] doubleValue] / 1000.0, bestDiff = 1e9;
    if ([j isKindOfClass:[NSArray class]]) for (id e in j) {
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        BOOL hasText = [e[@"syncedLyrics"] isKindOfClass:[NSString class]] || [e[@"plainLyrics"] isKindOfClass:[NSString class]];
        if (!hasText) continue;
        double diff = want > 0 ? fabs([e[@"duration"] doubleValue] - want) : 0;
        if (want > 0 && diff > 4) continue; // другая запись — текст не подойдёт
        if (diff < bestDiff) { bestDiff = diff; best = e; }
    }
    NSString *syn = [best[@"syncedLyrics"] isKindOfClass:[NSString class]] ? best[@"syncedLyrics"] : nil;
    NSString *pl = [best[@"plainLyrics"] isKindOfClass:[NSString class]] ? best[@"plainLyrics"] : nil;
    NSDictionary *out = (syn.length || pl.length) ? @{@"synced": syn ?: @"", @"plain": pl ?: @""} : @{};
    [cache setObject:out forKey:tid];
    YMCLogExt([NSString stringWithFormat:@"lrclib: трек %@ — %@", tid, out.count ? @"текст найден" : @"не найден"]);
    return out.count ? out : nil;
}

#pragma mark - источник списка

NSString *YMCDefaultListURL(void) { return @"https://raw.githubusercontent.com/fcensor-data/FkCensorData/refs/heads/main/list_v2.json"; }

NSString *YMCListURL(void) {
    NSString *u = [UD() stringForKey:@"ymc_list_url"];
    return u.length ? u : YMCDefaultListURL();
}

void YMCSetListURL(NSString *url) {
    NSString *u = [url stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (u.length && [u hasPrefix:@"https://"]) [UD() setObject:u forKey:@"ymc_list_url"];
    else [UD() removeObjectForKey:@"ymc_list_url"];
    YMCLogExt([NSString stringWithFormat:@"источник списка: %@", YMCListURL()]);
}

#pragma mark - дополнительный список и свои подмены

NSString *YMCExtraListURL(void) { return [UD() stringForKey:@"ymc_extra_list_url"] ?: @""; }

void YMCSetExtraListURL(NSString *url) {
    NSString *u = [url stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (u.length && [u hasPrefix:@"https://"]) [UD() setObject:u forKey:@"ymc_extra_list_url"];
    else [UD() removeObjectForKey:@"ymc_extra_list_url"];
    YMCLogExt([NSString stringWithFormat:@"дополнительный список: %@", YMCExtraListURL().length ? YMCExtraListURL() : @"выключен"]);
}

static NSDictionary *UserSubs(void) {
    id d = [UD() objectForKey:@"ymc_user_subs"];
    return [d isKindOfClass:[NSDictionary class]] ? d : @{};
}

NSString *YMCUserSubURL(NSString *tid) { return tid.length ? UserSubs()[tid] : nil; }

BOOL YMCUserSubSet(NSString *tid, NSString *url) {
    NSString *id_ = [tid stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *u = [url stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSRange c = [id_ rangeOfString:@":"];
    if (c.location != NSNotFound) id_ = [id_ substringToIndex:c.location];
    if (!id_.length || [id_ rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location != NSNotFound) return NO;
    if (![u hasPrefix:@"https://"] || [NSURL URLWithString:u] == nil) return NO;
    NSMutableDictionary *m = [UserSubs() mutableCopy];
    m[id_] = u;
    [UD() setObject:m forKey:@"ymc_user_subs"];
    YMCLogExt([NSString stringWithFormat:@"своя подмена: трек %@ -> %@", id_, u]);
    Notify();
    return YES;
}

void YMCUserSubsClear(void) { [UD() removeObjectForKey:@"ymc_user_subs"]; YMCLogExt(@"свои подмены очищены"); Notify(); }
NSInteger YMCUserSubsCount(void) { return (NSInteger)UserSubs().count; }
