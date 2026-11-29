#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import "YMCUI.h"
#import "YMCHistory.h"
#import "YMCRevive.h"
#import "YMCTheme.h"

static NSString *const kEnabledKey = @"ymc_enabled";
static NSString *const kReviveKey = @"ymc_revive";
static NSString *const kMarksKey = @"ymc_marks";
static NSString *const kPosKey = @"ymc_pill_pos";

#pragma mark - состояние

static BOOL gSafeMode;
static NSInteger gListCount;          // 0 — ещё нет
static NSString *gListError;
static NSDate *gListDate;
static NSInteger gSubstituted;
static NSString *gLastTid;
static NSDate *gLastSubDate;
static NSString *gCurrentTid;         // трек, который сейчас играет из подмены (по плееру)
static void (^gRefresh)(void);

BOOL YMCEnabled(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:kEnabledKey];
    return v ? [v boolValue] : YES;
}

BOOL YMCReviveEnabled(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:kReviveKey];
    return v ? [v boolValue] : YES;
}

BOOL YMCMarksEnabled(void) {
    id v = [[NSUserDefaults standardUserDefaults] objectForKey:kMarksKey];
    return v ? [v boolValue] : YES;
}

static void Redraw(void);

void YMCNoteList(NSInteger count, NSString *error) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (count >= 0) { gListCount = count; gListError = nil; gListDate = [NSDate date]; }
        else gListError = error ?: @"ошибка";
        Redraw();
    });
}

void YMCNoteSubstitution(NSString *tid) {
    dispatch_async(dispatch_get_main_queue(), ^{
        gSubstituted++;
        gLastTid = tid;
        gLastSubDate = [NSDate date];
        Redraw();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 13 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Redraw(); });
    });
}

void YMCSetRefreshHandler(void (^handler)(void)) { gRefresh = [handler copy]; }

static BOOL RecentSubstitution(void) { return gLastSubDate && -[gLastSubDate timeIntervalSinceNow] < 12; }

#pragma mark - окно и вью (Material 3)

@interface YMCWindow : UIWindow
@end
@implementation YMCWindow
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *v = [super hitTest:p withEvent:e];
    if (v == self || v == self.rootViewController.view) return nil; // пустое место — пропускаем к приложению
    return v;
}
@end

@interface YMCRoot : UIViewController
@property (nonatomic, copy) void (^onLayout)(void);
@end
@implementation YMCRoot
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; if (self.onLayout) self.onLayout(); }
@end

static YMCWindow *gWindow;
static YMCRoot *gRoot;
static UIView *gPill, *gDot;
static UILabel *gPillLabel;
static M3Chip *gBadge;
static UIView *gScrim, *gSheet, *gStatusCard;
static UIScrollView *gScroll;
static UIStackView *gStack;
static UILabel *gStatusTitle, *gStatusSub;
static M3Switch *gSwMain, *gSwRevive, *gSwMarks;
static BOOL gSheetOpen;

@interface YMCActions : NSObject
+ (instancetype)shared;
@end

// 0 — работает, 1 — ждём список, 2 — безопасный режим, 3 — выключен
static int StatusKind(NSString **word) {
    if (gSafeMode) { *word = @"безопасный режим"; return 2; }
    if (!YMCEnabled()) { *word = @"выключен"; return 3; }
    if (gListCount <= 0) { *word = gListError ? @"нет списка" : @"загрузка…"; return 1; }
    *word = @"работает"; return 0;
}

static UIColor *KindDot(int k) {
    return k == 0 ? M3(@"good") : k == 1 ? M3(@"warn") : k == 2 ? M3(@"error") : M3(@"outline");
}

static void SetSheetOpen(BOOL open);

static void LayoutPill(void) {
    if (!gPill || !gRoot) return;
    NSString *word; int k = StatusKind(&word);
    gDot.backgroundColor = KindDot(k);
    gPillLabel.text = [NSString stringWithFormat:@"YMcensure · %@", word];
    BOOL badge = (gCurrentTid != nil) || (RecentSubstitution() && YMCEnabled() && !gSafeMode);
    gBadge.hidden = !badge;
    CGSize ls = [gPillLabel sizeThatFits:CGSizeMake(300, 24)];
    CGFloat x = 14;
    gDot.frame = CGRectMake(x, 15, 10, 10); x += 18;
    gPillLabel.frame = CGRectMake(x, 8, ceil(ls.width), 24); x += ceil(ls.width) + 10;
    if (badge) {
        CGSize bs = [gBadge sizeThatFits:CGSizeZero];
        gBadge.frame = CGRectMake(x, 8, bs.width, 24); x += bs.width + 8;
    } else x += 4;
    UIEdgeInsets si = gRoot.view.safeAreaInsets;
    CGRect b = gRoot.view.bounds;
    CGFloat w = x, h = 40;
    CGPoint pos;
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:kPosKey];
    if (saved.count == 2) pos = CGPointMake([saved[0] doubleValue] * b.size.width, [saved[1] doubleValue] * b.size.height);
    else pos = CGPointMake(12, si.top + 6);
    pos.x = MAX(4, MIN(pos.x, b.size.width - w - 4));
    pos.y = MAX(si.top, MIN(pos.y, b.size.height - h - si.bottom));
    gPill.frame = CGRectMake(pos.x, pos.y, w, h);
}

static void LayoutSheet(void) {
    if (!gSheet || !gRoot) return;
    NSString *word; int k = StatusKind(&word);
    UIColor *bg, *fg;
    NSString *title, *sub;
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"HH:mm:ss";
    if (k == 0) {
        bg = M3(@"goodContainer"); fg = M3(@"onGoodContainer");
        title = @"Всё работает";
        NSMutableString *s = [NSMutableString stringWithFormat:@"В базе %ld треков · обновлено %@\nПодмен за этот запуск: %ld", (long)gListCount, gListDate ? [f stringFromDate:gListDate] : @"—", (long)gSubstituted];
        if (gCurrentTid) [s appendFormat:@"\nСейчас играет оригинал: трек %@", gCurrentTid];
        else if (gLastTid) [s appendFormat:@"\nПоследняя подмена: трек %@", gLastTid];
        else [s appendString:@"\nВключите трек из списка, чтобы проверить подмену"];
        sub = s;
    } else if (k == 1) {
        bg = M3(@"warnContainer"); fg = M3(@"onWarnContainer");
        title = gListError ? @"Список замен не загружен" : @"Загружаю список замен…";
        sub = gListError ? [NSString stringWithFormat:@"Ошибка: %@. Проверьте сеть и нажмите «Обновить список».", gListError] : @"Это занимает несколько секунд.";
    } else if (k == 2) {
        bg = M3(@"errorContainer"); fg = M3(@"onErrorContainer");
        title = @"Безопасный режим";
        sub = @"Прошлый запуск закрылся с ошибкой, перехват отключён. Перезапустите приложение.";
    } else {
        bg = M3(@"surfaceContainerHighest"); fg = M3(@"onSurface");
        title = @"Мод выключен";
        sub = @"Подмена не работает, пока выключен переключатель «Подмена цензуры».";
    }
    gStatusCard.backgroundColor = bg;
    gStatusTitle.text = title; gStatusTitle.textColor = fg;
    gStatusSub.text = sub; gStatusSub.textColor = fg;
    if (gSwMain.on != YMCEnabled()) [gSwMain setOn:YMCEnabled() animated:YES];
    if (gSwRevive.on != YMCReviveEnabled()) [gSwRevive setOn:YMCReviveEnabled() animated:YES];
    if (gSwMarks.on != YMCMarksEnabled()) [gSwMarks setOn:YMCMarksEnabled() animated:YES];

    CGFloat w = gRoot.view.bounds.size.width, H = gRoot.view.bounds.size.height;
    gScrim.frame = gRoot.view.bounds;
    UIEdgeInsets si = gRoot.view.safeAreaInsets;
    CGSize fit = [gStack systemLayoutSizeFittingSize:CGSizeMake(w - 48, 0)
                       withHorizontalFittingPriority:UILayoutPriorityRequired
                             verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGFloat h = MIN(fit.height + 12 + 24 + si.bottom, H * 0.88);
    gSheet.bounds = CGRectMake(0, 0, w, h);
    gSheet.center = CGPointMake(w / 2, gSheetOpen ? H - h / 2 : H + h / 2);
    gScroll.frame = gSheet.bounds;
    gScroll.contentInset = UIEdgeInsetsMake(0, 0, si.bottom, 0);
}

static void Redraw(void) { LayoutPill(); LayoutSheet(); }

static void SetSheetOpen(BOOL open) {
    if (!gSheet || open == gSheetOpen) return;
    if (open) {
        gScrim.hidden = NO; gSheet.hidden = NO;
        gSheetOpen = NO; LayoutSheet();                      // за экраном
        gSheetOpen = YES;
        gScrim.alpha = 0;
        [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            gScrim.alpha = 1;
            LayoutSheet();
        } completion:nil];
    } else {
        gSheetOpen = NO;
        [UIView animateWithDuration:0.28 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
            gScrim.alpha = 0;
            LayoutSheet();
        } completion:^(BOOL done) {
            if (!gSheetOpen) { gScrim.hidden = YES; gSheet.hidden = YES; }
        }];
    }
}

@implementation YMCActions
+ (instancetype)shared { static YMCActions *a; static dispatch_once_t o; dispatch_once(&o, ^{ a = [YMCActions new]; }); return a; }
- (void)togglePanel { SetSheetOpen(!gSheetOpen); }
- (void)closePanel { SetSheetOpen(NO); }
- (void)mainChanged:(M3Switch *)s {
    [[NSUserDefaults standardUserDefaults] setBool:s.on forKey:kEnabledKey];
    YMCLogExt(s.on ? @"подмена включена пользователем" : @"подмена выключена пользователем");
    Redraw();
}
- (void)reviveChanged:(M3Switch *)s {
    [[NSUserDefaults standardUserDefaults] setBool:s.on forKey:kReviveKey];
    YMCLogExt(s.on ? @"возврат удалённых включён" : @"возврат удалённых выключен");
}
- (void)marksChanged:(M3Switch *)s {
    [[NSUserDefaults standardUserDefaults] setBool:s.on forKey:kMarksKey];
    YMCLogExt(s.on ? @"метки ✓ включены" : @"метки ✓ выключены");
}
- (void)openHistory { YMCShowHistory(gRoot); }
- (void)openChannel {
    [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://t.me/censuregram"] options:@{} completionHandler:nil];
}
- (void)refresh {
    if (gRefresh) gRefresh();
    YMCLogExt(@"ручное обновление списка");
    UIImpactFeedbackGenerator *g = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [g impactOccurred];
}
- (void)shareLog {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSURL *u = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"YMcensure.log"]];
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[u] applicationActivities:nil];
    vc.popoverPresentationController.sourceView = gSheet;
    [gRoot presentViewController:vc animated:YES completion:nil];
}
- (void)pan:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:gRoot.view];
    [g setTranslation:CGPointZero inView:gRoot.view];
    CGRect f = gPill.frame; f.origin.x += t.x; f.origin.y += t.y;
    gPill.frame = f;
    if (g.state == UIGestureRecognizerStateEnded) {
        CGRect b = gRoot.view.bounds;
        [[NSUserDefaults standardUserDefaults] setObject:@[@(f.origin.x / b.size.width), @(f.origin.y / b.size.height)] forKey:kPosKey];
    }
}
@end

static UILabel *Lbl(NSString *style, NSString *color, NSString *text) {
    UILabel *l = [UILabel new];
    l.font = M3Font(style); l.textColor = M3(color); l.text = text; l.numberOfLines = 0;
    return l;
}

// строка настройки: заголовок, пояснение и переключатель справа
static UIView *SwitchRow(NSString *headline, NSString *supporting, M3Switch *sw) {
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[Lbl(@"bodyLarge", @"onSurface", headline), Lbl(@"bodyMedium", @"onSurfaceVariant", supporting)]];
    text.axis = UILayoutConstraintAxisVertical; text.spacing = 2;
    [sw setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [sw setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[text, sw]];
    row.axis = UILayoutConstraintAxisHorizontal; row.alignment = UIStackViewAlignmentCenter; row.spacing = 16;
    row.layoutMargins = UIEdgeInsetsMake(10, 0, 10, 0); row.layoutMarginsRelativeArrangement = YES;
    [sw.widthAnchor constraintEqualToConstant:52].active = YES;
    [sw.heightAnchor constraintEqualToConstant:32].active = YES;
    return row;
}

static UIView *CardWith(UIView *content, UIEdgeInsets in, CGFloat radius) {
    UIView *card = [UIView new];
    card.layer.cornerRadius = radius;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:in.left],
        [content.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-in.right],
        [content.topAnchor constraintEqualToAnchor:card.topAnchor constant:in.top],
        [content.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-in.bottom],
    ]];
    return card;
}

static void BuildUI(UIWindowScene *scene) {
    gWindow = [[YMCWindow alloc] initWithWindowScene:scene];
    gWindow.windowLevel = UIWindowLevelAlert + 100;
    gWindow.backgroundColor = UIColor.clearColor;
    gRoot = [YMCRoot new];
    gRoot.view.backgroundColor = UIColor.clearColor;
    gRoot.onLayout = ^{ Redraw(); };
    gWindow.rootViewController = gRoot;
    gWindow.hidden = NO;
    YMCActions *act = [YMCActions shared];

    // плашка статуса (парящий элемент, уровень 3)
    gPill = [UIView new];
    gPill.backgroundColor = M3(@"surfaceContainerHigh");
    gPill.layer.cornerRadius = 20;
    M3Elevate(gPill, 3);
    gDot = [UIView new]; gDot.layer.cornerRadius = 5;
    gPillLabel = [UILabel new]; gPillLabel.font = M3Font(@"labelLarge"); gPillLabel.textColor = M3(@"onSurface");
    gBadge = [M3Chip chip:@"✓ оригинал" style:M3ChipBadge]; gBadge.hidden = YES;
    for (UIView *v in @[gDot, gPillLabel, gBadge]) [gPill addSubview:v];
    [gRoot.view addSubview:gPill];
    [gPill addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:act action:@selector(togglePanel)]];
    [gPill addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:act action:@selector(pan:)]];

    // затемнение и нижний лист
    gScrim = [UIView new]; gScrim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.42]; gScrim.hidden = YES;
    [gScrim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:act action:@selector(closePanel)]];
    [gRoot.view addSubview:gScrim];

    gSheet = [UIView new];
    gSheet.backgroundColor = M3(@"surfaceContainerLow");
    gSheet.layer.cornerRadius = 28;
    gSheet.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    gSheet.hidden = YES;
    gScroll = [UIScrollView new]; gScroll.showsVerticalScrollIndicator = NO;
    [gSheet addSubview:gScroll];
    [gRoot.view addSubview:gSheet];

    // ручка листа
    UIView *handle = [UIView new]; handle.backgroundColor = M3(@"outlineVariant"); handle.layer.cornerRadius = 2;
    UIView *handleBox = [UIView new]; handle.translatesAutoresizingMaskIntoConstraints = NO; [handleBox addSubview:handle];
    [NSLayoutConstraint activateConstraints:@[
        [handle.widthAnchor constraintEqualToConstant:32], [handle.heightAnchor constraintEqualToConstant:4],
        [handle.centerXAnchor constraintEqualToAnchor:handleBox.centerXAnchor], [handle.centerYAnchor constraintEqualToAnchor:handleBox.centerYAnchor],
        [handleBox.heightAnchor constraintEqualToConstant:20],
    ]];

    // шапка: название, автор, закрыть
    UIButton *author = [UIButton buttonWithType:UIButtonTypeCustom];
    [author setTitle:@"by t.me/censuregram" forState:UIControlStateNormal];
    [author setTitleColor:M3(@"primary") forState:UIControlStateNormal];
    author.titleLabel.font = M3Font(@"labelLarge");
    author.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [author addTarget:act action:@selector(openChannel) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *titles = [[UIStackView alloc] initWithArrangedSubviews:@[Lbl(@"headlineSmall", @"onSurface", @"YMcensure"), author]];
    titles.axis = UILayoutConstraintAxisVertical; titles.spacing = 0;
    UIButton *close = [UIButton buttonWithType:UIButtonTypeCustom];
    [close setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightMedium]] forState:UIControlStateNormal];
    close.tintColor = M3(@"onSurfaceVariant");
    close.backgroundColor = M3(@"surfaceContainerHighest"); close.layer.cornerRadius = 20;
    [close addTarget:act action:@selector(closePanel) forControlEvents:UIControlEventTouchUpInside];
    [close.widthAnchor constraintEqualToConstant:40].active = YES;
    [close.heightAnchor constraintEqualToConstant:40].active = YES;
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[titles, close]];
    header.axis = UILayoutConstraintAxisHorizontal; header.alignment = UIStackViewAlignmentCenter; header.spacing = 12;

    // карточка статуса
    gStatusTitle = Lbl(@"titleMedium", @"onSurface", @"");
    gStatusSub = Lbl(@"bodyMedium", @"onSurface", @"");
    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[gStatusTitle, gStatusSub]];
    st.axis = UILayoutConstraintAxisVertical; st.spacing = 6;
    gStatusCard = CardWith(st, UIEdgeInsetsMake(16, 20, 16, 20), 20);

    // настройки
    gSwMain = [M3Switch new]; [gSwMain addTarget:act action:@selector(mainChanged:) forControlEvents:UIControlEventValueChanged];
    gSwRevive = [M3Switch new]; [gSwRevive addTarget:act action:@selector(reviveChanged:) forControlEvents:UIControlEventValueChanged];
    gSwMarks = [M3Switch new]; [gSwMarks addTarget:act action:@selector(marksChanged:) forControlEvents:UIControlEventValueChanged];
    gSwMain.on = YMCEnabled(); gSwRevive.on = YMCReviveEnabled(); gSwMarks.on = YMCMarksEnabled();
    UILabel *section = Lbl(@"labelLarge", @"primary", @"Настройки");

    // действия
    M3Button *hist = [M3Button button:@"История и статистика" style:M3ButtonFilled symbol:@"clock.arrow.circlepath"];
    [hist addTarget:act action:@selector(openHistory) forControlEvents:UIControlEventTouchUpInside];
    M3Button *refresh = [M3Button button:@"Обновить" style:M3ButtonTonal symbol:@"arrow.clockwise"];
    [refresh addTarget:act action:@selector(refresh) forControlEvents:UIControlEventTouchUpInside];
    M3Button *logb = [M3Button button:@"Журнал" style:M3ButtonOutlined symbol:@"square.and.arrow.up"];
    [logb addTarget:act action:@selector(shareLog) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *two = [[UIStackView alloc] initWithArrangedSubviews:@[refresh, logb]];
    two.axis = UILayoutConstraintAxisHorizontal; two.distribution = UIStackViewDistributionFillEqually; two.spacing = 8;
    M3Button *chan = [M3Button button:@"Канал автора · t.me/censuregram" style:M3ButtonText symbol:@"paperplane"];
    [chan addTarget:act action:@selector(openChannel) forControlEvents:UIControlEventTouchUpInside];
    for (UIView *b in @[hist, refresh, logb, chan]) [b.heightAnchor constraintEqualToConstant:44].active = YES;

    gStack = [[UIStackView alloc] initWithArrangedSubviews:@[handleBox, header, gStatusCard, section,
        SwitchRow(@"Подмена цензуры", @"Заменяет запикнутые версии оригиналами", gSwMain),
        SwitchRow(@"Вернуть удалённые треки", @"Страницы артистов, альбомы и тексты песен из базы", gSwRevive),
        SwitchRow(@"Метка ✓ в названии", @"Отмечает подменённые треки в списках", gSwMarks),
        hist, two, chan]];
    gStack.axis = UILayoutConstraintAxisVertical; gStack.spacing = 4;
    [gStack setCustomSpacing:12 afterView:handleBox];
    [gStack setCustomSpacing:16 afterView:header];
    [gStack setCustomSpacing:20 afterView:gStatusCard];
    [gStack setCustomSpacing:12 afterView:gStack.arrangedSubviews[6]];
    [gStack setCustomSpacing:8 afterView:hist];
    gStack.translatesAutoresizingMaskIntoConstraints = NO;
    [gScroll addSubview:gStack];
    [NSLayoutConstraint activateConstraints:@[
        [gStack.leadingAnchor constraintEqualToAnchor:gScroll.contentLayoutGuide.leadingAnchor constant:24],
        [gStack.trailingAnchor constraintEqualToAnchor:gScroll.contentLayoutGuide.trailingAnchor constant:-24],
        [gStack.topAnchor constraintEqualToAnchor:gScroll.contentLayoutGuide.topAnchor constant:12],
        [gStack.bottomAnchor constraintEqualToAnchor:gScroll.contentLayoutGuide.bottomAnchor constant:-24],
        [gStack.widthAnchor constraintEqualToAnchor:gScroll.frameLayoutGuide.widthAnchor constant:-48],
    ]];
    Redraw();
    YMCLogExt(@"интерфейс: плашка показана");
}

static void EnsureWindow(void) {
    if (gWindow && gWindow.windowScene.activationState != UISceneActivationStateUnattached) return;
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]] && s.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)s; break; }
    }
    if (!scene) return;
    BuildUI(scene);
}

#pragma mark - какой трек играет (значок «оригинал»)

static void Inspect(AVPlayerItem *item) {
    NSURL *u = nil;
    AVAsset *a = item.asset;
    if ([a isKindOfClass:[AVURLAsset class]]) u = ((AVURLAsset *)a).URL;
    static int logged = 0;
    if (item && logged < 12) { logged++; YMCLogExt([NSString stringWithFormat:@"плеер: %@%@ (%@)", u.host, u.path, NSStringFromClass([a class])]); }
    NSString *s = u.absoluteString;
    NSString *tid = (s && [s containsString:@"FkCensorData"] && [u.path containsString:@"/tracks/"]) ? u.lastPathComponent : nil;
    dispatch_async(dispatch_get_main_queue(), ^{ gCurrentTid = tid; Redraw(); });
}

static IMP gOrigPlayerReplace, gOrigQueueReplace;
static void hookPlayer(id self, SEL _cmd, AVPlayerItem *item) {
    ((void (*)(id, SEL, id))gOrigPlayerReplace)(self, _cmd, item);
    Inspect(item);
}
static void hookQueue(id self, SEL _cmd, AVPlayerItem *item) {
    ((void (*)(id, SEL, id))gOrigQueueReplace)(self, _cmd, item);
    Inspect(item);
}

static void InstallPlayerHook(void) {
    SEL sel = @selector(replaceCurrentItemWithPlayerItem:);
    Method m = class_getInstanceMethod([AVPlayer class], sel);
    if (m) gOrigPlayerReplace = method_setImplementation(m, (IMP)hookPlayer);
    Method q = class_getInstanceMethod([AVQueuePlayer class], sel);
    if (q && q != m && method_getImplementation(q) != (IMP)hookPlayer) gOrigQueueReplace = method_setImplementation(q, (IMP)hookQueue);
    YMCLogExt([NSString stringWithFormat:@"перехват плеера: AVPlayer %@, AVQueuePlayer %@", gOrigPlayerReplace ? @"✓" : @"✗", gOrigQueueReplace ? @"✓" : @"(наследует)"]);
}

#pragma mark - запуск

void YMCUIStart(BOOL safeMode) {
    gSafeMode = safeMode;
    if (!safeMode) InstallPlayerHook();
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                       queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ EnsureWindow(); });
    }];
}
