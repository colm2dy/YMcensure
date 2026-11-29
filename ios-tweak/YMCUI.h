// Интерфейс мода поверх приложения: плашка статуса, значок «оригинал», панель настроек.
#import <Foundation/Foundation.h>

void YMCUIStart(BOOL safeMode);
BOOL YMCEnabled(void);
BOOL YMCMarksEnabled(void);   // метка ✓ в названиях подменяемых треков
void YMCNoteList(NSInteger count, NSString *error);   // count < 0 — ошибка загрузки
void YMCNoteSubstitution(NSString *tid);
void YMCSetRefreshHandler(void (^handler)(void));
void YMCLogExt(NSString *text);                        // реализовано в Tweak.m
