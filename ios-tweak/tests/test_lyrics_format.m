#import "../YMCLyricsFormat.h"
#import <assert.h>
#import <stdio.h>

int main(void) {
    @autoreleasepool {
        assert(ValidLyricsID(@"123"));
        assert(!ValidLyricsID(@"12/3"));
        assert(!ValidLyricsID(@"abc"));
        assert(!ValidLyricsID(@""));
        assert(!ValidLyricsID(nil));
        assert(IsTimedLyrics(@"[00:02.30] Синтетическая строка"));
        assert(!IsTimedLyrics(@"[title:demo]\nСинтетическая строка"));
        assert(!IsTimedLyrics(@"Обычная строка"));
        assert(!IsTimedLyrics(nil));
        assert(LyricsEntry(@{@"plain": @"  Пример\n"}) != nil);
        assert([LyricsEntry(@{@"plain": @"  Пример\n"})[@"plain"] isEqual:@"Пример"]);
        assert(LyricsEntry(@{@"synced": @"[00:02.3] Пример"}) != nil);
        assert(LyricsEntry(@{@"synced": @"Не LRC"}) == nil);
        assert(LyricsEntry(@{@"plain": @123}) == nil);
        assert(LyricsEntry(@{@"plain": @" "}) == nil);
        assert(LyricsEntry(@[]) == nil);
        assert([LyricsSourceURL(@"https://example.com/lyrics/{id}.json", @"123").absoluteString
                   isEqual:@"https://example.com/lyrics/123.json"]);
        assert(LyricsSourceURL(@"https://example.com/{id}/{id}", @"123") == nil);
        assert(LyricsSourceURL(@"https://example.com/123", @"123") == nil);
        assert(LyricsSourceURL(@"http://example.com/{id}", @"123") == nil);
        assert(LyricsSourceURL(@"https://user:pass@example.com/{id}", @"123") == nil);
        assert(LyricsSourceURL(@"https://example.com/{id}#fragment", @"123") == nil);
        puts("Lyrics format: validation and source templates OK");
    }
}
