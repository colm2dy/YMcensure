#import "../YMCLocalMedia.h"
#import <Foundation/Foundation.h>
#import <assert.h>
#import <stdio.h>
#import <string.h>

// A short PCM silence fixture; not a song, and no external network or media.
static NSData *SilentWav(void) {
    unsigned char hdr[44] = {0};
    memcpy(hdr,"RIFF",4); memcpy(hdr+8,"WAVEfmt ",8); memcpy(hdr+36,"data",4);
    uint32_t dataLength = 16000, chunkSize = dataLength+36, fmtSize = 16, rate = 8000, byteRate = 16000;
    uint16_t pcm=1, channels=1, block=2, bits=16;
    memcpy(hdr+4,&chunkSize,4); memcpy(hdr+16,&fmtSize,4); memcpy(hdr+20,&pcm,2); memcpy(hdr+22,&channels,2);
    memcpy(hdr+24,&rate,4); memcpy(hdr+28,&byteRate,4); memcpy(hdr+32,&block,2); memcpy(hdr+34,&bits,2); memcpy(hdr+40,&dataLength,4);
    NSMutableData *data = [NSMutableData dataWithBytes:hdr length:sizeof(hdr)]; [data increaseLengthBy:dataLength]; return data;
}

int main(void) {
    @autoreleasepool {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSURL *temp = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        assert([fm createDirectoryAtURL:temp withIntermediateDirectories:YES attributes:nil error:nil]);
        NSURL *root = [temp URLByAppendingPathComponent:@"library" isDirectory:YES];
        NSURL *source = [temp URLByAppendingPathComponent:@"test-tone.wav"]; // silence
        assert([SilentWav() writeToURL:source atomically:YES]);
        NSError *error = nil;
        YMCLocalMediaStore *store = [[YMCLocalMediaStore alloc] initWithDirectory:root error:&error];
        assert(store && store.tracks.count == 0);
        NSDictionary *track = [store importFile:source error:&error];
        if (!track) NSLog(@"Import failure: %@", error);
        assert(track && store.tracks.count == 1);
        assert([track[@"title"] isEqual:@"test-tone"]);
        assert([track[@"duration"] doubleValue] > 0.9);
        NSURL *stored = [store fileURLForTrack:track];
        assert(stored.isFileURL && ![stored isEqual:source]);
        assert([[NSData dataWithContentsOfURL:stored] isEqual:SilentWav()]);
        assert(([store fileURLForTrack:@{@"id":@"../x",@"file":@"../secret.wav"}] == nil));
        assert([store importFile:[NSURL URLWithString:@"https://example.com/song.mp3"] error:nil] == nil);
        NSURL *unsupported = [temp URLByAppendingPathComponent:@"file.txt"];
        assert([@"not audio" writeToURL:unsupported atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        assert([store importFile:unsupported error:nil] == nil);
        NSURL *broken = [temp URLByAppendingPathComponent:@"broken.wav"];
        assert([@"not audio" writeToURL:broken atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        assert([store importFile:broken error:nil] == nil);
        assert(store.tracks.count == 1);
        assert([store updateTrack:track title:@"Renamed" artist:@"Test artist" error:nil]);
        YMCLocalMediaStore *reopened = [[YMCLocalMediaStore alloc] initWithDirectory:root error:&error];
        assert(reopened.tracks.count == 1);
        assert([reopened.tracks[0][@"title"] isEqual:@"Renamed"]);
        assert([reopened.tracks[0][@"artist"] isEqual:@"Test artist"]);
        assert([[NSData dataWithContentsOfURL:[reopened fileURLForTrack:reopened.tracks[0]]] isEqual:SilentWav()]);
        assert([reopened removeTrack:reopened.tracks.firstObject error:nil]);
        assert([fm fileExistsAtPath:source.path] && ![fm fileExistsAtPath:stored.path]);
        assert(reopened.tracks.count == 0);
        assert([fm removeItemAtURL:temp error:nil]);
        puts("Local media: import, byte-identical export, metadata, persistence, rejection and removal OK");
    }
}
