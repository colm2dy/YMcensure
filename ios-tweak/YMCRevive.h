// Возврат удалённых треков и альбомов из базы + тексты песен.
#import <Foundation/Foundation.h>

// реализованы в Tweak.m (данные базы)
NSDictionary *YMCMeta(void);                 // { tracks, albums, artists, insertions, trackAlbums }
NSString *YMCReplacementURL(NSString *tid);

void YMCNoteTrackIdType(id idv);               // какой тип у id треков в настоящих ответах приложения
void YMCNoteRealTrackShape(NSString *shape);   // схема настоящего трека (для журнала)
NSString *YMCShapeString(id obj);              // схема объекта без значений (реализовано в Tweak.m)

BOOL YMCReviveEnabled(void);                 // реализовано в YMCUI.m

BOOL YMCFixTrack(NSMutableDictionary *dto, NSString *tid);   // YES, если что-то изменили
BOOL YMCFixAlbumStub(NSMutableDictionary *dto);
BOOL YMCHasTrackMeta(NSString *tid);

// nil — ответ не менять. status может стать 200, если ответ собран нами.
NSData *YMCReviveResponse(NSURL *url, NSInteger *status, NSData *data, NSURLRequest *req);

BOOL YMCIsLyricsURL(NSURL *url);
NSData *YMCLyricsResponse(NSURL *url);       // nil — у трека нет текста в базе

BOOL YMCLyricsUpstreamOK(NSInteger status, NSData *data);   // у Яндекса есть текст
NSData *YMCUserLyricsResponse(NSURL *url);                  // собственный текст пользователя
NSData *YMCSourceLyricsResponse(NSURL *url);                // подключенная база, если у Яндекса нет текста
