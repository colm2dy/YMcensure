#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// A private local library. Only user-selected file URLs can be imported;
// no streaming-service URLs, download requests or DRM interception.
@interface YMCLocalMediaStore : NSObject
@property(nonatomic, readonly) NSArray<NSDictionary *> *tracks;
- (nullable instancetype)initWithDirectory:(NSURL *)directory error:(NSError **)error;
+ (nullable instancetype)defaultStore:(NSError **)error;
- (nullable NSDictionary *)importFile:(NSURL *)source error:(NSError **)error;
- (nullable NSURL *)fileURLForTrack:(NSDictionary *)track;
- (nullable NSURL *)artworkURLForTrack:(NSDictionary *)track;
- (BOOL)updateTrack:(NSDictionary *)track title:(NSString *)title artist:(NSString *)artist error:(NSError **)error;
- (BOOL)removeTrack:(NSDictionary *)track error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
