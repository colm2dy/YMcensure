#pragma once
#import <Foundation/Foundation.h>

// Только точные ID Яндекс Музыки; текст не привязывается к совпавшему имени другого трека.
static inline BOOL ValidLyricsID(NSString *tid) {
    return tid.length && tid.length <= 24 &&
        [tid rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location == NSNotFound;
}

static inline NSString *LyricsString(id value) {
    if (![value isKindOfClass:[NSString class]] || [value length] > 128 * 1024) return nil;
    NSString *clean = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return clean.length ? clean : nil;
}

static inline BOOL IsTimedLyrics(NSString *text) {
    return text.length && [text rangeOfString:@"(?m)^\\s*\\[\\d{1,3}:\\d{2}(?:[.:]\\d{1,3})?\\]" options:NSRegularExpressionSearch].location != NSNotFound;
}

static inline NSDictionary *LyricsEntry(id value) {
    if (![value isKindOfClass:[NSDictionary class]]) return nil;
    NSString *plain = LyricsString(value[@"plain"]), *synced = LyricsString(value[@"synced"]);
    if (synced && !IsTimedLyrics(synced)) synced = nil;
    return (plain || synced) ? @{@"plain": plain ?: @"", @"synced": synced ?: @""} : nil;
}

static inline NSURL *LyricsSourceURL(NSString *source, NSString *tid) {
    if (!ValidLyricsID(tid) || !source.length || source.length > 2048) return nil;
    if ([source componentsSeparatedByString:@"{id}"].count != 2) return nil;
    NSString *resolved = [source stringByReplacingOccurrencesOfString:@"{id}" withString:tid];
    NSURLComponents *c = [NSURLComponents componentsWithString:resolved];
    if (![c.scheme.lowercaseString isEqualToString:@"https"] || !c.host.length || c.user || c.password || c.fragment) return nil;
    return c.URL;
}
