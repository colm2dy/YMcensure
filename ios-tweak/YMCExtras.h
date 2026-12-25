// Дополнительные функции мода: срок подписи, блок аналитики,
// экспорт «Мне нравится», свои тексты, источник списка, отчёт о цензуре.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>

extern NSString *const YMCExtrasChanged;

// подпись и версия приложения
NSInteger YMCProvisionDaysLeft(void);          // NSIntegerMax — неизвестно
NSString *YMCAppVersion(void);
BOOL YMCAppVersionVerified(void);

// треки, которые приложение уже показывало (название, исполнитель, длительность)
void YMCSeenNote(NSString *tid, NSString *title, NSString *artist, NSInteger durationMs);
NSDictionary *YMCSeenInfo(NSString *tid);      // t, a, d
NSString *YMCSeenIdForNowPlaying(void);

// запросы приложения к API (нужны заголовки и номер пользователя для экспорта)
void YMCNoteApiRequest(NSURLRequest *req);

// «Мне нравится» в файл
void YMCExportLikes(BOOL json, UIViewController *presenter, void (^done)(NSString *message));

// блокировка аналитики
BOOL YMCBlockAnalytics(void);
void YMCSetBlockAnalytics(BOOL on);
BOOL YMCIsAnalyticsHost(NSString *host);
void YMCNoteBlocked(void);
NSInteger YMCBlockedCount(void);

// Тексты: локальная библиотека и выбранный пользователем HTTPS-источник.
NSString *YMCNowPlayingShareText(void);
NSString *YMCLyricsSource(void); // URL-шаблон с {id}; пусто — выключен
BOOL YMCSetLyricsSource(NSString *source);
NSDictionary *YMCUserLyrics(NSString *tid);
BOOL YMCSetUserLyrics(NSString *tid, NSString *text); // nil/пусто — удалить
NSDictionary *YMCSourceLyrics(NSString *tid); // {plain,synced} или nil

// источник списка замен
NSString *YMCDefaultListURL(void);
NSString *YMCListURL(void);
void YMCSetListURL(NSString *url);             // пусто — по умолчанию

// дополнительный список (добавляется к основному) и свои подмены
NSString *YMCExtraListURL(void);
void YMCSetExtraListURL(NSString *url);        // пусто — выключить
NSString *YMCUserSubURL(NSString *tid);
BOOL YMCUserSubSet(NSString *tid, NSString *url);   // NO — неверный id или адрес
void YMCUserSubsClear(void);
NSInteger YMCUserSubsCount(void);

// сообщение о цензуре и проверка адреса
NSString *YMCCensorReportText(void);           // nil — сейчас ничего не играет
NSInteger YMCHeadStatus(NSString *url);        // синхронно, 0 — нет ответа

// реализовано в Tweak.m
NSDictionary *YMCDiagnostics(void);        // apiSeen, fileInfoSeen, keychain, group, url
NSString *YMCAnyReplacementURL(void);
