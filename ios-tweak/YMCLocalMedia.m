#import "YMCLocalMedia.h"
#import <AVFoundation/AVFoundation.h>
#import <math.h>

static NSString *const YMCLocalErrorDomain = @"YMcensure.LocalMedia";
static NSError *LocalError(NSString *message) {
    return [NSError errorWithDomain:YMCLocalErrorDomain code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}

static BOOL Fail(NSError **error, NSString *message) {
    if (error) *error = LocalError(message);
    return NO;
}

static NSString *LimitedText(id value, NSString *fallback) {
    if (![value isKindOfClass:[NSString class]]) return fallback;
    NSString *clean = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return clean.length ? (clean.length <= 512 ? clean : [clean substringToIndex:512]) : fallback;
}

static BOOL AllowedExtension(NSString *extension) {
    static NSSet *types; static dispatch_once_t once;
    dispatch_once(&once, ^{ types = [NSSet setWithArray:@[@"mp3",@"m4a",@"aac",@"flac",@"wav",@"aiff",@"aif",@"caf",@"alac",@"mp4"]]; });
    return [types containsObject:extension.lowercaseString];
}

static BOOL ValidID(id value) {
    if (![value isKindOfClass:[NSString class]]) return NO;
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:value];
    return uuid && [uuid.UUIDString isEqualToString:value];
}

// Only generated filenames can map to storage; external path components never become a filesystem path.
static BOOL ValidTrack(id object) {
    if (![object isKindOfClass:[NSDictionary class]]) return NO;
    NSString *identifier = object[@"id"], *file = object[@"file"];
    if (!ValidID(identifier) || ![file isKindOfClass:[NSString class]] ||
        ![file.stringByDeletingPathExtension isEqualToString:identifier] ||
        ![file.lastPathComponent isEqualToString:file] || !AllowedExtension(file.pathExtension)) return NO;
    return [object[@"title"] isKindOfClass:[NSString class]] && [object[@"artist"] isKindOfClass:[NSString class]] &&
           [object[@"duration"] isKindOfClass:[NSNumber class]] && isfinite([object[@"duration"] doubleValue]) &&
           [object[@"duration"] doubleValue] > 0;
}

@interface YMCLocalMediaStore ()
@property(nonatomic, strong) NSURL *directory;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *records;
@end

@implementation YMCLocalMediaStore
+ (instancetype)defaultStore:(NSError **)error {
    NSURL *base = [[NSFileManager defaultManager] URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:error];
    return base ? [[self alloc] initWithDirectory:[base URLByAppendingPathComponent:@"YMCLocalAudio" isDirectory:YES] error:error] : nil;
}

- (NSURL *)indexURL { return [self.directory URLByAppendingPathComponent:@"library.json"]; }
- (instancetype)initWithDirectory:(NSURL *)directory error:(NSError **)error {
    if (!(self = [super init])) return nil;
    if (!directory.isFileURL) { Fail(error, @"Нужна локальная папка."); return nil; }
    _directory = directory;
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    // Do not upload audio files to iCloud backup automatically.
    [directory setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    _records = [NSMutableArray array];
    if ([fm fileExistsAtPath:self.indexURL.path]) {
        NSData *bytes = [NSData dataWithContentsOfURL:self.indexURL options:0 error:error];
        if (!bytes) return nil;
        id json = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:error];
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"version"] isEqual:@1] || ![json[@"tracks"] isKindOfClass:[NSArray class]]) {
            Fail(error, @"Индекс медиатеки повреждён; файлы не изменены."); return nil;
        }
        NSMutableSet *ids = [NSMutableSet set];
        for (id track in json[@"tracks"]) {
            if (!ValidTrack(track) || [ids containsObject:track[@"id"]]) {
                Fail(error, @"В индексе медиатеки некорректная запись; файлы не изменены."); return nil;
            }
            [ids addObject:track[@"id"]];
            [_records addObject:[track copy]];
        }
    }
    return self;
}

- (NSArray<NSDictionary *> *)tracks {
    @synchronized (self) { return [self.records copy]; }
}

- (BOOL)save:(NSArray *)records error:(NSError **)error {
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"version":@1,@"tracks":records} options:0 error:error];
    return data && [data writeToURL:self.indexURL options:NSDataWritingAtomic error:error];
}

- (NSURL *)fileURLForTrack:(NSDictionary *)track {
    if (!ValidTrack(track)) return nil;
    @synchronized (self) {
        for (NSDictionary *record in self.records)
            if ([record[@"id"] isEqual:track[@"id"]] && [record[@"file"] isEqual:track[@"file"]]) {
                NSURL *url = [self.directory URLByAppendingPathComponent:record[@"file"]];
                NSNumber *regular = nil, *symlink = nil;
                if (![url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil] ||
                    ![url getResourceValue:&symlink forKey:NSURLIsSymbolicLinkKey error:nil] ||
                    !regular.boolValue || symlink.boolValue) return nil;
                return url;
            }
    }
    return nil;
}

- (NSURL *)artworkURLForTrack:(NSDictionary *)track {
    if (![self fileURLForTrack:track]) return nil;
    NSURL *url = [self.directory URLByAppendingPathComponent:[track[@"id"] stringByAppendingPathExtension:@"cover"]];
    NSNumber *regular = nil, *symlink = nil;
    if (![url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil] ||
        ![url getResourceValue:&symlink forKey:NSURLIsSymbolicLinkKey error:nil] ||
        !regular.boolValue || symlink.boolValue) return nil;
    return url;
}

- (NSDictionary *)importFile:(NSURL *)source error:(NSError **)error {
    if (!source.isFileURL || !AllowedExtension(source.pathExtension)) {
        Fail(error, @"Выбери обычный локальный MP3, FLAC, M4A, WAV, AAC или другой поддерживаемый аудиофайл."); return nil;
    }
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSString *filename = [identifier stringByAppendingPathExtension:source.pathExtension.lowercaseString];
    NSURL *target = [self.directory URLByAppendingPathComponent:filename];
    NSURL *cover = [self.directory URLByAppendingPathComponent:[identifier stringByAppendingPathExtension:@"cover"]];
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL accessed = [source startAccessingSecurityScopedResource];
    __block NSError *copyError = nil;
    __block BOOL copied = NO;
    @try {
        NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
        NSError *coordinationError = nil;
        [coordinator coordinateReadingItemAtURL:source options:0 error:&coordinationError byAccessor:^(NSURL *file) {
            NSNumber *regular = nil, *link = nil, *size = nil;
            NSError *readError = nil;
            if (![file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:&readError] ||
                ![file getResourceValue:&link forKey:NSURLIsSymbolicLinkKey error:&readError] ||
                ![file getResourceValue:&size forKey:NSURLFileSizeKey error:&readError]) { copyError = readError; return; }
            if (!regular.boolValue || link.boolValue || size.unsignedLongLongValue == 0 || size.unsignedLongLongValue > 1024ULL*1024*1024) {
                copyError = LocalError(@"Нужен обычный аудиофайл размером до 1 ГБ."); return;
            }
            copied = [fm copyItemAtURL:file toURL:target error:&readError]; copyError = readError;
        }];
        if (!copyError) copyError = coordinationError;
    } @finally {
        if (accessed) [source stopAccessingSecurityScopedResource];
    }
    if (!copied) { [fm removeItemAtURL:target error:nil]; if (error) *error = copyError ?: LocalError(@"Не удалось скопировать файл."); return nil; }

    NSError *audioError = nil;
    AVAudioPlayer *probe = [[AVAudioPlayer alloc] initWithContentsOfURL:target error:&audioError];
    double duration = probe.duration;
    if (!probe || !isfinite(duration) || duration <= 0) {
        [fm removeItemAtURL:target error:nil];
        if (error) *error = audioError ?: LocalError(@"Формат не воспроизводится системой.");
        return nil;
    }
    NSString *title = LimitedText(source.lastPathComponent.stringByDeletingPathExtension, @"Без названия");
    NSString *artist = @"";
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:target options:nil];
    if (asset.hasProtectedContent) {
        [fm removeItemAtURL:target error:nil];
        Fail(error, @"Защищённые аудиофайлы не поддерживаются."); return nil;
    }
    for (AVMetadataItem *item in asset.commonMetadata) {
        if ([item.commonKey isEqualToString:AVMetadataCommonKeyTitle]) title = LimitedText(item.stringValue, title);
        else if ([item.commonKey isEqualToString:AVMetadataCommonKeyArtist]) artist = LimitedText(item.stringValue, artist);
        else if ([item.commonKey isEqualToString:AVMetadataCommonKeyArtwork]) {
            NSData *artwork = item.dataValue;
            if (artwork.length && artwork.length <= 2 * 1024 * 1024)
                [artwork writeToURL:cover options:NSDataWritingAtomic error:nil];
        }
    }
    NSDictionary *record = @{@"id":identifier,@"file":filename,@"original":LimitedText(source.lastPathComponent, filename),
                             @"title":title,@"artist":artist,@"duration":@(duration),@"added":@([NSDate date].timeIntervalSince1970)};
    @synchronized (self) {
        NSMutableArray *next = [self.records mutableCopy]; [next addObject:record];
        if (![self save:next error:error]) {
            [fm removeItemAtURL:target error:nil]; [fm removeItemAtURL:cover error:nil]; return nil;
        }
        self.records = next;
    }
    return record;
}

- (BOOL)updateTrack:(NSDictionary *)track title:(NSString *)title artist:(NSString *)artist error:(NSError **)error {
    if (!ValidTrack(track)) return Fail(error, @"Трек не найден.");
    @synchronized (self) {
        NSUInteger index = [self.records indexOfObjectPassingTest:^BOOL(NSDictionary *item, __unused NSUInteger idx, __unused BOOL *stop) {
            return [item[@"id"] isEqual:track[@"id"]];
        }];
        if (index == NSNotFound) return Fail(error, @"Трек не найден.");
        NSMutableArray *next = [self.records mutableCopy];
        NSMutableDictionary *updated = [next[index] mutableCopy];
        updated[@"title"] = LimitedText(title, updated[@"title"]);
        updated[@"artist"] = LimitedText(artist, @"");
        next[index] = [updated copy];
        if (![self save:next error:error]) return NO;
        self.records = next;
    }
    return YES;
}

- (BOOL)removeTrack:(NSDictionary *)track error:(NSError **)error {
    if (!ValidTrack(track)) return Fail(error, @"Трек не найден.");
    @synchronized(self) {
        NSUInteger index = [self.records indexOfObjectPassingTest:^BOOL(NSDictionary *item, __unused NSUInteger idx, __unused BOOL *stop) {
            return [item[@"id"] isEqual:track[@"id"]];
        }];
        if (index == NSNotFound) return Fail(error, @"Трек не найден.");
        NSDictionary *record = self.records[index];
        NSMutableArray *next = [self.records mutableCopy]; [next removeObjectAtIndex:index];
        // Commit index first; an interrupted removal can leave an orphan, never a broken database.
        if (![self save:next error:error]) return NO;
        self.records = next;
        [[NSFileManager defaultManager] removeItemAtURL:[self.directory URLByAppendingPathComponent:record[@"file"]] error:nil];
        [[NSFileManager defaultManager] removeItemAtURL:[self.directory URLByAppendingPathComponent:[record[@"id"] stringByAppendingPathExtension:@"cover"]] error:nil];
    }
    return YES;
}
@end
