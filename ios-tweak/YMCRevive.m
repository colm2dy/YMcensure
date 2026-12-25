#import <Foundation/Foundation.h>
#import "YMCRevive.h"
#import "YMCExtras.h"
#import "YMCUI.h"

#pragma mark - помощники

static id MCopy(id o) {
    if (!o) return nil;
    NSData *d = [NSJSONSerialization dataWithJSONObject:@[o] options:0 error:nil];
    NSArray *a = d ? [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers | NSJSONReadingMutableLeaves error:nil] : nil;
    return a.firstObject;
}

static NSString *IdOf(id x) {
    id v = [x isKindOfClass:[NSDictionary class]] ? x[@"id"] : x;
    NSString *s = [v isKindOfClass:[NSNumber class]] ? [v stringValue] : ([v isKindOfClass:[NSString class]] ? v : @"");
    NSRange c = [s rangeOfString:@":"];
    return c.location == NSNotFound ? s : [s substringToIndex:c.location];
}

static BOOL gIdIsString = YES;   // id треков в API: строка или число (определяем по настоящим ответам)
void YMCNoteTrackIdType(id v) {
    static dispatch_once_t o;
    if (![v isKindOfClass:[NSString class]] && ![v isKindOfClass:[NSNumber class]]) return;
    dispatch_once(&o, ^{ gIdIsString = [v isKindOfClass:[NSString class]]; YMCLogExt([NSString stringWithFormat:@"формат id трека в API: %@", gIdIsString ? @"строка" : @"число"]); });
}
void YMCNoteRealTrackShape(NSString *shape) {
    static int n = 0;
    if (n < 2) { n++; YMCLogExt([NSString stringWithFormat:@"настоящий трек, схема: %@", shape]); }
}
static BOOL IsCustom(NSString *s) { return [s longLongValue] >= 600000000000000LL; }

static NSDictionary *SubMeta(NSString *key, NSString *k) {
    id d = YMCMeta()[key][k];
    return [d isKindOfClass:[NSDictionary class]] ? d : nil;
}

BOOL YMCHasTrackMeta(NSString *tid) { return SubMeta(@"tracks", tid) != nil; }

static void InsertAt(NSMutableArray *list, id item, id index) {
    NSInteger n = (NSInteger)list.count;
    NSInteger i = [index isKindOfClass:[NSNumber class]] ? [index integerValue] : -1;
    i = i < 0 ? n + i + 1 : i;
    [list insertObject:item atIndex:MAX(0, MIN(n, i))];
}

static NSString *LyricsURL(NSString *tid) {
    id fc = SubMeta(@"tracks", tid)[@"__fckCensor"];
    id u = [fc isKindOfClass:[NSDictionary class]] ? fc[@"lyrics"] : nil;
    if (![u isKindOfClass:[NSString class]] || ![u length]) return nil;
    return [u containsString:@"://"] ? u : [@"https://" stringByAppendingString:u];
}
static BOOL LyricsSync(NSString *url) {
    return [[[[url componentsSeparatedByString:@"?"].firstObject lowercaseString] pathExtension] isEqualToString:@"lrc"];
}

#pragma mark - сеть (синхронно, из фоновой очереди)

static NSURLSession *FetchSession(void) {
    static NSURLSession *s; static dispatch_once_t o;
    dispatch_once(&o, ^{
        NSURLSessionConfiguration *c = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        c.protocolClasses = @[];
        c.timeoutIntervalForRequest = 15;
        c.HTTPCookieStorage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
        s = [NSURLSession sessionWithConfiguration:c];
    });
    return s;
}

static NSData *SyncGet(NSURLRequest *r) {
    __block NSData *out = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [[FetchSession() dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *resp, NSError *e) {
        if (!e && [resp isKindOfClass:[NSHTTPURLResponse class]] && [(NSHTTPURLResponse *)resp statusCode] == 200) out = d;
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 14 * NSEC_PER_SEC));
    return out;
}

// запрос к API Яндекса с теми же заголовками (авторизация), что у приложения
static NSMutableURLRequest *ApiRequest(NSURLRequest *orig, NSString *pathAndQuery) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[@"https://api.music.yandex.net" stringByAppendingString:pathAndQuery]]];
    r.HTTPMethod = @"GET";
    for (NSString *k in orig.allHTTPHeaderFields) {
        NSString *lk = k.lowercaseString;
        if ([lk hasPrefix:@"content-"] || [lk isEqualToString:@"accept-encoding"] || [lk isEqualToString:@"range"] || [lk isEqualToString:@"if-none-match"]) continue;
        [r setValue:orig.allHTTPHeaderFields[k] forHTTPHeaderField:k];
    }
    return r;
}

static NSArray *FetchTracks(NSArray<NSString *> *ids, NSURLRequest *orig) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger i = 0; i < ids.count; i += 40) {
        NSArray *chunk = [ids subarrayWithRange:NSMakeRange(i, MIN((NSUInteger)40, ids.count - i))];
        NSData *d = SyncGet(ApiRequest(orig, [@"/tracks?track-ids=" stringByAppendingString:[chunk componentsJoinedByString:@","]]));
        id j = d ? [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers | NSJSONReadingMutableLeaves error:nil] : nil;
        id res = [j isKindOfClass:[NSDictionary class]] ? j[@"result"] : nil;
        if ([res isKindOfClass:[NSArray class]]) for (id t in res) if ([t isKindOfClass:[NSMutableDictionary class]]) [out addObject:t];
    }
    return out;
}

#pragma mark - альбомы и треки из записей базы

static NSArray<NSNumber *> *TrackPositionIn(NSString *aid, NSString *tid) {
    NSArray *vols = SubMeta(@"albums", aid)[@"volumes"];
    if (![vols isKindOfClass:[NSArray class]]) return nil;
    for (NSUInteger v = 0; v < vols.count; v++) {
        NSArray *vol = vols[v];
        for (NSUInteger i = 0; i < vol.count; i++) if ([IdOf(vol[i]) isEqualToString:tid]) return @[@(v + 1), @(i + 1)];
    }
    return nil;
}

static NSInteger AlbumTrackCount(NSDictionary *am) {
    NSInteger n = 0;
    id vols = am[@"volumes"];
    if ([vols isKindOfClass:[NSArray class]]) for (id v in vols) if ([v isKindOfClass:[NSArray class]]) n += [v count];
    return n;
}

// поля, которые запись базы задаёт альбому (без трек-листа)
static NSMutableDictionary *AlbumSpoof(NSString *aid) {
    NSDictionary *raw = SubMeta(@"albums", aid);
    if (!raw) return nil;
    NSMutableDictionary *a = MCopy(raw);
    NSDictionary *fc = [a[@"__fckCensor"] isKindOfClass:[NSDictionary class]] ? a[@"__fckCensor"] : nil;
    [a removeObjectForKey:@"__fckCensor"];
    if ([a[@"volumes"] isKindOfClass:[NSArray class]]) {
        NSInteger n = AlbumTrackCount(raw);
        a[@"trackCount"] = @(n);
        a[@"type"] = n > 1 ? @"album" : @"single";
    }
    [a removeObjectForKey:@"volumes"];
    if ((![a[@"artists"] isKindOfClass:[NSArray class]] || ![a[@"artists"] count]) && [fc[@"trackArtists"] isKindOfClass:[NSArray class]]) a[@"artists"] = MCopy(fc[@"trackArtists"]);
    if (a[@"coverUri"]) {
        if (!a[@"ogImage"]) a[@"ogImage"] = a[@"coverUri"];
        if (!a[@"cover"]) a[@"cover"] = @{@"uri": a[@"coverUri"]};
    }
    if (!a[@"year"] && [a[@"releaseDate"] isKindOfClass:[NSString class]] && [a[@"releaseDate"] length] >= 4) a[@"year"] = @([[a[@"releaseDate"] substringToIndex:4] integerValue]);
    return a.count ? a : nil;
}

// альбом целиком, как отдаёт его API (для удалённых и «своих» альбомов)
static NSMutableDictionary *AlbumDTO(NSString *aid) {
    NSMutableDictionary *sp = AlbumSpoof(aid);
    if (!sp) return nil;
    NSMutableDictionary *a = [@{@"title": @"Без названия", @"type": @"album", @"metaType": @"music", @"availableForPremiumUsers": @YES,
                                @"availableForMobile": @YES, @"availablePartially": @NO, @"labels": @[], @"genre": @"", @"artists": @[],
                                @"trackCount": @0, @"likesCount": @0, @"recent": @NO, @"veryImportant": @NO, @"bests": @[],
                                @"disclaimers": @[], @"sortOrder": @"asc"} mutableCopy];
    [a addEntriesFromDictionary:sp];
    a[@"id"] = @([aid longLongValue]);
    a[@"available"] = @YES;
    return a;
}

static NSMutableDictionary *BuildTrackDTO(NSString *tid) {
    NSDictionary *tm = SubMeta(@"tracks", tid);
    if (!tm) return nil;
    NSString *aid = YMCMeta()[@"trackAlbums"][tid];
    NSMutableDictionary *album = aid ? AlbumDTO(aid) : nil;
    NSString *cover = tm[@"coverUri"] ?: album[@"coverUri"] ?: @"";
    NSMutableDictionary *t = [@{
        @"id": gIdIsString ? tid : (id)@([tid longLongValue]), @"realId": tid, @"title": tm[@"title"] ?: @"Без названия",
        @"available": @YES, @"availableForPremiumUsers": @YES, @"availableFullWithoutPermission": @YES,
        @"availableForOptions": @[], @"disclaimers": @[], @"storageDir": @"",
        @"durationMs": tm[@"durationMs"] ?: @0, @"fileSize": @0,
        @"artists": MCopy(tm[@"artists"]) ?: @[],
        @"coverUri": cover, @"ogImage": cover,
        @"type": @"music", @"rememberPosition": @NO, @"trackSharingFlag": @"COVER_ONLY", @"trackSource": @"OWN",
    } mutableCopy];
    if (album) {
        NSArray *pos = TrackPositionIn(aid, tid);
        if (pos) album[@"trackPosition"] = @{@"volume": pos[0], @"index": pos[1]};
        t[@"albums"] = @[album];
    } else t[@"albums"] = @[];
    static int shown = 0;
    if (shown < 2) { shown++; YMCLogExt([NSString stringWithFormat:@"свой трек %@, схема: %@", tid, YMCShapeString(t)]); }
    return t;   // остальное (текст, метки) добавит YMCFixTrack
}

BOOL YMCFixTrack(NSMutableDictionary *d, NSString *tid) {
    NSDictionary *tm = SubMeta(@"tracks", tid);
    NSString *rep = YMCReplacementURL(tid);
    if (!tm && !rep) return NO;
    if (tm) {
        for (NSString *k in tm) {
            if ([k isEqualToString:@"__fckCensor"]) continue;
            d[k] = MCopy(tm[k]);
        }
    }
    if (d[@"coverUri"] && !d[@"ogImage"]) d[@"ogImage"] = d[@"coverUri"];
    if (rep) {
        d[@"available"] = @YES;
        [d removeObjectForKey:@"error"];
        if (d[@"availableForPremiumUsers"]) d[@"availableForPremiumUsers"] = @YES;
        if (d[@"availableFullWithoutPermission"]) d[@"availableFullWithoutPermission"] = @YES;
        if ([d[@"disclaimers"] isKindOfClass:[NSArray class]]) {
            NSMutableArray *keep = [NSMutableArray array];
            for (id x in d[@"disclaimers"]) if (![[x description] containsString:@"65256e7f0ec8594f3459e3fa"]) [keep addObject:x];
            d[@"disclaimers"] = keep;
        }
    }
    NSString *ly = LyricsURL(tid);
    if (ly) { d[@"lyricsInfo"] = @{@"hasAvailableTextLyrics": @YES, @"hasAvailableSyncLyrics": @(LyricsSync(ly))}; d[@"lyricsAvailable"] = @YES; }
    // у удалённых треков альбомов нет — подставляем альбом из базы
    NSString *aid = YMCMeta()[@"trackAlbums"][tid];
    if (aid && (![d[@"albums"] isKindOfClass:[NSArray class]] || ![d[@"albums"] count])) {
        NSMutableDictionary *al = AlbumDTO(aid);
        if (al) {
            NSArray *pos = TrackPositionIn(aid, tid);
            if (pos) al[@"trackPosition"] = @{@"volume": pos[0], @"index": pos[1]};
            d[@"albums"] = @[al];
            if (!d[@"coverUri"] && al[@"coverUri"]) { d[@"coverUri"] = al[@"coverUri"]; d[@"ogImage"] = al[@"coverUri"]; }
        }
    }
    return YES;
}

BOOL YMCFixAlbumStub(NSMutableDictionary *d) {
    NSString *aid = IdOf(d);
    if (!aid.length || !d[@"error"] || d[@"title"]) return NO;
    NSMutableDictionary *dto = AlbumDTO(aid);
    if (!dto) return NO;
    [d removeObjectForKey:@"error"];
    [d addEntriesFromDictionary:dto];
    return YES;
}

#pragma mark - вставки в страницы исполнителя

static NSArray<NSDictionary *> *ArtistIns(NSString *aid, NSString *type) {
    NSDictionary *a = YMCMeta()[@"insertions"][aid];
    id src = [a isKindOfClass:[NSDictionary class]] ? a[type] : nil;
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    if ([src isKindOfClass:[NSArray class]]) {
        for (id x in src) {
            if (![x isKindOfClass:[NSDictionary class]]) continue;
            NSString *rid = IdOf(x[@"releaseId"]);
            if (!rid.length || [seen containsObject:rid]) continue;
            [seen addObject:rid];
            [out addObject:@{@"id": rid, @"index": x[@"index"] ?: [NSNull null]}];
        }
    }
    if ([type isEqualToString:@"tracks"]) {
        id pop = YMCMeta()[@"artists"][aid][@"__fckCensor"][@"popular"];
        if ([pop isKindOfClass:[NSArray class]] && [pop count]) {
            NSMutableArray *order = [NSMutableArray array];
            for (id p in pop) [order addObject:[p description]];
            NSMutableArray *idx = [NSMutableArray array];
            for (NSUInteger i = 0; i < out.count; i++) [idx addObject:@(i)];
            [idx sortUsingComparator:^NSComparisonResult(NSNumber *x, NSNumber *y) {
                NSUInteger rx = [order indexOfObject:out[x.unsignedIntegerValue][@"id"]], ry = [order indexOfObject:out[y.unsignedIntegerValue][@"id"]];
                if (rx == NSNotFound) rx = order.count; if (ry == NSNotFound) ry = order.count;
                if (rx != ry) return rx < ry ? NSOrderedAscending : NSOrderedDescending;
                return [x compare:y];
            }];
            NSMutableArray *sorted = [NSMutableArray array];
            for (NSNumber *i in idx) [sorted addObject:out[i.unsignedIntegerValue]];
            return sorted;
        }
    }
    return out;
}

// треки по id: «свои» строим сами, настоящие запрашиваем у API
static NSDictionary<NSString *, NSMutableDictionary *> *ResolveTracks(NSArray<NSString *> *ids, NSURLRequest *req) {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    NSMutableArray *real = [NSMutableArray array];
    for (NSString *i in ids) {
        if (IsCustom(i)) { NSMutableDictionary *t = BuildTrackDTO(i); if (t) m[i] = t; }
        else [real addObject:i];
    }
    if (real.count) for (NSMutableDictionary *t in FetchTracks(real, req)) m[IdOf(t)] = t;
    return m;
}

static BOOL ArtistTracks(NSString *aid, NSMutableDictionary *root, NSURLRequest *req) {
    id res = root[@"result"];
    NSMutableArray *list = nil; NSMutableDictionary *pager = nil;
    if ([res isKindOfClass:[NSMutableDictionary class]]) {
        NSMutableDictionary *body = res;
        pager = [body[@"pager"] isKindOfClass:[NSMutableDictionary class]] ? body[@"pager"] : nil;
        if ([pager[@"page"] integerValue] > 0) return NO;
        list = [body[@"tracks"] isKindOfClass:[NSMutableArray class]] ? body[@"tracks"] : nil;
        if (!list) { if (!pager) return NO; list = [NSMutableArray array]; body[@"tracks"] = list; }
    } else if ([res isKindOfClass:[NSMutableArray class]]) list = res;
    else return NO;
    NSMutableSet *have = [NSMutableSet set];
    for (id t in list) [have addObject:IdOf(t)];
    NSMutableArray *ins = [NSMutableArray array];
    for (NSDictionary *x in ArtistIns(aid, @"tracks")) if (![have containsObject:x[@"id"]]) [ins addObject:x];
    if (!ins.count) return NO;
    NSMutableArray *ids = [NSMutableArray array];
    for (NSDictionary *x in ins) [ids addObject:x[@"id"]];
    NSDictionary *tr = ResolveTracks(ids, req);
    NSInteger added = 0;
    for (NSDictionary *x in ins) {
        NSMutableDictionary *t = tr[x[@"id"]];
        if (t) { InsertAt(list, t, x[@"index"]); added++; }
    }
    if (pager && [pager[@"total"] isKindOfClass:[NSNumber class]]) {
        pager[@"total"] = @([pager[@"total"] integerValue] + added);
        if ([pager[@"perPage"] isKindOfClass:[NSNumber class]] && [pager[@"perPage"] integerValue] < (NSInteger)list.count) pager[@"perPage"] = @(list.count);
    }
    YMCLogExt([NSString stringWithFormat:@"возврат: артист %@, добавлено треков %ld", aid, (long)added]);
    return added > 0;
}

static NSDate *AlbumDate(NSDictionary *a) {
    NSString *d = a[@"releaseDate"];
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"yyyy-MM-dd"; f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    if ([d isKindOfClass:[NSString class]] && d.length >= 10) { NSDate *x = [f dateFromString:[d substringToIndex:10]]; if (x) return x; }
    if ([a[@"year"] integerValue] > 0) return [f dateFromString:[NSString stringWithFormat:@"%ld-01-01", (long)[a[@"year"] integerValue]]];
    return nil;
}

static void InsertByDate(NSMutableArray *list, id item, NSDate *date, NSDate *(^dateOf)(id)) {
    NSInteger at = (NSInteger)list.count;
    if (date) for (NSUInteger i = 0; i < list.count; i++) { NSDate *x = dateOf(list[i]); if (x && [x compare:date] == NSOrderedAscending) { at = (NSInteger)i; break; } }
    [list insertObject:item atIndex:at];
}

static NSDictionary *AlbumItemFrom(NSDictionary *a) {
    NSMutableArray *arts = [NSMutableArray array];
    for (NSDictionary *ar in a[@"artists"] ?: @[]) [arts addObject:@{@"id": ar[@"id"] ?: @0, @"name": ar[@"name"] ?: @"", @"various": @NO}];
    NSString *date = a[@"releaseDate"];
    NSMutableDictionary *data = [@{@"album": @{@"id": a[@"id"], @"title": a[@"title"] ?: @"", @"cover": @{@"uri": a[@"coverUri"] ?: @""},
                                               @"contentRestrictions": @{@"available": @YES, @"disclaimers": @[]}},
                                   @"artists": arts} mutableCopy];
    if (date) data[@"releaseDate"] = date;
    return @{@"type": @"album_item", @"data": data};
}

// /artists/{id}/albums: список альбомов исполнителя; /blocks/artist-albums: список элементов
static BOOL ArtistAlbums(NSString *aid, NSMutableDictionary *root, BOOL items) {
    id res = root[@"result"];
    NSMutableArray *list = nil; NSMutableDictionary *pager = nil;
    if ([res isKindOfClass:[NSMutableDictionary class]]) {
        pager = [res[@"pager"] isKindOfClass:[NSMutableDictionary class]] ? res[@"pager"] : nil;
        if ([pager[@"page"] integerValue] > 0) return NO;
        list = [res[items ? @"items" : @"albums"] isKindOfClass:[NSMutableArray class]] ? res[items ? @"items" : @"albums"] : nil;
    } else if (!items && [res isKindOfClass:[NSMutableArray class]]) list = res;
    if (!list) return NO;
    NSMutableSet *have = [NSMutableSet set];
    for (id x in list) {
        id al = items ? x[@"data"][@"album"] : x;
        if ([al isKindOfClass:[NSDictionary class]]) [have addObject:IdOf(al)];
    }
    NSInteger added = 0;
    for (NSDictionary *x in ArtistIns(aid, @"albums")) {
        if ([have containsObject:x[@"id"]]) continue;
        NSMutableDictionary *a = AlbumDTO(x[@"id"]);
        if (!a) continue;
        id item = items ? AlbumItemFrom(a) : a;
        if ([x[@"index"] isKindOfClass:[NSNumber class]]) InsertAt(list, item, x[@"index"]);
        else InsertByDate(list, item, AlbumDate(a), ^NSDate *(id e) { return AlbumDate(items ? e[@"data"] : e); });
        added++;
    }
    if (added && pager && [pager[@"total"] isKindOfClass:[NSNumber class]]) pager[@"total"] = @([pager[@"total"] integerValue] + added);
    if (added) YMCLogExt([NSString stringWithFormat:@"возврат: артист %@, добавлено альбомов %ld", aid, (long)added]);
    return added > 0;
}

// «Популярные треки» у исполнителя, у которого Яндекс всё удалил, блока нет — ставим его
static BOOL EnsureTracksBlock(NSString *aid, NSMutableDictionary *root) {
    if (![ArtistIns(aid, @"tracks") count]) return NO;
    id body = root[@"result"];
    if (![body isKindOfClass:[NSMutableDictionary class]] || ![body[@"blocks"] isKindOfClass:[NSMutableArray class]]) return NO;
    __block BOOL found = NO; __block NSMutableDictionary *wrapper = nil;
    NSMutableArray *lists = [NSMutableArray array];
    __block void (^scan)(id);
    __weak __block void (^weakScan)(id);
    scan = ^(id blocks) {
        if (![blocks isKindOfClass:[NSMutableArray class]]) return;
        [lists addObject:blocks];
        for (id b in blocks) {
            if (![b isKindOfClass:[NSMutableDictionary class]]) continue;
            if ([b[@"type"] isEqual:@"ARTIST_POPULAR_TRACKS"]) found = YES;
            if ([b[@"type"] isEqual:@"ARTIST_POPULAR_TRACKS_AND_RELEASES"] && !wrapper) wrapper = b;
            id dd = b[@"data"];
            if ([dd isKindOfClass:[NSDictionary class]]) {
                if ([dd[@"tabs"] isKindOfClass:[NSArray class]]) for (id t in dd[@"tabs"]) if ([t isKindOfClass:[NSDictionary class]]) weakScan(t[@"blocks"]);
                weakScan(dd[@"blocks"]);
            }
        }
    };
    weakScan = scan;
    scan(body[@"blocks"]);
    if (found) return NO;
    NSMutableDictionary *block = [@{@"id": @"artist_popular_tracks", @"type": @"ARTIST_POPULAR_TRACKS",
        @"data": [@{@"title": @"Популярные треки", @"showPolicy": @"SHOW_AND_LOAD",
                    @"viewAllAction": @{@"deeplink": [NSString stringWithFormat:@"yandexmusic://artist/%@/all/tracks", aid], @"weblink": [NSString stringWithFormat:@"/artist/%@/tracks", aid]},
                    @"source": @{@"uri": [NSString stringWithFormat:@"/artists/%@/tracks", aid], @"countWeb": @0, @"count": @0}} mutableCopy]} mutableCopy];
    if (wrapper) {
        NSMutableDictionary *wd = [wrapper[@"data"] isKindOfClass:[NSMutableDictionary class]] ? wrapper[@"data"] : [NSMutableDictionary dictionary];
        wrapper[@"data"] = wd;
        NSMutableArray *bl = [wd[@"blocks"] isKindOfClass:[NSMutableArray class]] ? wd[@"blocks"] : [NSMutableArray array];
        wd[@"blocks"] = bl;
        [bl insertObject:block atIndex:0];
        return YES;
    }
    NSMutableArray *target = nil;
    for (NSMutableArray *l in lists) for (id b in l) if ([b[@"type"] isEqual:@"FAMILIAR_YOU_AND_ARTIST_PICK"] || [b[@"type"] isEqual:@"ARTIST_ALBUMS"]) { target = l; break; }
    if (!target) target = lists.firstObject;
    if (!target) return NO;
    [target insertObject:[@{@"id": @"artist_popular_tracks_and_releases", @"type": @"ARTIST_POPULAR_TRACKS_AND_RELEASES", @"data": @{@"blocks": @[block]}} mutableCopy] atIndex:0];
    return YES;
}

#pragma mark - альбом с треками

static NSData *AlbumResponse(NSString *aid, BOOL withTracks, NSInteger *st, NSData *data, NSURLRequest *req) {
    NSDictionary *am = SubMeta(@"albums", aid);
    if (!am) return nil;
    NSMutableDictionary *root = nil;
    if (*st == 200 && data.length) { id j = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers | NSJSONReadingMutableLeaves error:nil]; if ([j isKindOfClass:[NSMutableDictionary class]]) root = j; }
    else if (*st != 404) return nil;
    NSMutableDictionary *res = [root[@"result"] isKindOfClass:[NSMutableDictionary class]] ? root[@"result"] : nil;
    if (!res || res[@"error"]) {
        res = AlbumDTO(aid);
        if (!res) return nil;
        root = [@{@"invocationInfo": @{}, @"result": res} mutableCopy];
    } else {
        NSMutableDictionary *sp = AlbumSpoof(aid);
        if (sp) [res addEntriesFromDictionary:sp];
    }
    NSArray *vols = am[@"volumes"];
    if (withTracks && [vols isKindOfClass:[NSArray class]]) {
        NSMutableArray *ids = [NSMutableArray array];
        for (id v in vols) { NSMutableArray *row = [NSMutableArray array]; for (id x in v) [row addObject:IdOf(x)]; [ids addObject:row]; }
        NSMutableDictionary *have = [NSMutableDictionary dictionary];
        BOOL rich = !([[req.URL.query lowercaseString] containsString:@"richtracks=false"] || [[req.URL.query lowercaseString] containsString:@"rich-tracks=false"]);
        NSArray *existing = [res[@"volumes"] isKindOfClass:[NSArray class]] ? res[@"volumes"] : @[];
        for (id v in existing) if ([v isKindOfClass:[NSArray class]]) for (id t in v) if ([t isKindOfClass:[NSMutableDictionary class]] && t[@"title"]) have[IdOf(t)] = t;
        NSMutableArray *newVols = [NSMutableArray array];
        if (rich) {
            NSMutableArray *missing = [NSMutableArray array];
            for (NSArray *row in ids) for (NSString *i in row) if (!have[i]) [missing addObject:i];
            if (missing.count) [have addEntriesFromDictionary:ResolveTracks(missing, req)];
            for (NSArray *row in ids) {
                NSMutableArray *nr = [NSMutableArray array];
                for (NSString *i in row) if (have[i]) [nr addObject:have[i]];
                [newVols addObject:nr];
            }
        } else {
            for (NSArray *row in ids) { NSMutableArray *nr = [NSMutableArray array]; for (NSString *i in row) [nr addObject:[@{@"id": @([i longLongValue])} mutableCopy]]; [newVols addObject:nr]; }
        }
        res[@"volumes"] = newVols;
        res[@"trackCount"] = @(AlbumTrackCount(am));
        if ([res[@"pager"] isKindOfClass:[NSMutableDictionary class]]) { res[@"pager"][@"page"] = @0; res[@"pager"][@"total"] = @(AlbumTrackCount(am)); }
    }
    YMCLogExt([NSString stringWithFormat:@"возврат: альбом %@ (%@)", aid, withTracks ? @"с треками" : @"карточка"]);
    *st = 200;
    return [NSJSONSerialization dataWithJSONObject:root options:NSJSONWritingWithoutEscapingSlashes error:nil];
}

#pragma mark - вход

NSData *YMCReviveResponse(NSURL *url, NSInteger *status, NSData *data, NSURLRequest *req) {
    NSArray *p = [[url.path lowercaseString] componentsSeparatedByString:@"/"];
    NSMutableArray *c = [NSMutableArray array];
    for (NSString *x in p) if (x.length) [c addObject:x];
    if (c.count < 2) return nil;
    NSString *a = c[0], *id1 = c[1], *tail = c.count > 2 ? c[2] : @"";
    BOOL ok200 = (*status == 200 && data.length);

    if ([a isEqualToString:@"albums"] && c.count <= 3 && ([tail isEqualToString:@"with-tracks"] || c.count == 2)) {
        return AlbumResponse(id1, c.count == 3, status, data, req);
    }
    if (![a isEqualToString:@"artists"] || !ok200) return nil;
    BOOL isTracks = [tail isEqualToString:@"tracks"] && c.count == 3;
    BOOL isAlbums = [tail isEqualToString:@"albums"] && c.count == 3;
    BOOL isAlbumBlock = c.count == 4 && [tail isEqualToString:@"blocks"] && [c[3] isEqualToString:@"artist-albums"];
    BOOL isSkeleton = [tail isEqualToString:@"skeletons"];
    if (!isTracks && !isAlbums && !isAlbumBlock && !isSkeleton) return nil;
    NSMutableDictionary *root = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers | NSJSONReadingMutableLeaves error:nil];
    if (![root isKindOfClass:[NSMutableDictionary class]]) return nil;
    BOOL changed = NO;
    if (isTracks) changed = ArtistTracks(id1, root, req);
    else if (isAlbums) changed = ArtistAlbums(id1, root, NO);
    else if (isAlbumBlock) changed = ArtistAlbums(id1, root, YES);
    else if (isSkeleton) changed = EnsureTracksBlock(id1, root);
    return changed ? [NSJSONSerialization dataWithJSONObject:root options:NSJSONWritingWithoutEscapingSlashes error:nil] : nil;
}

#pragma mark - тексты песен

BOOL YMCIsLyricsURL(NSURL *url) {
    NSArray *p = [url.path componentsSeparatedByString:@"/"];
    NSMutableArray *c = [NSMutableArray array];
    for (NSString *x in p) if (x.length) [c addObject:x];
    return c.count == 3 && [c[0] isEqualToString:@"tracks"] && [c[2] isEqualToString:@"lyrics"];
}

static NSString *LrcToText(NSString *lrc) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *raw in [lrc componentsSeparatedByString:@"\n"]) {
        NSString *line = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        BOOL tagged = NO;
        while ([line hasPrefix:@"["] && [line containsString:@"]"]) {
            line = [[line substringFromIndex:[line rangeOfString:@"]"].location + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            tagged = YES;
        }
        if (tagged && !line.length && [raw containsString:@":"] && [raw rangeOfString:@"[0-9]:[0-9]" options:NSRegularExpressionSearch].location == NSNotFound) continue;
        [out addObject:line];
    }
    return [[out componentsJoinedByString:@"\n"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

NSData *YMCLyricsResponse(NSURL *url) {
    NSArray *c = [url.path componentsSeparatedByString:@"/"];
    NSString *tid = c.count > 2 ? IdOf(c[2]) : @"";
    NSString *ly = LyricsURL(tid);
    if (!ly) return nil;
    BOOL wantLrc = [[url.query uppercaseString] containsString:@"FORMAT=LRC"];
    BOOL sync = LyricsSync(ly);
    NSString *download = nil;
    if (wantLrc && sync) download = ly;           // клиент сам скачает .lrc с GitHub
    else {
        static NSCache *cache; static dispatch_once_t o; dispatch_once(&o, ^{ cache = [NSCache new]; });
        NSString *text = [cache objectForKey:ly];
        if (!text) {
            NSData *d = SyncGet([NSURLRequest requestWithURL:[NSURL URLWithString:ly] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15]);
            text = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
            if (text) [cache setObject:text forKey:ly];
        }
        if (!text) return nil;
        NSString *body = sync ? LrcToText(text) : text;
        NSMutableCharacterSet *ok = [[NSCharacterSet alphanumericCharacterSet] mutableCopy];
        [ok addCharactersInString:@"-_.~"];
        download = [@"data:text/plain;charset=utf-8," stringByAppendingString:[body stringByAddingPercentEncodingWithAllowedCharacters:ok]];
    }
    NSDictionary *res = @{@"invocationInfo": @{}, @"result": @{@"downloadUrl": download, @"lyricId": @0, @"externalLyricId": @"", @"writers": @[],
                                                              @"major": @{@"id": @0, @"name": @"YMcensure", @"prettyName": @"YMcensure"}}};
    YMCLogExt([NSString stringWithFormat:@"текст: трек %@, %@", tid, wantLrc ? @"LRC" : @"TEXT"]);
    return [NSJSONSerialization dataWithJSONObject:res options:0 error:nil];
}

#pragma mark - собственные тексты и подключаемая база

BOOL YMCLyricsUpstreamOK(NSInteger status, NSData *data) {
    if (status != 200 || !data.length) return NO;
    id j = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    id res = [j isKindOfClass:[NSDictionary class]] ? j[@"result"] : nil;
    id dl = [res isKindOfClass:[NSDictionary class]] ? res[@"downloadUrl"] : nil;
    return [dl isKindOfClass:[NSString class]] && [dl length] > 0;
}

static NSData *LyricsEntryResponse(NSURL *url, NSDictionary *entry, NSString *source) {
    if (!entry) return nil;
    NSString *sync = entry[@"synced"], *plain = entry[@"plain"];
    BOOL wantLrc = [[url.query uppercaseString] containsString:@"FORMAT=LRC"];
    // Не выдаём обычный текст за синхронизированный: метки времени должны быть настоящими.
    NSString *body = wantLrc ? sync : (plain.length ? plain : LrcToText(sync ?: @""));
    if (!body.length) return nil;
    NSMutableCharacterSet *ok = [[NSCharacterSet alphanumericCharacterSet] mutableCopy];
    [ok addCharactersInString:@"-_.~"];
    NSString *download = [@"data:text/plain;charset=utf-8," stringByAppendingString:[body stringByAddingPercentEncodingWithAllowedCharacters:ok]];
    NSDictionary *res = @{@"invocationInfo": @{}, @"result": @{@"downloadUrl": download, @"lyricId": @0, @"externalLyricId": @"", @"writers": @[],
                                                              @"major": @{@"id": @0, @"name": source, @"prettyName": source}}};
    return [NSJSONSerialization dataWithJSONObject:res options:0 error:nil];
}

static NSString *LyricsTrackID(NSURL *url) {
    NSArray *c = [url.path componentsSeparatedByString:@"/"];
    return c.count > 2 ? IdOf(c[2]) : @"";
}

NSData *YMCUserLyricsResponse(NSURL *url) {
    return LyricsEntryResponse(url, YMCUserLyrics(LyricsTrackID(url)), @"Свои тексты");
}

NSData *YMCSourceLyricsResponse(NSURL *url) {
    return LyricsEntryResponse(url, YMCSourceLyrics(LyricsTrackID(url)), @"База текстов");
}
