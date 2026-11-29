// История воспроизведения и статистика подмен (хранится на телефоне, в песочнице приложения).
#import <Foundation/Foundation.h>
@class UIViewController;

typedef NS_ENUM(NSInteger, YMCStatus) { YMCStatusNone = 0, YMCStatusReplaced = 1, YMCStatusError = 2 };

extern NSString *const YMCHistoryChanged;

void YMCHistoryNoteMeta(NSString *tid, NSString *title, NSString *artist, NSString *cover);
void YMCHistoryAdd(NSString *tid, NSInteger status);
NSArray<NSDictionary *> *YMCHistoryEntries(void);   // новые сверху; ключи: id, ts, s, t, a, c
void YMCHistoryClear(void);
void YMCShowHistory(UIViewController *presenter);
