#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import "YMCUI.h"
#import "YMCHistory.h"
#import "YMCRevive.h"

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

#pragma mark - окно и вью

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
static UIView *gPill;
static UILabel *gPillLabel, *gBadge;
static UIView *gDot;
static UIView *gPanel;
static UILabel *gPanelStatus, *gPanelInfo;
static UISwitch *gSwitch, *gMarksSwitch, *gReviveSwitch;
static UIView *gStack;

@interface YMCActions : NSObject
+ (instancetype)shared;
@end

static UIColor *StatusColor(NSString **text) {
    if (gSafeMode) { *text = @"безопасный режим"; return UIColor.systemRedColor; }
    if (!YMCEnabled()) { *text = @"выключен"; return UIColor.systemGrayColor; }
    if (gListCount <= 0) { *text = gListError ? @"нет списка" : @"загрузка списка…"; return UIColor.systemOrangeColor; }
    *text = @"работает"; return UIColor.systemGreenColor;
}

static void LayoutPill(void) {
    if (!gPill || !gRoot) return;
    NSString *t; UIColor *c = StatusColor(&t);
    gDot.backgroundColor = c;
    gPillLabel.text = [NSString stringWithFormat:@"YMcensure · %@", t];
    BOOL badge = (gCurrentTid != nil) || (RecentSubstitution() && YMCEnabled() && !gSafeMode);
    gBadge.hidden = !badge;
    CGSize ls = [gPillLabel sizeThatFits:CGSizeMake(300, 20)];
    CGFloat x = 10;
    gDot.frame = CGRectMake(x, 11, 8, 8); x += 14;
    gPillLabel.frame = CGRectMake(x, 5, ls.width, 20); x += ls.width + 8;
    if (badge) {
        CGSize bs = [gBadge sizeThatFits:CGSizeMake(200, 18)];
        gBadge.frame = CGRectMake(x, 6, bs.width + 12, 18); x += bs.width + 12 + 6;
    } else x += 2;
    CGPoint pos = CGPointMake(12, 0);
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:kPosKey];
    UIEdgeInsets si = gRoot.view.safeAreaInsets;
    CGRect b = gRoot.view.bounds;
    CGFloat w = x, h = 30;
    if (saved.count == 2) pos = CGPointMake([saved[0] doubleValue] * b.size.width, [saved[1] doubleValue] * b.size.height);
    else pos = CGPointMake(12, si.top + 4);
    pos.x = MAX(4, MIN(pos.x, b.size.width - w - 4));
    pos.y = MAX(si.top, MIN(pos.y, b.size.height - h - si.bottom));
    gPill.frame = CGRectMake(pos.x, pos.y, w, h);
}

static void LayoutPanel(void) {
    if (!gPanel) return;
    NSString *t; UIColor *c = StatusColor(&t);
    gPanelStatus.text = [NSString stringWithFormat:@"● %@", t];
    gPanelStatus.textColor = c;
    gSwitch.on = YMCEnabled();
    gMarksSwitch.on = YMCMarksEnabled();
    gReviveSwitch.on = YMCReviveEnabled();
    NSMutableString *s = [NSMutableString string];
    if (gListCount > 0) {
        NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"HH:mm:ss";
        [s appendFormat:@"Список замен: %ld треков (обновлён %@)\n", (long)gListCount, gListDate ? [f stringFromDate:gListDate] : @"—"];
    } else [s appendFormat:@"Список замен: не загружен%@\n", gListError ? [NSString stringWithFormat:@" (%@)", gListError] : @""];
    [s appendFormat:@"Подмен звука за этот запуск: %ld\n", (long)gSubstituted];
    if (gCurrentTid) [s appendFormat:@"Сейчас играет оригинал: трек %@\n", gCurrentTid];
    else if (gLastTid) [s appendFormat:@"Последняя подмена: трек %@\n", gLastTid];
    else [s appendString:@"Подмен пока не было: включите трек из списка\n"];
    if (gSafeMode) [s appendString:@"Прошлый запуск упал, перехват отключён. Перезапустите приложение."];
    gPanelInfo.text = [s stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
    CGFloat w = MIN(330, gRoot.view.bounds.size.width - 24);
    CGSize sz = [gStack systemLayoutSizeFittingSize:CGSizeMake(w - 32, 0)
                     withHorizontalFittingPriority:UILayoutPriorityRequired
                           verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGFloat x = MAX(12, MIN(gPill.frame.origin.x, gRoot.view.bounds.size.width - w - 12));
    CGFloat y = CGRectGetMaxY(gPill.frame) + 8;
    gPanel.frame = CGRectMake(x, y, w, sz.height + 32);
}

static void Redraw(void) { LayoutPill(); LayoutPanel(); }

@implementation YMCActions
+ (instancetype)shared { static YMCActions *a; static dispatch_once_t o; dispatch_once(&o, ^{ a = [YMCActions new]; }); return a; }
- (void)togglePanel { gPanel.hidden = !gPanel.hidden; if (!gPanel.hidden) LayoutPanel(); }
- (void)switchChanged:(UISwitch *)s {
    [[NSUserDefaults standardUserDefaults] setBool:s.on forKey:kEnabledKey];
    YMCLogExt(s.on ? @"подмена включена пользователем" : @"подмена выключена пользователем");
    Redraw();
}
- (void)marksChanged:(UISwitch *)s {
    [[NSUserDefaults standardUserDefaults] setBool:s.on forKey:kMarksKey];
    YMCLogExt(s.on ? @"метки ✓ включены" : @"метки ✓ выключены");
}
- (void)reviveChanged:(UISwitch *)s {
    [[NSUserDefaults standardUserDefaults] setBool:s.on forKey:kReviveKey];
    YMCLogExt(s.on ? @"возврат удалённых включён" : @"возврат удалённых выключен");
}
- (void)openHistory { YMCShowHistory(gRoot); }
- (void)openChannel {
    NSURL *u = [NSURL URLWithString:@"https://t.me/censuregram"];
    [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
}
- (void)refresh { if (gRefresh) gRefresh(); YMCLogExt(@"ручное обновление списка"); }
- (void)shareLog {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSURL *u = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"YMcensure.log"]];
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[u] applicationActivities:nil];
    vc.popoverPresentationController.sourceView = gPanel;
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
    LayoutPanel();
}
@end

static UIButton *MakeButton(NSString *title, SEL sel) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    b.contentEdgeInsets = UIEdgeInsetsMake(8, 12, 8, 12);
    b.backgroundColor = [UIColor.tertiarySystemFillColor colorWithAlphaComponent:0.6];
    b.layer.cornerRadius = 10;
    [b addTarget:[YMCActions shared] action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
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

    // плашка
    UIVisualEffectView *pill = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
    pill.layer.cornerRadius = 15; pill.clipsToBounds = YES;
    gPill = pill;
    gDot = [UIView new]; gDot.layer.cornerRadius = 4;
    gPillLabel = [UILabel new]; gPillLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]; gPillLabel.textColor = UIColor.labelColor;
    gBadge = [UILabel new]; gBadge.text = @"✓ оригинал"; gBadge.textAlignment = NSTextAlignmentCenter;
    gBadge.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold]; gBadge.textColor = UIColor.whiteColor;
    gBadge.backgroundColor = UIColor.systemGreenColor; gBadge.layer.cornerRadius = 9; gBadge.clipsToBounds = YES; gBadge.hidden = YES;
    for (UIView *v in @[gDot, gPillLabel, gBadge]) [pill.contentView addSubview:v];
    [gRoot.view addSubview:pill];
    [pill addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:[YMCActions shared] action:@selector(togglePanel)]];
    [pill addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:[YMCActions shared] action:@selector(pan:)]];

    // панель настроек
    UIVisualEffectView *panel = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    panel.layer.cornerRadius = 18; panel.clipsToBounds = YES; panel.hidden = YES;
    gPanel = panel;
    UILabel *title = [UILabel new]; title.text = @"YMcensure"; title.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBold];
    UILabel *author = [UILabel new]; author.text = @"by t.me/censuregram";
    author.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold]; author.textColor = UIColor.systemBlueColor;
    author.userInteractionEnabled = YES;
    [author addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:[YMCActions shared] action:@selector(openChannel)]];
    gPanelStatus = [UILabel new]; gPanelStatus.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    UILabel *swl = [UILabel new]; swl.text = @"Подмена цензуры"; swl.font = [UIFont systemFontOfSize:16];
    gSwitch = [UISwitch new];
    [gSwitch addTarget:[YMCActions shared] action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[swl, gSwitch]];
    row.axis = UILayoutConstraintAxisHorizontal; row.alignment = UIStackViewAlignmentCenter; row.distribution = UIStackViewDistributionEqualSpacing;
    UILabel *mkl = [UILabel new]; mkl.text = @"Метка ✓ у подменённых"; mkl.font = [UIFont systemFontOfSize:16];
    gMarksSwitch = [UISwitch new];
    [gMarksSwitch addTarget:[YMCActions shared] action:@selector(marksChanged:) forControlEvents:UIControlEventValueChanged];
    UIStackView *row2 = [[UIStackView alloc] initWithArrangedSubviews:@[mkl, gMarksSwitch]];
    row2.axis = UILayoutConstraintAxisHorizontal; row2.alignment = UIStackViewAlignmentCenter; row2.distribution = UIStackViewDistributionEqualSpacing;
    UILabel *rvl = [UILabel new]; rvl.text = @"Вернуть удалённые треки"; rvl.font = [UIFont systemFontOfSize:16];
    gReviveSwitch = [UISwitch new];
    [gReviveSwitch addTarget:[YMCActions shared] action:@selector(reviveChanged:) forControlEvents:UIControlEventValueChanged];
    UIStackView *row3 = [[UIStackView alloc] initWithArrangedSubviews:@[rvl, gReviveSwitch]];
    row3.axis = UILayoutConstraintAxisHorizontal; row3.alignment = UIStackViewAlignmentCenter; row3.distribution = UIStackViewDistributionEqualSpacing;
    gPanelInfo = [UILabel new]; gPanelInfo.numberOfLines = 0; gPanelInfo.font = [UIFont systemFontOfSize:13]; gPanelInfo.textColor = UIColor.secondaryLabelColor;
    UIButton *b0 = MakeButton(@"История и статистика", @selector(openHistory));
    b0.backgroundColor = [UIColor.systemBlueColor colorWithAlphaComponent:0.25];
    UIButton *b1 = MakeButton(@"Обновить список", @selector(refresh));
    UIButton *b2 = MakeButton(@"Поделиться журналом", @selector(shareLog));
    UIButton *b4 = MakeButton(@"Канал автора · t.me/censuregram", @selector(openChannel));
    UIButton *b3 = MakeButton(@"Свернуть", @selector(togglePanel));
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, author, gPanelStatus, row, row2, row3, gPanelInfo, b0, b1, b2, b4, b3]];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    gStack = stack;
    [panel.contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:panel.contentView.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:panel.contentView.trailingAnchor constant:-16],
        [stack.topAnchor constraintEqualToAnchor:panel.contentView.topAnchor constant:16],
    ]];
    [gRoot.view addSubview:panel];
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
