#import "YMCLocalPlayerVC.h"
#import "YMCLocalMedia.h"
#import "YMCTheme.h"
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <ImageIO/ImageIO.h>
#import <math.h>

static NSString *TimeText(double value) {
    NSInteger seconds = isfinite(value) && value >= 0 ? (NSInteger)value : 0;
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(seconds/60), (long)(seconds%60)];
}
static UILabel *Text(CGFloat size, UIFontWeight weight, UIColor *color) {
    UILabel *label = [UILabel new]; label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color; label.numberOfLines = 1; label.lineBreakMode = NSLineBreakByTruncatingTail;
    return label;
}
static UIButton *IconButton(NSString *symbol, NSString *label, id target, SEL action) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    button.tintColor = M3(@"onSurface");
    button.accessibilityLabel = label;
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    [button.widthAnchor constraintEqualToConstant:48].active = YES;
    [button.heightAnchor constraintEqualToConstant:48].active = YES;
    return button;
}
static void Put(UIView *v, UIView *parent, CGFloat inset) {
    v.translatesAutoresizingMaskIntoConstraints = NO; [parent addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [v.leadingAnchor constraintEqualToAnchor:parent.leadingAnchor constant:inset],
        [v.trailingAnchor constraintEqualToAnchor:parent.trailingAnchor constant:-inset],
        [v.topAnchor constraintEqualToAnchor:parent.topAnchor constant:inset],
        [v.bottomAnchor constraintEqualToAnchor:parent.bottomAnchor constant:-inset]
    ]];
}

static UIImage *CoverImage(NSURL *url) {
    if (!url) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return nil;
    NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                               (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@768,
                               (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES};
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    UIImage *result = image ? [UIImage imageWithCGImage:image] : nil;
    if (image) CGImageRelease(image); CFRelease(source);
    return result;
}

@interface YMCLocalPlayerVC : UIViewController <UITableViewDataSource,UITableViewDelegate,UIDocumentPickerDelegate,AVAudioPlayerDelegate>
@property(nonatomic,strong) YMCLocalMediaStore *store;
@property(nonatomic,strong) AVAudioPlayer *audio;
@property(nonatomic,copy) NSString *currentID;
@property(nonatomic,strong) NSTimer *tick;
@property(nonatomic,strong) NSArray<NSDictionary *> *rows;
@property(nonatomic,strong) UIView *body;
@property(nonatomic,strong) UITableView *table;
@property(nonatomic,strong) UIStackView *libraryView;
@property(nonatomic,strong) UIScrollView *playerView;
@property(nonatomic,strong) UISegmentedControl *tabs;
@property(nonatomic,strong) UILabel *empty;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,strong) UILabel *titleLabel;
@property(nonatomic,strong) UILabel *artistLabel;
@property(nonatomic,strong) UILabel *elapsedLabel;
@property(nonatomic,strong) UILabel *durationLabel;
@property(nonatomic,strong) UILabel *miniTitle;
@property(nonatomic,strong) UILabel *miniArtist;
@property(nonatomic,strong) UIButton *playButton;
@property(nonatomic,strong) UIButton *miniPlayButton;
@property(nonatomic,strong) UIButton *importButton;
@property(nonatomic,strong) UIButton *exportButton;
@property(nonatomic,strong) UISlider *progress;
@property(nonatomic,strong) UIImageView *coverView;
@property(nonatomic,strong) UIImageView *backdrop;
@property(nonatomic,strong) UIImageView *miniCover;
@property(nonatomic,strong) UIView *coverBox;
@property(nonatomic,strong) UIActivityIndicatorView *spinner;
@property(nonatomic) BOOL scrubbing;
@property(nonatomic) BOOL importing;
@property(nonatomic) BOOL exporting;
@property(nonatomic,strong) NSURL *exportDirectory;
@property(nonatomic) BOOL repeatTrack;
@property(nonatomic,weak) UIWindow *previousKeyWindow;
@end

@implementation YMCLocalPlayerVC

- (void)alert:(NSString *)title message:(NSString *)message {
    if (!self.view.window) return;
    if (self.presentedViewController) {
        if (self.presentedViewController.isBeingDismissed) {
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 350*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [weakSelf alert:title message:message]; });
        }
        return;
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (NSDictionary *)currentTrack {
    for (NSDictionary *t in self.rows) if ([t[@"id"] isEqual:self.currentID]) return t;
    return nil;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor colorWithRed:0.065 green:0.065 blue:0.09 alpha:1];
    NSError *error = nil; self.store = [YMCLocalMediaStore defaultStore:&error];
    self.rows = self.store.tracks ?: @[];
    self.backdrop = [UIImageView new]; self.backdrop.contentMode = UIViewContentModeScaleAspectFill;
    self.backdrop.clipsToBounds = YES; Put(self.backdrop, self.view, 0);
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    Put(blur, self.view, 0);
    UIView *shade = [UIView new]; shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.50]; Put(shade, self.view, 0);
    UIView *safe = [UIView new]; safe.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:safe];
    [NSLayoutConstraint activateConstraints:@[
        [safe.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor constant:16],
        [safe.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16],
        [safe.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:8],
        [safe.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-8],
    ]];
    UIButton *close = IconButton(@"xmark", @"Закрыть локальный плеер", self, @selector(close));
    self.importButton = IconButton(@"plus", @"Импортировать треки из Файлов", self, @selector(importFiles));
    self.importButton.enabled = self.store != nil;
    UILabel *heading = Text(22, UIFontWeightBold, M3(@"onSurface")); heading.text = @"Моя музыка"; heading.textAlignment = NSTextAlignmentCenter;
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[close, heading, self.importButton]];
    header.axis = UILayoutConstraintAxisHorizontal; header.alignment = UIStackViewAlignmentCenter;
    self.tabs = [[UISegmentedControl alloc] initWithItems:@[@"Плеер", @"Медиатека"]];
    self.tabs.selectedSegmentIndex = 1; [self.tabs.heightAnchor constraintEqualToConstant:38].active = YES;
    self.tabs.accessibilityLabel = @"Экран локальной музыки";
    [self.tabs addTarget:self action:@selector(changeTab) forControlEvents:UIControlEventValueChanged];
    self.status = Text(12, UIFontWeightMedium, M3(@"onSurfaceVariant")); self.status.textAlignment = NSTextAlignmentCenter; self.status.numberOfLines = 2;
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium]; self.spinner.hidesWhenStopped = YES;
    UIStackView *meta = [[UIStackView alloc] initWithArrangedSubviews:@[self.spinner,self.status]];
    meta.axis = UILayoutConstraintAxisHorizontal; meta.alignment = UIStackViewAlignmentCenter; meta.spacing = 5;
    self.body = [UIView new];
    UIStackView *root = [[UIStackView alloc] initWithArrangedSubviews:@[header,self.tabs,meta,self.body]];
    root.axis = UILayoutConstraintAxisVertical; root.spacing = 12; Put(root,safe,0);
    [self createLibrary]; [self createPlayer]; [self changeTab]; [self refresh];
    if (!self.store) self.status.text = error.localizedDescription ?: @"Медиатека недоступна";
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(appBackground:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(interrupted:) name:AVAudioSessionInterruptionNotification object:nil];
}

- (void)createLibrary {
    self.table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.table.backgroundColor = UIColor.clearColor; self.table.separatorColor = [UIColor colorWithWhite:1 alpha:0.13];
    self.table.rowHeight = 68; self.table.dataSource = self; self.table.delegate = self;
    [self.table registerClass:UITableViewCell.class forCellReuseIdentifier:@"track"];
    self.empty = Text(16,UIFontWeightMedium,M3(@"onSurfaceVariant")); self.empty.numberOfLines = 0;
    self.empty.textAlignment = NSTextAlignmentCenter; self.empty.text = @"Здесь будут твои треки.\nНажми «+», чтобы импортировать музыку из Файлов.";
    self.table.backgroundView = self.empty;

    self.miniCover = [UIImageView new]; self.miniCover.contentMode = UIViewContentModeScaleAspectFill;
    self.miniCover.layer.cornerRadius = 11; self.miniCover.clipsToBounds = YES; self.miniCover.tintColor = M3(@"primary");
    [NSLayoutConstraint activateConstraints:@[[self.miniCover.widthAnchor constraintEqualToConstant:46],[self.miniCover.heightAnchor constraintEqualToConstant:46]]];
    self.miniTitle = Text(14,UIFontWeightSemibold,M3(@"onSurface"));
    self.miniArtist = Text(12,UIFontWeightRegular,M3(@"onSurfaceVariant"));
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[self.miniTitle,self.miniArtist]];
    labels.axis = UILayoutConstraintAxisVertical; labels.spacing = 3;
    UIView *open = [UIView new]; open.accessibilityLabel = @"Открыть плеер"; open.isAccessibilityElement = YES;
    UIStackView *openItems = [[UIStackView alloc] initWithArrangedSubviews:@[self.miniCover,labels]];
    openItems.axis = UILayoutConstraintAxisHorizontal; openItems.spacing = 10; openItems.alignment = UIStackViewAlignmentCenter; Put(openItems,open,0);
    [open addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openPlayer)]];
    self.miniPlayButton = IconButton(@"play.fill", @"Воспроизвести", self, @selector(togglePlay));
    UIStackView *mini = [[UIStackView alloc] initWithArrangedSubviews:@[open,self.miniPlayButton]];
    mini.axis = UILayoutConstraintAxisHorizontal; mini.spacing = 4; mini.alignment = UIStackViewAlignmentCenter;
    UIVisualEffectView *glass = M3GlassPanel(22); Put(mini,glass.contentView,9);
    [glass.heightAnchor constraintEqualToConstant:68].active = YES;
    self.libraryView = [[UIStackView alloc] initWithArrangedSubviews:@[self.table,glass]];
    self.libraryView.axis = UILayoutConstraintAxisVertical; self.libraryView.spacing = 10; Put(self.libraryView,self.body,0);
}

- (void)createPlayer {
    self.playerView = [UIScrollView new]; self.playerView.showsVerticalScrollIndicator = NO; Put(self.playerView,self.body,0);
    self.coverBox = [UIView new];
    self.coverBox.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
    self.coverBox.layer.cornerRadius = 26; self.coverBox.layer.cornerCurve = kCACornerCurveContinuous; self.coverBox.clipsToBounds = YES;
    self.coverView = [UIImageView new]; self.coverView.clipsToBounds = YES; self.coverView.contentMode = UIViewContentModeScaleAspectFit;
    self.coverView.tintColor = M3(@"primary"); Put(self.coverView,self.coverBox,0);
    [self.coverBox.heightAnchor constraintEqualToAnchor:self.coverBox.widthAnchor].active = YES;
    self.titleLabel = Text(25,UIFontWeightBold,M3(@"onSurface")); self.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.titleLabel.numberOfLines = 2;
    self.artistLabel = Text(16,UIFontWeightMedium,M3(@"onSurfaceVariant")); self.artistLabel.textAlignment = NSTextAlignmentCenter;
    self.progress = [UISlider new]; self.progress.minimumValue = 0; self.progress.maximumValue = 1;
    self.progress.minimumTrackTintColor = M3(@"primary"); self.progress.accessibilityLabel = @"Позиция воспроизведения";
    [self.progress addTarget:self action:@selector(beginSeek) forControlEvents:UIControlEventTouchDown];
    [self.progress addTarget:self action:@selector(seekChanged) forControlEvents:UIControlEventValueChanged];
    [self.progress addTarget:self action:@selector(endSeek) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
    self.elapsedLabel = Text(12,UIFontWeightMedium,M3(@"onSurfaceVariant")); self.elapsedLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
    self.durationLabel = Text(12,UIFontWeightMedium,M3(@"onSurfaceVariant")); self.durationLabel.textAlignment = NSTextAlignmentRight;
    self.durationLabel.font = self.elapsedLabel.font;
    UIStackView *times = [[UIStackView alloc] initWithArrangedSubviews:@[self.elapsedLabel,self.durationLabel]];
    times.axis = UILayoutConstraintAxisHorizontal; times.distribution = UIStackViewDistributionFillEqually;
    UIButton *prev = IconButton(@"backward.end.fill",@"Предыдущий трек",self,@selector(previousTrack));
    UIButton *next = IconButton(@"forward.end.fill",@"Следующий трек",self,@selector(nextTrack));
    self.playButton = IconButton(@"play.fill",@"Воспроизвести",self,@selector(togglePlay));
    self.playButton.tintColor = M3(@"primary");
    UIStackView *transport = [[UIStackView alloc] initWithArrangedSubviews:@[prev,self.playButton,next]];
    transport.axis = UILayoutConstraintAxisHorizontal; transport.distribution = UIStackViewDistributionEqualSpacing; transport.alignment = UIStackViewAlignmentCenter;
    UIVisualEffectView *glass = M3GlassCapsule(); Put(transport,glass.contentView,8);
    [glass.heightAnchor constraintEqualToConstant:64].active = YES;
    M3Button *repeat = [M3Button button:@"Повтор" style:M3ButtonOutlined symbol:@"repeat"];
    [repeat addTarget:self action:@selector(toggleRepeat:) forControlEvents:UIControlEventTouchUpInside];
    self.exportButton = [M3Button button:@"В Файлы" style:M3ButtonOutlined symbol:@"square.and.arrow.up"];
    [self.exportButton addTarget:self action:@selector(exportCurrent) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[repeat,self.exportButton]];
    actions.axis = UILayoutConstraintAxisHorizontal; actions.distribution = UIStackViewDistributionFillEqually; actions.spacing = 10;
    [actions.heightAnchor constraintEqualToConstant:44].active = YES;
    UIStackView *panel = [[UIStackView alloc] initWithArrangedSubviews:@[self.progress,times,glass,actions]];
    panel.axis = UILayoutConstraintAxisVertical; panel.spacing = 7;
    UIVisualEffectView *card = M3GlassPanel(26); Put(panel,card.contentView,12);
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.coverBox,self.titleLabel,self.artistLabel,card]];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 13;
    stack.translatesAutoresizingMaskIntoConstraints = NO; [self.playerView addSubview:stack];
    // Centred and capped on iPad; scrolls on smaller phones.
    NSLayoutConstraint *width = [stack.widthAnchor constraintEqualToAnchor:self.playerView.frameLayoutGuide.widthAnchor constant:-16]; width.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:self.playerView.frameLayoutGuide.centerXAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:460],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:self.playerView.frameLayoutGuide.widthAnchor constant:-16],
        width,
        [stack.topAnchor constraintEqualToAnchor:self.playerView.contentLayoutGuide.topAnchor constant:10],
        [stack.bottomAnchor constraintEqualToAnchor:self.playerView.contentLayoutGuide.bottomAnchor constant:-10],
        [self.playerView.contentLayoutGuide.widthAnchor constraintEqualToAnchor:self.playerView.frameLayoutGuide.widthAnchor]
    ]];
}

- (void)changeTab {
    BOOL player = self.tabs.selectedSegmentIndex == 0;
    self.playerView.hidden = !player; self.libraryView.hidden = player;
}
- (void)openPlayer { self.tabs.selectedSegmentIndex = 0; [self changeTab]; }
- (void)refresh {
    self.rows = self.store.tracks ?: @[];
    NSDictionary *t = [self currentTrack];
    UIImage *art = CoverImage([self.store artworkURLForTrack:t ?: @{}]);
    UIImage *fallback = [UIImage systemImageNamed:@"waveform" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:92 weight:UIImageSymbolWeightUltralight]];
    self.coverView.image = art ?: fallback; self.coverView.contentMode = art ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
    self.backdrop.image = art; self.miniCover.image = art ?: [UIImage systemImageNamed:@"waveform"];
    self.titleLabel.text = t[@"title"] ?: @"Выбери трек";
    self.artistLabel.text = [t[@"artist"] length] ? t[@"artist"] : (t ? @"Локальный файл" : @"Музыка из твоих Файлов");
    self.miniTitle.text = t[@"title"] ?: @"Ничего не играет";
    self.miniArtist.text = self.artistLabel.text;
    self.empty.hidden = self.rows.count > 0;
    if (!self.importing && self.store) self.status.text = [NSString stringWithFormat:@"Локальная медиатека · %lu",(unsigned long)self.rows.count];
    self.exportButton.enabled = t != nil && !self.exporting; self.progress.enabled = t != nil;
    [self.table reloadData]; [self updatePlaybackUI];
}

- (void)updatePlaybackUI {
    BOOL playing = self.audio.isPlaying;
    NSString *symbol = playing ? @"pause.fill" : @"play.fill";
    NSString *verb = playing ? @"Пауза" : @"Воспроизвести";
    for (UIButton *button in @[self.playButton,self.miniPlayButton]) {
        [button setImage:[UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
        button.accessibilityLabel = verb; button.enabled = self.rows.count > 0;
    }
    double position = self.audio.currentTime, duration = self.audio.duration;
    if (!self.scrubbing) self.progress.value = duration > 0 ? position / duration : 0;
    self.elapsedLabel.text = TimeText(self.scrubbing ? duration*self.progress.value : position);
    self.durationLabel.text = TimeText(duration);
    self.progress.accessibilityValue = self.elapsedLabel.text;
}

- (BOOL)mayStart {
    // Separate local audio from Yandex playback rather than hijacking its remote commands or streams.
    NSNumber *rate = [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate];
    if ([rate isKindOfClass:NSNumber.class] && rate.doubleValue > 0.01 && !self.audio.isPlaying) {
        [self alert:@"Пауза Яндекс Музыки" message:@"Сначала поставь текущую композицию Яндекса на паузу, затем запусти свой трек."];
        return NO;
    }
    return YES;
}
- (void)playTrack:(NSDictionary *)track {
    if (![self mayStart]) return;
    NSURL *url = [self.store fileURLForTrack:track];
    if (!url) { [self alert:@"Файл недоступен" message:@"Импортируй его заново из Файлов."]; return; }
    NSError *error = nil;
    AVAudioPlayer *player = [[AVAudioPlayer alloc] initWithContentsOfURL:url error:&error];
    if (!player) { [self alert:@"Не удалось открыть" message:error.localizedDescription ?: @"Этот формат не поддерживается системой."]; return; }
    [self.audio stop]; self.audio = player; self.audio.delegate = self;
    self.currentID = track[@"id"]; self.audio.numberOfLoops = self.repeatTrack ? -1 : 0;
    // The host owns the audio session category and lock-screen controls; do not overwrite them.
    if (![AVAudioSession.sharedInstance setActive:YES error:&error] || ![self.audio play])
        [self alert:@"Не удалось начать" message:error.localizedDescription ?: @"Аудиосистема сейчас недоступна."];
    [self refresh];
}
- (void)togglePlay {
    if (self.audio.isPlaying) [self.audio pause];
    else if (!self.audio && self.rows.count) [self playTrack:self.rows.firstObject];
    else if (self.audio && [self mayStart]) {
        NSError *error = nil;
        if (![AVAudioSession.sharedInstance setActive:YES error:&error] || ![self.audio play])
            [self alert:@"Не удалось начать" message:error.localizedDescription ?: @"Аудиосистема сейчас недоступна."];
    }
    [self updatePlaybackUI];
}
- (void)step:(NSInteger)offset {
    if (!self.rows.count) return;
    NSUInteger index = [self.rows indexOfObjectPassingTest:^BOOL(NSDictionary *item,NSUInteger idx,BOOL *stop){return [item[@"id"] isEqual:self.currentID];}];
    NSInteger count = self.rows.count;
    if (index == NSNotFound) [self playTrack:self.rows.firstObject];
    else [self playTrack:self.rows[((NSInteger)index + offset + count)%count]];
}
- (void)previousTrack { if (self.audio.currentTime > 3) { self.audio.currentTime = 0; [self updatePlaybackUI]; } else [self step:-1]; }
- (void)nextTrack { [self step:1]; }
- (void)toggleRepeat:(UIButton *)sender {
    self.repeatTrack = !self.repeatTrack; self.audio.numberOfLoops = self.repeatTrack ? -1 : 0;
    sender.selected = self.repeatTrack;
    [sender setTitle:self.repeatTrack ? @"Повтор ✓" : @"Повтор" forState:UIControlStateNormal];
}
- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    if (player != self.audio) return;
    if (flag && self.rows.count > 1) {
        NSUInteger index = [self.rows indexOfObjectPassingTest:^BOOL(NSDictionary *item,NSUInteger idx,BOOL *stop){return [item[@"id"] isEqual:self.currentID];}];
        if (index != NSNotFound && index + 1 < self.rows.count) [self playTrack:self.rows[index+1]];
    }
    [self updatePlaybackUI];
}
- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(NSError *)error {
    if (player == self.audio) { [player pause]; [self updatePlaybackUI]; [self alert:@"Ошибка звука" message:error.localizedDescription ?: @"Файл не читается."]; }
}
- (void)beginSeek { self.scrubbing = YES; }
- (void)seekChanged { if (self.audio) self.audio.currentTime = self.audio.duration*self.progress.value; [self updatePlaybackUI]; }
- (void)endSeek { self.scrubbing = NO; [self updatePlaybackUI]; }

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return self.rows.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"track" forIndexPath:indexPath];
    NSDictionary *t = self.rows[indexPath.row];
    UIListContentConfiguration *c = [UIListContentConfiguration subtitleCellConfiguration];
    c.text = t[@"title"]; c.secondaryText = [NSString stringWithFormat:@"%@%@%@",t[@"artist"],[t[@"artist"] length]?@" · ":@"",TimeText([t[@"duration"] doubleValue])];
    c.textProperties.color = [t[@"id"] isEqual:self.currentID] ? M3(@"primary") : M3(@"onSurface");
    c.secondaryTextProperties.color = M3(@"onSurfaceVariant");
    c.image = CoverImage([self.store artworkURLForTrack:t]) ?: [UIImage systemImageNamed:@"music.note"];
    c.imageProperties.maximumSize = CGSizeMake(46,46); c.imageProperties.cornerRadius = 9; c.imageProperties.tintColor = M3(@"primary");
    cell.contentConfiguration = c; cell.backgroundColor = UIColor.clearColor; cell.accessoryType = UITableViewCellAccessoryDetailButton; cell.tintColor = M3(@"primary");
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [table deselectRowAtIndexPath:indexPath animated:YES];
    [self playTrack:self.rows[indexPath.row]]; [self openPlayer];
}
- (void)tableView:(UITableView *)table accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *track = self.rows[indexPath.row];
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:track[@"title"] message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"Экспортировать оригинал в Файлы" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a){dispatch_after(dispatch_time(DISPATCH_TIME_NOW,350*NSEC_PER_MSEC),dispatch_get_main_queue(),^{[self exportTrack:track];});}]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Изменить название и исполнителя" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a){dispatch_after(dispatch_time(DISPATCH_TIME_NOW,350*NSEC_PER_MSEC),dispatch_get_main_queue(),^{[self editTrack:track];});}]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Удалить локальную копию" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a){dispatch_after(dispatch_time(DISPATCH_TIME_NOW,350*NSEC_PER_MSEC),dispatch_get_main_queue(),^{[self confirmRemove:track];});}]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView = [table cellForRowAtIndexPath:indexPath] ?: table;
    menu.popoverPresentationController.sourceRect = menu.popoverPresentationController.sourceView.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}
- (void)editTrack:(NSDictionary *)track {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Сведения о треке" message:@"Изменятся название и исполнитель в медиатеке. Исходный аудиофайл останется прежним." preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f){f.placeholder=@"Название"; f.text=track[@"title"];}];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f){f.placeholder=@"Исполнитель"; f.text=track[@"artist"];}];
    [a addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Сохранить" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *aa){
        NSError *error = nil;
        if (![self.store updateTrack:track title:a.textFields[0].text ?: @"" artist:a.textFields[1].text ?: @"" error:&error])
            [self alert:@"Не удалось сохранить" message:error.localizedDescription ?: @"Проверь свободное место."];
        [self refresh];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)confirmRemove:(NSDictionary *)track {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Удалить локальную копию?" message:@"Исходный файл в приложении Файлы не изменится." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Удалить" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *aa){
        if ([self.currentID isEqual:track[@"id"]]) { [self.audio stop]; self.audio = nil; self.currentID = nil; }
        NSError *error = nil; if (![self.store removeTrack:track error:&error]) [self alert:@"Не удалось удалить" message:error.localizedDescription ?: @"Попробуй ещё раз."];
        [self refresh];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)importFiles {
    if (self.importing || self.exporting || !self.store) return;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeAudio] asCopy:YES];
    picker.allowsMultipleSelection = YES; picker.delegate = self; self.exporting = NO;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)exportCurrent { NSDictionary *t=[self currentTrack]; if (t) [self exportTrack:t]; }
- (void)exportTrack:(NSDictionary *)track {
    if (self.exporting || self.importing) return;
    NSURL *source = [self.store fileURLForTrack:track];
    if (!source) { [self alert:@"Файл недоступен" message:@"Импортируй его заново."]; return; }
    // Export only the bytes the user imported. Use a disposable staging directory
    // so the saved copy has its original filename rather than the internal UUID.
    NSString *original = [track[@"original"] isKindOfClass:NSString.class] ? [track[@"original"] lastPathComponent] : source.lastPathComponent;
    if (!original.length || [original isEqual:@"."] || [original isEqual:@".."]) original = source.lastPathComponent;
    NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSURL *file = [dir URLByAppendingPathComponent:original];
    self.exporting = YES; self.importButton.enabled = NO; self.exportButton.enabled = NO;
    self.status.text = @"Готовлю файл…"; [self.spinner startAnimating];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSError *error = nil; NSFileManager *fm = [NSFileManager defaultManager];
        BOOL ok = [fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:&error] &&
                  [fm copyItemAtURL:source toURL:file error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.spinner stopAnimating];
            if (!ok || !self.view.window || self.presentedViewController) {
                [fm removeItemAtURL:dir error:nil]; self.exporting = NO;
                self.importButton.enabled = self.store != nil; [self refresh];
                if (!ok) [self alert:@"Не удалось экспортировать" message:error.localizedDescription ?: @"Проверь свободное место."];
                return;
            }
            self.exportDirectory = dir;
            UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[file] asCopy:YES];
            picker.delegate = self; [self presentViewController:picker animated:YES completion:nil];
        });
    });
}
- (void)clearExport {
    if (self.exportDirectory) [[NSFileManager defaultManager] removeItemAtURL:self.exportDirectory error:nil];
    self.exportDirectory = nil; self.exporting = NO;
    self.importButton.enabled = self.store != nil && !self.importing;
    self.exportButton.enabled = [self currentTrack] != nil;
    if (!self.importing && self.store) self.status.text = [NSString stringWithFormat:@"Локальная медиатека · %lu",(unsigned long)self.rows.count];
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller { [self clearExport]; }
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (self.exporting) { [self clearExport]; return; }
    self.importing = YES; self.importButton.enabled = NO; self.status.text = @"Импортирую файлы…"; [self.spinner startAnimating];
    YMCLocalMediaStore *store = self.store;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSUInteger added = 0; NSMutableArray *errors = [NSMutableArray array];
        for (NSURL *url in urls) {
            @autoreleasepool {
                NSError *e = nil;
                if ([store importFile:url error:&e]) added++;
                else if (errors.count < 3) [errors addObject:[NSString stringWithFormat:@"%@: %@",url.lastPathComponent,e.localizedDescription ?: @"не получилось"]];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.importing = NO; self.importButton.enabled = YES; [self.spinner stopAnimating]; [self refresh];
            if (errors.count) [self alert:[NSString stringWithFormat:@"Добавлено: %lu",(unsigned long)added] message:[errors componentsJoinedByString:@"\n"]];
        });
    });
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.tick) {
        __weak typeof(self) weakSelf = self;
        self.tick = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(__unused NSTimer *t){[weakSelf updatePlaybackUI];}];
    }
}
- (void)appBackground:(NSNotification *)notification { [self.audio pause]; [self updatePlaybackUI]; }
- (void)interrupted:(NSNotification *)notification {
    if ([notification.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeBegan) {
        [self.audio pause]; [self updatePlaybackUI];
    }
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isBeingDismissed || self.presentingViewController == nil) { [self.audio pause]; [self.tick invalidate]; self.tick = nil; }
}

- (void)close {
    [self.audio pause]; [self.tick invalidate]; self.tick = nil;
    UIWindow *previous = self.previousKeyWindow;
    [self dismissViewControllerAnimated:YES completion:^{[previous makeKeyWindow];}];
}
- (void)dealloc {
    [self.tick invalidate]; [self.audio stop]; [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_exportDirectory) [[NSFileManager defaultManager] removeItemAtURL:_exportDirectory error:nil];
}
@end

void YMCShowLocalPlayer(UIViewController *presenter) {
    if (!presenter || presenter.presentedViewController) return;
    YMCLocalPlayerVC *vc = [YMCLocalPlayerVC new]; vc.modalPresentationStyle = UIModalPresentationFullScreen;
    UIWindow *window = presenter.view.window;
    for (UIWindow *w in window.windowScene.windows) if (w.isKeyWindow && w != window) { vc.previousKeyWindow = w; break; }
    [window makeKeyWindow];
    [presenter presentViewController:vc animated:YES completion:nil];
}
