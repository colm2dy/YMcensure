#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import "YMCUI.h"
#import "YMCHistory.h"
#import "YMCRevive.h"
#import "YMCTheme.h"
#import "YMCLocalPlayerVC.h"
#import "YMCExtras.h"

static NSString *const kEnabledKey = @"ymc_enabled";
static NSString *const kReviveKey = @"ymc_revive";
static NSString *const kMarksKey = @"ymc_marks";
static NSString *const kPosKey = @"ymc_pill_pos";
static NSString *const kDockKey = @"ymc_pill_dock";   // 0 — свободно, -1 — у левого края, 1 — у правого
static const CGFloat kTabW = 44, kPeek = 26;          // ширина свёрнутой плашки и сколько её видно
static BOOL gPillExpanded;
static NSTimer *gCollapseTimer;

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
static BOOL gPlayerHooked;
static NSString *gInfoSig;
static UILabel *Lbl(NSString *style, NSString *color, NSString *text);
static void UpdateExtrasUI(void);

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
static UIView *gPillHost;  // отдельный слой тени; стекло внутри всегда обрезано
static UIVisualEffectView *gPill;
static UIView *gDot;
static UILabel *gPillLabel;
static M3Chip *gBadge;
static UIView *gScrim;
static UIVisualEffectView *gSheet, *gStatusCard;
static UIScrollView *gScroll;
static UIStackView *gStack;
static UILabel *gStatusTitle, *gStatusSub;
static M3Switch *gSwMain, *gSwRevive, *gSwMarks, *gSwBlock;
static UIStackView *gInfoRow;
static BOOL gSheetOpen;

@interface YMCActions : NSObject
+ (instancetype)shared;
- (void)dialogButton:(UIButton *)b;
- (void)pillTap;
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

static void SetPillFrame(CGRect frame) {
    gPillHost.frame = frame;
    gPill.frame = gPillHost.bounds;
    CGFloat radius = MIN(frame.size.width, frame.size.height) / 2;
    gPillHost.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:gPillHost.bounds cornerRadius:radius].CGPath;
}

static void LayoutPill(void) {
    if (!gPill || !gRoot) return;
    NSString *word; int k = StatusKind(&word);
    gDot.backgroundColor = KindDot(k);
    if (k == 0 && ![gDot.layer animationForKey:@"pulse"]) {
        CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        pulse.fromValue = @1; pulse.toValue = @1.55;
        pulse.duration = 1.1; pulse.autoreverses = YES; pulse.repeatCount = HUGE_VALF;
        pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [gDot.layer addAnimation:pulse forKey:@"pulse"];
    } else if (k != 0) [gDot.layer removeAnimationForKey:@"pulse"];
    gPillLabel.text = [NSString stringWithFormat:@"YMcensure · %@", word];
    BOOL badge = (gCurrentTid != nil) || (RecentSubstitution() && YMCEnabled() && !gSafeMode);
    gBadge.hidden = !badge;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSInteger dock = [ud integerForKey:kDockKey];
    BOOL collapsed = dock != 0 && !gPillExpanded;
    CGRect b = gRoot.view.bounds;
    CGSize ls = [gPillLabel sizeThatFits:CGSizeMake(300, 24)];
    CGSize bs = badge ? [gBadge sizeThatFits:CGSizeZero] : CGSizeZero;
    // Keep the entire pill inside the screen at portrait/narrow widths.
    CGFloat reserved = badge ? 18 + 18 + 10 + bs.width + 14 : 18 + 18 + 10 + 18;
    CGFloat labelWidth = MIN(ceil(ls.width), MAX(0, b.size.width - 16 - reserved));
    CGFloat x = 18;
    gDot.frame = CGRectMake(x, 15, 10, 10); x += 18;
    gPillLabel.frame = CGRectMake(x, 8, labelWidth, 24); x += labelWidth + 10;
    if (badge) {
        gBadge.frame = CGRectMake(x, 8, bs.width, 24); x += bs.width + 14;
    } else x += 18;
    UIEdgeInsets si = gRoot.view.safeAreaInsets;
    CGFloat w = x, h = 40;
    CGPoint pos;
    NSArray *saved = [ud arrayForKey:kPosKey];
    if (saved.count == 2) pos = CGPointMake([saved[0] doubleValue] * b.size.width, [saved[1] doubleValue] * b.size.height);
    else pos = CGPointMake(12, si.top + 6);
    if (collapsed) {
        // у края торчит только язычок с индикатором состояния
        w = kTabW;
        gDot.frame = CGRectMake(dock > 0 ? 8 : kTabW - 18, 15, 10, 10);
        pos.x = dock > 0 ? b.size.width - kPeek : -(kTabW - kPeek);
    } else if (dock != 0) {
        pos.x = dock > 0 ? b.size.width - w - 8 : 8;
    } else {
        pos.x = MAX(4, MIN(pos.x, b.size.width - w - 4));
    }
    pos.y = MAX(si.top, MIN(pos.y, b.size.height - h - si.bottom));
    gPillLabel.alpha = collapsed ? 0 : 1;
    gBadge.alpha = collapsed ? 0 : 1;
    SetPillFrame(CGRectMake(pos.x, pos.y, w, h));
}

static void SetPillExpanded(BOOL e);
static void SchedulePillCollapse(void) {
    [gCollapseTimer invalidate];
    gCollapseTimer = [NSTimer scheduledTimerWithTimeInterval:4 repeats:NO block:^(NSTimer *t) {
        if (gSheetOpen) { SchedulePillCollapse(); return; }   // пока открыта панель, не прячем
        if ([[NSUserDefaults standardUserDefaults] integerForKey:kDockKey] != 0 && gPillExpanded) SetPillExpanded(NO);
    }];
}

static void SetPillExpanded(BOOL e) {
    gPillExpanded = e;
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState animations:^{ LayoutPill(); } completion:nil];
    if (e) SchedulePillCollapse();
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
    M3GlassTint(gStatusCard, bg, 0.55);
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

static void Redraw(void) { UpdateExtrasUI(); LayoutPill(); LayoutSheet(); }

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


#pragma mark - диалог Material 3

static UIView *gDlg;
static UITextField *gDlgField;
static void (^gDlgHandler)(NSInteger);
static UIWindow *gPrevKey;

static UITextField *FindField(UIView *v) {
    if ([v isKindOfClass:[UITextField class]]) return (UITextField *)v;
    for (UIView *s in v.subviews) { UITextField *f = FindField(s); if (f) return f; }
    return nil;
}

static void DismissDialog(void) {
    UIView *d = gDlg; gDlg = nil;
    if (gPrevKey) { [gPrevKey makeKeyWindow]; gPrevKey = nil; }
    if (!d) return;
    [UIView animateWithDuration:0.2 animations:^{ d.alpha = 0; } completion:^(BOOL f) { [d removeFromSuperview]; }];
}

static void ShowDialog(NSString *title, NSString *body, UIView *accessory, NSArray<NSString *> *buttons, void (^handler)(NSInteger)) {
    if (!gRoot) return;
    DismissDialog();
    gDlgHandler = [handler copy];
    gDlgField = accessory ? FindField(accessory) : nil;

    UIView *scrim = [[UIView alloc] initWithFrame:gRoot.view.bounds];
    scrim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    scrim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
    UIView *card = [UIView new];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = M3(@"surfaceContainerHigh");
    card.layer.cornerRadius = 28;
    M3Elevate(card, 3);

    NSMutableArray *items = [NSMutableArray arrayWithObject:Lbl(@"headlineSmall", @"onSurface", title)];
    if (body.length) [items addObject:Lbl(@"bodyMedium", @"onSurfaceVariant", body)];
    if (accessory) [items addObject:accessory];
    UIStackView *btns = [UIStackView new];
    btns.axis = UILayoutConstraintAxisHorizontal; btns.spacing = 4; btns.alignment = UIStackViewAlignmentCenter;
    UIView *spacer = [UIView new];
    [spacer setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [btns addArrangedSubview:spacer];
    for (NSUInteger i = 0; i < buttons.count; i++) {
        M3Button *b = [M3Button button:buttons[i] style:M3ButtonText symbol:nil];
        b.tag = (NSInteger)i;
        [b addTarget:[YMCActions shared] action:@selector(dialogButton:) forControlEvents:UIControlEventTouchUpInside];
        [b.heightAnchor constraintEqualToConstant:40].active = YES;
        [btns addArrangedSubview:b];
    }
    [items addObject:btns];
    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:items];
    st.axis = UILayoutConstraintAxisVertical; st.spacing = 14;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:st];
    [scrim addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [st.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:24],
        [st.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-24],
        [st.topAnchor constraintEqualToAnchor:card.topAnchor constant:24],
        [st.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
        [card.centerXAnchor constraintEqualToAnchor:scrim.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:scrim.centerYAnchor constant:-60],
        [card.widthAnchor constraintEqualToConstant:MIN(gRoot.view.bounds.size.width - 48, 400)],
    ]];
    [gRoot.view addSubview:scrim];
    gDlg = scrim;
    scrim.alpha = 0;
    card.transform = CGAffineTransformMakeScale(0.92, 0.92);
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0 options:0 animations:^{
        scrim.alpha = 1; card.transform = CGAffineTransformIdentity;
    } completion:nil];
    if (gDlgField) {
        for (UIWindow *w in UIApplication.sharedApplication.windows) if (w.isKeyWindow && w != gWindow) { gPrevKey = w; break; }
        [gWindow makeKeyWindow];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [gDlgField becomeFirstResponder]; });
    }
}

static void Haptic(void) {
    UIImpactFeedbackGenerator *g = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [g impactOccurred];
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
- (void)openLocalPlayer { YMCShowLocalPlayer(gRoot); }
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
- (void)dialogButton:(UIButton *)b {
    void (^h)(NSInteger) = gDlgHandler; gDlgHandler = nil;
    UITextField *keep = gDlgField;
    DismissDialog();
    if (h) h(b.tag);
    if (gDlgField == keep) gDlgField = nil;
}
- (void)blockChanged:(M3Switch *)s { YMCSetBlockAnalytics(s.on); Redraw(); }
- (void)copyTrack {
    NSString *text = YMCNowPlayingShareText();
    if (!text.length) {
        ShowDialog(@"Нет трека", @"Включите песню, чтобы скопировать название и ссылку.", nil, @[@"OK"], nil);
        return;
    }
    UIPasteboard.generalPasteboard.string = text;
    Haptic();
    ShowDialog(@"Трек скопирован", text, nil, @[@"OK"], nil);
}
- (void)selfTest {
    Haptic();
    NSInteger lc = gListCount, subs = gSubstituted; NSString *lerr = gListError; BOOL ph = gPlayerHooked;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDictionary *dg = YMCDiagnostics();
        NSMutableArray *L = [NSMutableArray array];
        [L addObject:lc > 0 ? [NSString stringWithFormat:@"✓ Список замен: %ld треков", (long)lc]
                            : [NSString stringWithFormat:@"✗ Список замен не загружен%@", lerr ? [@" (" stringByAppendingFormat:@"%@)", lerr] : @""]];
        NSString *sample = YMCAnyReplacementURL();
        if (sample) {
            NSInteger st = YMCHeadStatus(sample);
            [L addObject:(st >= 200 && st < 400) ? @"✓ Источник оригиналов отвечает"
                                                 : [NSString stringWithFormat:@"✗ Источник оригиналов не отвечает (код %ld)", (long)st]];
        }
        NSInteger api = [dg[@"apiSeen"] integerValue], fi = [dg[@"fileInfoSeen"] integerValue];
        [L addObject:api > 0 ? [NSString stringWithFormat:@"✓ Запросы к API идут через мод: %ld", (long)api]
                             : @"! Пока не было запросов к API. Откройте любую страницу в приложении"];
        if (subs > 0) [L addObject:[NSString stringWithFormat:@"✓ Подмена звука сработала %ld раз за запуск", (long)subs]];
        else if (fi > 0) [L addObject:[NSString stringWithFormat:@"! Запросов звука: %ld, подмен пока нет. Включите трек из списка", (long)fi]];
        else [L addObject:@"! Запросов звука ещё не было. Включите любой трек"];
        [L addObject:ph ? @"✓ Перехват плеера включён" : @"✗ Перехват плеера не включился"];
        [L addObject:[dg[@"keychain"] boolValue] ? @"✓ Вход в аккаунт: связка ключей исправлена" : @"✗ Исправление связки ключей не включилось"];
        [L addObject:([dg[@"group"] boolValue] && [dg[@"url"] boolValue]) ? @"✓ Защита от вылета включена" : @"✗ Защита от вылета не включилась"];
        NSInteger days = YMCProvisionDaysLeft();
        if (days != NSIntegerMax) [L addObject:days >= 0 ? [NSString stringWithFormat:@"%@ Подпись приложения: осталось %ld дн.", days <= 2 ? @"!" : @"✓", (long)days]
                                                      : @"✗ Подпись приложения истекла, переподпишите его"];
        [L addObject:YMCAppVersionVerified() ? [NSString stringWithFormat:@"✓ Версия приложения %@ проверена", YMCAppVersion()]
                                             : [NSString stringWithFormat:@"! Версия приложения %@ не проверена, что-то может не работать", YMCAppVersion()]];
        BOOL ok = ![[L componentsJoinedByString:@"\n"] containsString:@"✗"];
        dispatch_async(dispatch_get_main_queue(), ^{
            UINotificationFeedbackGenerator *ng = [UINotificationFeedbackGenerator new];
            [ng prepare]; [ng notificationOccurred:ok ? UINotificationFeedbackTypeSuccess : UINotificationFeedbackTypeWarning];
            ShowDialog(@"Проверка работы", [L componentsJoinedByString:@"\n"], nil, @[@"Журнал", @"Закрыть"], ^(NSInteger i) {
                if (i == 0) [[YMCActions shared] shareLog];
            });
        });
    });
}
- (void)exportLikes {
    ShowDialog(@"«Мне нравится» в файл", @"Мод соберёт ваши лайки с названиями и ссылками на треки. Выберите формат файла.", nil, @[@"CSV", @"JSON", @"Отмена"], ^(NSInteger i) {
        if (i > 1) return;
        YMCExportLikes(i == 1, gRoot, ^(NSString *msg) {
            if (msg) ShowDialog(@"Экспорт не получился", msg, nil, @[@"OK"], nil);
        });
    });
}
- (void)reportCensor {
    NSString *text = YMCCensorReportText();
    if (!text) {
        ShowDialog(@"Сообщить о цензуре", @"Сначала включите трек, о котором хотите сообщить: название берётся из плеера.", nil, @[@"OK"], nil);
        return;
    }
    NSString *tid = YMCSeenIdForNowPlaying();
    if (tid && YMCReplacementURL(tid)) {
        ShowDialog(@"Трек уже в базе", @"Для этого трека оригинал есть в базе, сообщать не нужно. Если слышите запикивание, проверьте, что подмена включена.", nil, @[@"OK"], nil);
        return;
    }
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[text] applicationActivities:nil];
    vc.popoverPresentationController.sourceView = gRoot.view;
    vc.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(gRoot.view.bounds), CGRectGetMidY(gRoot.view.bounds), 1, 1);
    [gRoot presentViewController:vc animated:YES completion:nil];
}
static UITextField *Field(NSString *text, NSString *placeholder, UIKeyboardType kb) {
    UITextField *tf = [UITextField new];
    tf.text = text;
    tf.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder attributes:@{NSForegroundColorAttributeName: M3(@"onSurfaceVariant")}];
    tf.font = M3Font(@"bodyMedium"); tf.textColor = M3(@"onSurface");
    tf.backgroundColor = M3(@"surfaceContainerHighest");
    tf.layer.cornerRadius = 12;
    tf.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14, 10)]; tf.leftViewMode = UITextFieldViewModeAlways;
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone; tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.keyboardType = kb; tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    [tf.heightAnchor constraintEqualToConstant:48].active = YES;
    return tf;
}

static UIStackView *FieldStack(NSArray<UIView *> *fields) {
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:fields];
    s.axis = UILayoutConstraintAxisVertical; s.spacing = 10;
    return s;
}

- (void)lyricsSource {
    UITextField *source = Field(YMCLyricsSource(), @"https://.../{id}.json", UIKeyboardTypeURL);
    ShowDialog(@"Источник текстов", @"Подключите свою базу с обычными текстами или LRC. В адресе {id} заменяется на ID трека. Передаётся только ID, без данных аккаунта. Пустое поле отключает внешний источник.", source, @[@"Отмена", @"Сохранить"], ^(NSInteger i) {
        if (i != 1) return;
        if (!YMCSetLyricsSource(source.text)) {
            ShowDialog(@"Неверный адрес", @"Нужен HTTPS-адрес с одним {id}, например https://example.com/lyrics/{id}.json.", nil, @[@"OK"], nil);
            return;
        }
        ShowDialog(@"Сохранено", YMCLyricsSource().length ? @"Новая база используется, если у Яндекса и в локальной базе текста нет." : @"Внешний источник выключен.", nil, @[@"OK"], nil);
    });
}

- (void)closeLyricsPreview { [gRoot dismissViewControllerAnimated:YES completion:nil]; }

- (void)showLyricsEntry:(NSDictionary *)entry track:(NSString *)track {
    NSString *body = [entry[@"plain"] length] ? entry[@"plain"] : entry[@"synced"];
    UIViewController *vc = [UIViewController new];
    vc.title = @"Текст трека";
    vc.view.backgroundColor = M3(@"surface");
    UITextView *view = [UITextView new];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    view.editable = NO; view.selectable = YES;
    view.font = M3Font(@"bodyLarge"); view.textColor = M3(@"onSurface");
    view.backgroundColor = UIColor.clearColor;
    view.text = body;
    view.textContainerInset = UIEdgeInsetsMake(16, 16, 16, 16);
    [vc.view addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:vc.view.safeAreaLayoutGuide.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:vc.view.safeAreaLayoutGuide.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:vc.view.safeAreaLayoutGuide.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:vc.view.safeAreaLayoutGuide.bottomAnchor]
    ]];
    vc.navigationItem.prompt = [NSString stringWithFormat:@"ID %@", track];
    vc.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeLyricsPreview)];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    [gRoot presentViewController:nav animated:YES completion:nil];
}

- (void)findLyrics {
    UITextField *identifier = Field(YMCSeenIdForNowPlaying() ?: gCurrentTid, @"ID трека из ссылки", UIKeyboardTypeNumberPad);
    ShowDialog(@"Найти текст", @"Проверяет локальный текст и подключённую базу; работает даже если штатная кнопка текста у трека скрыта.", identifier, @[@"Отмена", @"Найти"], ^(NSInteger i) {
        if (i != 1) return;
        NSString *track = [identifier.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSDictionary *entry = YMCUserLyrics(track) ?: YMCSourceLyrics(track);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (entry) [self showLyricsEntry:entry track:track];
                else ShowDialog(@"Текст не найден", YMCLyricsSource().length ? @"Проверьте ID и доступность подключённой базы." : @"Подключите базу в разделе «Источник текстов» или добавьте свой текст.", nil, @[@"OK"], nil);
            });
        });
    });
}

- (void)ownLyrics {
    NSString *tid = YMCSeenIdForNowPlaying();
    if (!tid.length) tid = gCurrentTid;
    UITextField *identifier = Field(tid, @"ID трека из ссылки", UIKeyboardTypeNumberPad);
    ShowDialog(@"Свои тексты", @"Вставьте из буфера обмена обычный текст или LRC для точного ID. Сохранение заменяет только ваш локальный текст этого трека.", identifier, @[@"Отмена", @"Удалить", @"Вставить"], ^(NSInteger i) {
        if (i == 0) return;
        NSString *track = [identifier.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (i == 1) {
            ShowDialog(@"Удалить свой текст?", @"Другие тексты и основная база не изменятся.", nil, @[@"Отмена", @"Удалить"], ^(NSInteger j) {
                if (j != 1) return;
                BOOL ok = YMCSetUserLyrics(track, nil);
                ShowDialog(ok ? @"Удалено" : @"Не получилось", ok ? @"Свой текст этого трека убран." : @"Проверьте ID и свободное место.", nil, @[@"OK"], nil);
            });
            return;
        }
        if (i != 2) return;
        NSString *text = UIPasteboard.generalPasteboard.string;
        if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
            ShowDialog(@"Буфер пуст", @"Скопируйте текст или LRC и повторите.", nil, @[@"OK"], nil);
            return;
        }
        BOOL ok = YMCSetUserLyrics(track, text);
        ShowDialog(ok ? @"Текст сохранён" : @"Не удалось сохранить", ok ? @"Откройте текст трека заново. Если клиент запомнил старый ответ, переключите трек." : @"Проверьте ID трека, свободное место и размер текста (до 128 тысяч символов).", nil, @[@"OK"], nil);
    });
}

- (void)listSource {
    UITextField *main = Field(YMCListURL(), @"Основной список (https)", UIKeyboardTypeURL);
    UITextField *extra = Field(YMCExtraListURL(), @"Дополнительный список (необязательно)", UIKeyboardTypeURL);
    ShowDialog(@"Источники списка", @"Основной заменяет стандартный. Дополнительный добавляется к нему: удобно для своей базы замен в таком же формате.", FieldStack(@[main, extra]), @[@"Отмена", @"Сбросить", @"Сохранить"], ^(NSInteger i) {
        if (i == 1) { YMCSetListURL(nil); YMCSetExtraListURL(nil); if (gRefresh) gRefresh(); return; }
        if (i != 2) return;
        NSString *m = [main.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *e = [extra.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ((m.length && ![m hasPrefix:@"https://"]) || (e.length && ![e hasPrefix:@"https://"])) {
            ShowDialog(@"Неверный адрес", @"Адреса должны начинаться с https://", nil, @[@"OK"], nil);
            return;
        }
        YMCSetListURL(m); YMCSetExtraListURL(e);
        if (gRefresh) gRefresh();
    });
}
- (void)userSubs {
    NSString *tid = YMCSeenIdForNowPlaying();
    UITextField *idf = Field(tid ?: @"", @"ID трека (число из ссылки на трек)", UIKeyboardTypeNumberPad);
    UITextField *urlf = Field(@"", @"Ссылка на оригинал: https://…/файл.mp3", UIKeyboardTypeURL);
    NSString *body = [NSString stringWithFormat:@"Своих подмен: %ld. Для играющего трека ID подставлен сам. Нужна прямая https-ссылка на файл с оригиналом (mp3, m4a или flac).%@",
                      (long)YMCUserSubsCount(), tid ? @"" : @" Включите трек, чтобы ID подставился."];
    ShowDialog(@"Свои подмены", body, FieldStack(@[idf, urlf]), @[@"Закрыть", @"Очистить", @"Добавить"], ^(NSInteger i) {
        if (i == 1) {
            ShowDialog(@"Очистить свои подмены?", @"Все добавленные вручную подмены будут удалены. Основной список не изменится.", nil, @[@"Отмена", @"Очистить"], ^(NSInteger j) {
                if (j == 1) { YMCUserSubsClear(); Redraw(); }
            });
            return;
        }
        if (i != 2) return;
        if (YMCUserSubSet(idf.text, urlf.text)) {
            Redraw();
            ShowDialog(@"Добавлено", @"Подмена сохранена. Если трек уже играл, приложение могло запомнить старую ссылку: перезапустите приложение и включите трек заново.", nil, @[@"OK"], nil);
        } else {
            ShowDialog(@"Не получилось", @"Проверьте: ID должен быть числом, а ссылка начинаться с https://", nil, @[@"OK"], nil);
        }
    });
}
- (void)pillTap {
    // спрятанную у края плашку первое нажатие выдвигает, второе открывает панель
    if ([[NSUserDefaults standardUserDefaults] integerForKey:kDockKey] != 0 && !gPillExpanded) {
        Haptic();
        SetPillExpanded(YES);
        return;
    }
    SetSheetOpen(!gSheetOpen);
}
- (void)pan:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:gRoot.view];
    [g setTranslation:CGPointZero inView:gRoot.view];
    CGRect f = gPillHost.frame; f.origin.x += t.x; f.origin.y += t.y;
    SetPillFrame(f);
    if (g.state == UIGestureRecognizerStateBegan) [gCollapseTimer invalidate];
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        CGRect b = gRoot.view.bounds;
        CGFloat cx = CGRectGetMidX(f);
        // утащили к краю — прячем за край, остаётся язычок; отпустили на экране — плашка остаётся на месте
        NSInteger dock = cx < 56 ? -1 : (cx > b.size.width - 56 ? 1 : 0);
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        [ud setInteger:dock forKey:kDockKey];
        [ud setObject:@[@(f.origin.x / b.size.width), @(f.origin.y / b.size.height)] forKey:kPosKey];
        gPillExpanded = NO;
        [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0 options:0 animations:^{ LayoutPill(); } completion:nil];
        if (dock != 0) Haptic();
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


static UIView *HairlineDivider(void) {
    UIView *d = [UIView new];
    d.backgroundColor = M3(@"outlineVariant");
    [d.heightAnchor constraintEqualToConstant:1].active = YES;
    return d;
}

// Группа строк в одной стеклянной карточке — секция современных настроек, а не ряд виджетов на голом фоне.
static UIView *GlassGroup(NSArray<UIView *> *rows) {
    UIStackView *inner = [[UIStackView alloc] initWithArrangedSubviews:rows];
    inner.axis = UILayoutConstraintAxisVertical; inner.spacing = 10;
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    UIVisualEffectView *card = M3GlassPanel(22);
    [card.contentView addSubview:inner];
    UIEdgeInsets in = UIEdgeInsetsMake(14, 18, 14, 18);
    [NSLayoutConstraint activateConstraints:@[
        [inner.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:in.left],
        [inner.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-in.right],
        [inner.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:in.top],
        [inner.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-in.bottom],
    ]];
    return card;
}

static UIStackView *Pair(UIView *a, UIView *b) {
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:@[a, b]];
    s.axis = UILayoutConstraintAxisHorizontal; s.distribution = UIStackViewDistributionFillEqually; s.spacing = 8;
    return s;
}

static UIStackView *ChipRow(NSArray<NSString *> *titles, NSArray<NSNumber *> *tags, SEL action, NSMutableArray<M3Chip *> *out) {
    UIStackView *row = [UIStackView new];
    row.axis = UILayoutConstraintAxisHorizontal; row.distribution = UIStackViewDistributionFillEqually; row.spacing = 6;
    for (NSUInteger i = 0; i < titles.count; i++) {
        M3Chip *c = [M3Chip chip:titles[i] style:M3ChipFilter];
        c.noCheck = YES;
        c.tag = tags[i].integerValue;
        c.userInteractionEnabled = YES;
        [c addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:[YMCActions shared] action:action]];
        [c.heightAnchor constraintEqualToConstant:36].active = YES;
        [row addArrangedSubview:c];
        [out addObject:c];
    }
    return row;
}

static void UpdateExtrasUI(void) {
    if (!gInfoRow) return;
    if (gSwBlock.on != YMCBlockAnalytics()) [gSwBlock setOn:YMCBlockAnalytics() animated:YES];

    // сведения: сборка, подпись, версия, заблокированные запросы
#ifndef YMC_BUILD_SHA
#define YMC_BUILD_SHA "unknown"
#endif
    NSMutableArray *specs = [NSMutableArray array];
    [specs addObject:@[[NSString stringWithFormat:@"Сборка %s", YMC_BUILD_SHA], @(M3ChipNeutral)]];
    NSInteger days = YMCProvisionDaysLeft();
    if (days != NSIntegerMax) {
        if (days < 0) [specs addObject:@[@"Подпись истекла", @(M3ChipError)]];
        else [specs addObject:@[[NSString stringWithFormat:@"Подпись: %ld дн.", (long)days], @(days <= 1 ? M3ChipError : (days <= 3 ? M3ChipNeutral : M3ChipGood))]];
    }
    [specs addObject:YMCAppVersionVerified() ? @[[NSString stringWithFormat:@"Версия %@", YMCAppVersion()], @(M3ChipGood)]
                                             : @[[NSString stringWithFormat:@"Версия %@ не проверена", YMCAppVersion()], @(M3ChipError)]];
    if (YMCBlockedCount() > 0) [specs addObject:@[[NSString stringWithFormat:@"Заблокировано: %ld", (long)YMCBlockedCount()], @(M3ChipNeutral)]];
    NSMutableString *sig = [NSMutableString string];
    for (NSArray *s in specs) [sig appendFormat:@"%@|%@;", s[0], s[1]];
    if ([sig isEqualToString:gInfoSig]) return;
    gInfoSig = [sig copy];
    for (UIView *v in gInfoRow.arrangedSubviews) { [gInfoRow removeArrangedSubview:v]; [v removeFromSuperview]; }
    for (NSArray *s in specs) [gInfoRow addArrangedSubview:[M3Chip chip:s[0] style:(M3ChipStyle)[s[1] integerValue]]];
    UIView *fill = [UIView new];
    [fill setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [gInfoRow addArrangedSubview:fill];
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

    // плашка статуса: жидкое стекло, парит поверх приложения (уровень 3)
    gPillHost = [UIView new];
    M3Elevate(gPillHost, 3);  // тень снаружи, blur и блик внутри маски капсулы
    gPill = M3GlassCapsule();
    [gPillHost addSubview:gPill];
    gDot = [UIView new]; gDot.layer.cornerRadius = 5;
    gPillLabel = [UILabel new]; gPillLabel.lineBreakMode = NSLineBreakByTruncatingTail; gPillLabel.font = M3Font(@"labelLarge"); gPillLabel.textColor = M3(@"onSurface");
    gBadge = [M3Chip chip:@"✓ оригинал" style:M3ChipBadge]; gBadge.hidden = YES;
    for (UIView *v in @[gDot, gPillLabel, gBadge]) [gPill.contentView addSubview:v];
    [gRoot.view addSubview:gPillHost];
    [gPill addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:act action:@selector(pillTap)]];
    [gPill addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:act action:@selector(pan:)]];

    // затемнение и нижний лист
    gScrim = [UIView new]; gScrim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.42]; gScrim.hidden = YES;
    [gScrim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:act action:@selector(closePanel)]];
    [gRoot.view addSubview:gScrim];

    gSheet = M3GlassPanel(28);
    gSheet.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    gSheet.hidden = YES;
    gScroll = [UIScrollView new]; gScroll.showsVerticalScrollIndicator = NO;
    [gSheet.contentView addSubview:gScroll];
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

    // статус-карточка: статус + сведения о сборке в одной стеклянной панели
    gStatusTitle = Lbl(@"titleMedium", @"onSurface", @"");
    gStatusSub = Lbl(@"bodyMedium", @"onSurface", @"");
    gInfoRow = [UIStackView new];
    gInfoRow.axis = UILayoutConstraintAxisHorizontal; gInfoRow.spacing = 8; gInfoRow.alignment = UIStackViewAlignmentCenter;
    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[gStatusTitle, gStatusSub, gInfoRow]];
    st.axis = UILayoutConstraintAxisVertical; st.spacing = 8;
    [st setCustomSpacing:12 afterView:gStatusSub];
    gStatusCard = M3GlassPanel(22);
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [gStatusCard.contentView addSubview:st];
    UIEdgeInsets sin = UIEdgeInsetsMake(16, 20, 16, 20);
    [NSLayoutConstraint activateConstraints:@[
        [st.leadingAnchor constraintEqualToAnchor:gStatusCard.contentView.leadingAnchor constant:sin.left],
        [st.trailingAnchor constraintEqualToAnchor:gStatusCard.contentView.trailingAnchor constant:-sin.right],
        [st.topAnchor constraintEqualToAnchor:gStatusCard.contentView.topAnchor constant:sin.top],
        [st.bottomAnchor constraintEqualToAnchor:gStatusCard.contentView.bottomAnchor constant:-sin.bottom],
    ]];

    // переключатели
    gSwMain = [M3Switch new]; [gSwMain addTarget:act action:@selector(mainChanged:) forControlEvents:UIControlEventValueChanged];
    gSwRevive = [M3Switch new]; [gSwRevive addTarget:act action:@selector(reviveChanged:) forControlEvents:UIControlEventValueChanged];
    gSwMarks = [M3Switch new]; [gSwMarks addTarget:act action:@selector(marksChanged:) forControlEvents:UIControlEventValueChanged];
    gSwBlock = [M3Switch new]; [gSwBlock addTarget:act action:@selector(blockChanged:) forControlEvents:UIControlEventValueChanged];
    gSwMain.on = YMCEnabled(); gSwRevive.on = YMCReviveEnabled(); gSwMarks.on = YMCMarksEnabled();
    gSwBlock.on = YMCBlockAnalytics();
    UILabel *section = Lbl(@"labelLarge", @"primary", @"Защита");
    UILabel *playerSection = Lbl(@"labelLarge", @"primary", @"Трек и тексты");
    UILabel *dataSection = Lbl(@"labelLarge", @"primary", @"Данные и проверка");

    M3Button *local = [M3Button button:@"Моя музыка · локальный плеер" style:M3ButtonFilled symbol:@"music.note.list"];
    [local addTarget:act action:@selector(openLocalPlayer) forControlEvents:UIControlEventTouchUpInside];
    M3Button *copy = [M3Button button:@"Копировать трек" style:M3ButtonTonal symbol:@"doc.on.doc"];
    [copy addTarget:act action:@selector(copyTrack) forControlEvents:UIControlEventTouchUpInside];
    M3Button *own = [M3Button button:@"Свои тексты" style:M3ButtonOutlined symbol:@"text.alignleft"];
    [own addTarget:act action:@selector(ownLyrics) forControlEvents:UIControlEventTouchUpInside];
    M3Button *find = [M3Button button:@"Найти текст" style:M3ButtonOutlined symbol:@"magnifyingglass"];
    [find addTarget:act action:@selector(findLyrics) forControlEvents:UIControlEventTouchUpInside];
    M3Button *lyrics = [M3Button button:@"Источник текстов" style:M3ButtonOutlined symbol:@"link"];
    [lyrics addTarget:act action:@selector(lyricsSource) forControlEvents:UIControlEventTouchUpInside];
    for (UIView *b in @[local, copy, find, own, lyrics]) [b.heightAnchor constraintEqualToConstant:44].active = YES;

    // действия
    M3Button *hist = [M3Button button:@"История и статистика" style:M3ButtonFilled symbol:@"clock.arrow.circlepath"];
    [hist addTarget:act action:@selector(openHistory) forControlEvents:UIControlEventTouchUpInside];
    M3Button *test = [M3Button button:@"Проверка" style:M3ButtonTonal symbol:@"checkmark.seal"];
    [test addTarget:act action:@selector(selfTest) forControlEvents:UIControlEventTouchUpInside];
    M3Button *refresh = [M3Button button:@"Обновить" style:M3ButtonTonal symbol:@"arrow.clockwise"];
    [refresh addTarget:act action:@selector(refresh) forControlEvents:UIControlEventTouchUpInside];
    M3Button *likes = [M3Button button:@"Лайки в файл" style:M3ButtonOutlined symbol:nil];
    [likes addTarget:act action:@selector(exportLikes) forControlEvents:UIControlEventTouchUpInside];
    M3Button *report = [M3Button button:@"О цензуре" style:M3ButtonOutlined symbol:@"flag"];
    [report addTarget:act action:@selector(reportCensor) forControlEvents:UIControlEventTouchUpInside];
    M3Button *src = [M3Button button:@"Источники" style:M3ButtonOutlined symbol:@"link"];
    M3Button *mine = [M3Button button:@"Свои подмены" style:M3ButtonOutlined symbol:nil];
    [mine addTarget:act action:@selector(userSubs) forControlEvents:UIControlEventTouchUpInside];
    [src addTarget:act action:@selector(listSource) forControlEvents:UIControlEventTouchUpInside];
    M3Button *logb = [M3Button button:@"Журнал" style:M3ButtonOutlined symbol:@"square.and.arrow.up"];
    [logb addTarget:act action:@selector(shareLog) forControlEvents:UIControlEventTouchUpInside];
    M3Button *chan = [M3Button button:@"Канал автора · t.me/censuregram" style:M3ButtonText symbol:@"paperplane"];
    [chan addTarget:act action:@selector(openChannel) forControlEvents:UIControlEventTouchUpInside];
    for (UIView *b in @[hist, test, refresh, likes, report, src, mine, logb, chan]) [b.heightAnchor constraintEqualToConstant:44].active = YES;

    UIView *swBlock = SwitchRow(@"Блокировать аналитику", @"Запросы AppMetrica и Метрики не уходят из приложения", gSwBlock);
    UIView *rowPair1 = Pair(test, refresh), *rowPair2 = Pair(likes, report), *rowPair3 = Pair(src, mine);

    // переключатели и кнопки больше не висят прямо на фоне листа отдельными рядами —
    // сгруппированы в стеклянные карточки, как секции в современных настройках
    UIView *protectionCard = GlassGroup(@[
        SwitchRow(@"Подмена цензуры", @"Заменяет запикнутые версии оригиналами", gSwMain), HairlineDivider(),
        SwitchRow(@"Вернуть удалённые треки", @"Страницы артистов, альбомы и тексты песен из базы", gSwRevive), HairlineDivider(),
        SwitchRow(@"Метка ✓ в названии", @"Отмечает подменённые треки в списках", gSwMarks), HairlineDivider(),
        swBlock,
    ]);
    UIView *playerCard = GlassGroup(@[local, copy, find, own, lyrics]);
    UIView *dataCard = GlassGroup(@[hist, rowPair1, rowPair2, rowPair3, logb]);

    gStack = [[UIStackView alloc] initWithArrangedSubviews:@[handleBox, header, gStatusCard,
        section, protectionCard, playerSection, playerCard, dataSection, dataCard, chan]];
    gStack.axis = UILayoutConstraintAxisVertical; gStack.spacing = 10;
    [gStack setCustomSpacing:12 afterView:handleBox];
    [gStack setCustomSpacing:16 afterView:header];
    [gStack setCustomSpacing:20 afterView:gStatusCard];
    [gStack setCustomSpacing:6 afterView:section];
    [gStack setCustomSpacing:20 afterView:protectionCard];
    [gStack setCustomSpacing:6 afterView:playerSection];
    [gStack setCustomSpacing:20 afterView:playerCard];
    [gStack setCustomSpacing:6 afterView:dataSection];
    [gStack setCustomSpacing:16 afterView:dataCard];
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
    gPlayerHooked = (gOrigPlayerReplace != NULL);
    YMCLogExt([NSString stringWithFormat:@"перехват плеера: AVPlayer %@, AVQueuePlayer %@", gOrigPlayerReplace ? @"✓" : @"✗", gOrigQueueReplace ? @"✓" : @"(наследует)"]);
}

#pragma mark - запуск

void YMCUIStart(BOOL safeMode) {
    gSafeMode = safeMode;
    if (!safeMode) InstallPlayerHook();
    [[NSNotificationCenter defaultCenter] addObserverForName:YMCExtrasChanged object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) { Redraw(); }];
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                       queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ EnsureWindow(); });
    }];
}
