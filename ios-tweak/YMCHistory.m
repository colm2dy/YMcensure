#import <Foundation/Foundation.h>
#import "YMCHistory.h"

NSString *const YMCHistoryChanged = @"YMCHistoryChanged";

static NSMutableArray<NSMutableDictionary *> *gEntries;
static NSMutableDictionary<NSString *, NSDictionary *> *gMeta;
static NSObject *gLock;
static BOOL gSavePending;

static NSString *StorePath(void) {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    [[NSFileManager defaultManager] createDirectoryAtPath:base withIntermediateDirectories:YES attributes:nil error:nil];
    return [base stringByAppendingPathComponent:@"ymc_history.json"];
}

static void EnsureLoaded(void) {
    static dispatch_once_t o;
    dispatch_once(&o, ^{
        gLock = [NSObject new];
        gMeta = [NSMutableDictionary dictionary];
        gEntries = [NSMutableArray array];
        NSData *d = [NSData dataWithContentsOfFile:StorePath()];
        id arr = d ? [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers error:nil] : nil;
        if ([arr isKindOfClass:[NSArray class]]) {
            for (id e in arr) if ([e isKindOfClass:[NSMutableDictionary class]]) [gEntries addObject:e];
        }
    });
}

static void ScheduleSave(void) {
    if (gSavePending) return;
    gSavePending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSData *d;
        @synchronized (gLock) { gSavePending = NO; d = [NSJSONSerialization dataWithJSONObject:gEntries options:0 error:nil]; }
        if (d) [d writeToFile:StorePath() atomically:YES];
    });
}

static void Changed(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ [[NSNotificationCenter defaultCenter] postNotificationName:YMCHistoryChanged object:nil]; });
}

void YMCHistoryNoteMeta(NSString *tid, NSString *title, NSString *artist, NSString *cover) {
    if (!tid.length || !title.length) return;
    EnsureLoaded();
    @synchronized (gLock) {
        if (gMeta.count > 8000) [gMeta removeAllObjects];
        gMeta[tid] = @{@"t": title, @"a": artist ?: @"", @"c": cover ?: @""};
    }
}

void YMCHistoryAdd(NSString *tid, NSInteger status) {
    if (!tid.length) return;
    EnsureLoaded();
    double now = [[NSDate date] timeIntervalSince1970];
    @synchronized (gLock) {
        // один и тот же трек в пределах 90 секунд — одна запись (приложение запрашивает звук заранее и повторно)
        for (NSUInteger i = 0; i < MIN((NSUInteger)10, gEntries.count); i++) {
            NSMutableDictionary *e = gEntries[i];
            if ([e[@"id"] isEqual:tid] && now - [e[@"ts"] doubleValue] < 90) {
                NSInteger old = [e[@"s"] integerValue];
                if ((old == YMCStatusNone && status == YMCStatusReplaced) || (old == YMCStatusError && status != YMCStatusError)) {
                    e[@"s"] = @(status);
                    ScheduleSave();
                    Changed();
                }
                return;
            }
        }
        NSMutableDictionary *e = [@{@"id": tid, @"ts": @(now), @"s": @(status)} mutableCopy];
        NSDictionary *m = gMeta[tid];
        if (m) { e[@"t"] = m[@"t"]; e[@"a"] = m[@"a"]; e[@"c"] = m[@"c"]; }
        [gEntries insertObject:e atIndex:0];
        if (gEntries.count > 600) [gEntries removeObjectsInRange:NSMakeRange(600, gEntries.count - 600)];
        ScheduleSave();
    }
    Changed();
}

NSArray<NSDictionary *> *YMCHistoryEntries(void) {
    EnsureLoaded();
    NSMutableArray *out = [NSMutableArray array];
    @synchronized (gLock) {
        for (NSDictionary *e in gEntries) {
            NSMutableDictionary *c = [e mutableCopy];
            if (![c[@"t"] length]) {   // название могло стать известно позже запроса звука
                NSDictionary *m = gMeta[c[@"id"]];
                if (m) { c[@"t"] = m[@"t"]; c[@"a"] = m[@"a"]; c[@"c"] = m[@"c"]; }
            }
            [out addObject:c];
        }
    }
    return out;
}

void YMCHistoryClear(void) {
    EnsureLoaded();
    @synchronized (gLock) { [gEntries removeAllObjects]; ScheduleSave(); }
    Changed();
}
