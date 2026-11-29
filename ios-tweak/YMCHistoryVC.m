#import <UIKit/UIKit.h>
#import "YMCHistory.h"
#import "YMCTheme.h"

#pragma mark - строка списка

static NSCache *CoverCache(void) { static NSCache *c; static dispatch_once_t o; dispatch_once(&o, ^{ c = [NSCache new]; c.countLimit = 300; }); return c; }

static NSURL *CoverURL(NSString *c) {
    if (!c.length) return nil;
    NSString *s = [c stringByReplacingOccurrencesOfString:@"%%" withString:@"200x200"];
    if (![s hasPrefix:@"http"]) s = [@"https://" stringByAppendingString:s];
    return [NSURL URLWithString:s];
}

@interface YMCHistoryCell : UITableViewCell
@property (nonatomic, strong) UIImageView *cover;
@property (nonatomic, strong) UILabel *titleL, *artistL, *timeL;
@property (nonatomic, strong) M3Chip *chip;
@property (nonatomic, copy) NSString *coverKey;
- (void)configure:(NSDictionary *)e;
@end

@implementation YMCHistoryCell
- (instancetype)initWithStyle:(UITableViewCellStyle)st reuseIdentifier:(NSString *)rid {
    if ((self = [super initWithStyle:st reuseIdentifier:rid])) {
        self.backgroundColor = UIColor.clearColor;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _cover = [UIImageView new]; _cover.layer.cornerRadius = 12; _cover.clipsToBounds = YES;
        _cover.backgroundColor = M3(@"surfaceContainerHighest"); _cover.contentMode = UIViewContentModeScaleAspectFill;
        _titleL = [UILabel new]; _titleL.font = M3Font(@"bodyLarge"); _titleL.textColor = M3(@"onSurface");
        _artistL = [UILabel new]; _artistL.font = M3Font(@"bodyMedium"); _artistL.textColor = M3(@"onSurfaceVariant");
        _timeL = [UILabel new]; _timeL.font = M3Font(@"labelSmall"); _timeL.textColor = M3(@"onSurfaceVariant"); _timeL.textAlignment = NSTextAlignmentRight;
        _chip = [M3Chip chip:@"" style:M3ChipNeutral];
        for (UIView *v in @[_cover, _titleL, _artistL, _timeL, _chip]) [self.contentView addSubview:v];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
    self.cover.frame = CGRectMake(16, (h - 52) / 2, 52, 52);
    CGSize cs = [self.chip sizeThatFits:CGSizeZero];
    CGFloat rx = w - 16 - cs.width;
    self.chip.frame = CGRectMake(rx, h / 2 - 22, cs.width, cs.height);
    self.timeL.frame = CGRectMake(w - 16 - 80, h / 2 + 6, 80, 16);
    CGFloat tx = 84, tw = rx - tx - 8;
    self.titleL.frame = CGRectMake(tx, h / 2 - 22, tw, 22);
    self.artistL.frame = CGRectMake(tx, h / 2 + 2, tw, 20);
}
- (void)configure:(NSDictionary *)e {
    NSString *t = e[@"t"]; NSString *a = e[@"a"];
    self.titleL.text = t.length ? t : [NSString stringWithFormat:@"Трек %@", e[@"id"]];
    self.artistL.text = a.length ? a : @" ";
    NSDate *d = [NSDate dateWithTimeIntervalSince1970:[e[@"ts"] doubleValue]];
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = [[NSCalendar currentCalendar] isDateInToday:d] ? @"HH:mm" : @"dd.MM HH:mm";
    self.timeL.text = [f stringFromDate:d];
    switch ([e[@"s"] integerValue]) {
        case YMCStatusReplaced: self.chip.style = M3ChipGood; self.chip.text = @"заменён"; break;
        case YMCStatusError: self.chip.style = M3ChipError; self.chip.text = @"ошибка"; break;
        default: self.chip.style = M3ChipNeutral; self.chip.text = @"без замены";
    }
    [self setNeedsLayout];
    NSURL *u = CoverURL(e[@"c"]);
    self.coverKey = u.absoluteString;
    self.cover.image = u ? [CoverCache() objectForKey:u.absoluteString] : nil;
    if (u && !self.cover.image) {
        NSString *key = u.absoluteString;
        __weak YMCHistoryCell *w = self;
        [[[NSURLSession sharedSession] dataTaskWithURL:u completionHandler:^(NSData *data, NSURLResponse *r, NSError *err) {
            UIImage *img = data.length ? [UIImage imageWithData:data] : nil;
            if (!img) return;
            [CoverCache() setObject:img forKey:key];
            dispatch_async(dispatch_get_main_queue(), ^{ if ([w.coverKey isEqualToString:key]) w.cover.image = img; });
        }] resume];
    }
}
@end

#pragma mark - экран

@interface YMCHistoryVC : UIViewController <UITableViewDataSource, UITableViewDelegate>
@end

@implementation YMCHistoryVC {
    UIView *_bar;
    UIButton *_back, *_clear;
    UILabel *_barTitle, *_barSub;
    UITableView *_table;
    UIView *_header, *_card, *_progTrack, *_progFill;
    UILabel *_big, *_bigSub;
    UILabel *_sv[4], *_sl[4];
    UIScrollView *_chipScroll;
    NSArray<M3Chip *> *_chips;
    NSInteger _filter;
    NSArray<NSDictionary *> *_shown;
    CGFloat _ratio;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = M3(@"surface");

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.backgroundColor = UIColor.clearColor; _table.dataSource = self; _table.delegate = self;
    _table.rowHeight = 76; _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self.view addSubview:_table];

    _header = [UIView new];
    _card = [UIView new]; _card.backgroundColor = M3(@"surfaceContainerHigh"); _card.layer.cornerRadius = 24;
    _big = [UILabel new]; _big.font = M3Font(@"displaySmall"); _big.textColor = M3(@"onSurface");
    _bigSub = [UILabel new]; _bigSub.font = M3Font(@"bodyMedium"); _bigSub.textColor = M3(@"onSurfaceVariant");
    _progTrack = [UIView new]; _progTrack.backgroundColor = M3(@"surfaceContainerHighest"); _progTrack.layer.cornerRadius = 4;
    _progFill = [UIView new]; _progFill.backgroundColor = M3(@"primary"); _progFill.layer.cornerRadius = 4;
    [_progTrack addSubview:_progFill];
    for (UIView *v in @[_big, _bigSub, _progTrack]) [_card addSubview:v];
    NSArray *names = @[@"Всего", @"Без замены", @"Ошибок", @"Сегодня"];
    for (int i = 0; i < 4; i++) {
        _sv[i] = [UILabel new]; _sv[i].font = M3Font(@"titleMedium"); _sv[i].textColor = M3(@"onSurface");
        _sl[i] = [UILabel new]; _sl[i].font = M3Font(@"labelSmall"); _sl[i].textColor = M3(@"onSurfaceVariant"); _sl[i].text = names[i];
        [_card addSubview:_sv[i]]; [_card addSubview:_sl[i]];
    }
    [_header addSubview:_card];

    _chipScroll = [UIScrollView new]; _chipScroll.showsHorizontalScrollIndicator = NO;
    NSMutableArray *chips = [NSMutableArray array];
    NSArray *titles = @[@"все", @"заменённые", @"без замены", @"ошибки"];
    for (NSUInteger i = 0; i < titles.count; i++) {
        M3Chip *c = [M3Chip chip:titles[i] style:i == 0 ? M3ChipFilterSelected : M3ChipFilter];
        c.tag = (NSInteger)i;
        [c addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(chipTapped:)]];
        [_chipScroll addSubview:c]; [chips addObject:c];
    }
    _chips = chips;
    [_header addSubview:_chipScroll];
    _table.tableHeaderView = _header;

    // верхняя панель
    _bar = [UIView new]; _bar.backgroundColor = M3(@"surface");
    _back = [UIButton buttonWithType:UIButtonTypeCustom];
    [_back setImage:[UIImage systemImageNamed:@"chevron.left" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightMedium]] forState:UIControlStateNormal];
    _back.tintColor = M3(@"onSurface");
    [_back addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    _clear = [UIButton buttonWithType:UIButtonTypeCustom];
    [_clear setImage:[UIImage systemImageNamed:@"trash" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightRegular]] forState:UIControlStateNormal];
    _clear.tintColor = M3(@"onSurfaceVariant");
    [_clear addTarget:self action:@selector(clearTapped) forControlEvents:UIControlEventTouchUpInside];
    _barTitle = [UILabel new]; _barTitle.text = @"История"; _barTitle.font = M3Font(@"titleLarge"); _barTitle.textColor = M3(@"onSurface");
    _barSub = [UILabel new]; _barSub.text = @"by t.me/censuregram"; _barSub.font = M3Font(@"labelSmall"); _barSub.textColor = M3(@"primary");
    for (UIView *v in @[_back, _barTitle, _barSub, _clear]) [_bar addSubview:v];
    [self.view addSubview:_bar];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:YMCHistoryChanged object:nil];
    [self reload];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets si = self.view.safeAreaInsets;
    CGFloat w = self.view.bounds.size.width;
    CGFloat barH = si.top + 64;
    _bar.frame = CGRectMake(0, 0, w, barH);
    _back.frame = CGRectMake(4, si.top + 8, 48, 48);
    _clear.frame = CGRectMake(w - 52, si.top + 8, 48, 48);
    _barTitle.frame = CGRectMake(60, si.top + 12, w - 120, 28);
    _barSub.frame = CGRectMake(60, si.top + 40, w - 120, 14);
    _table.frame = CGRectMake(0, barH, w, self.view.bounds.size.height - barH);
    _table.contentInset = UIEdgeInsetsMake(0, 0, si.bottom, 0);

    // шапка таблицы: карточка статистики и чипы
    CGFloat cardW = w - 32, cardH = 168;
    _card.frame = CGRectMake(16, 8, cardW, cardH);
    _big.frame = CGRectMake(20, 14, cardW - 40, 44);
    _bigSub.frame = CGRectMake(20, 58, cardW - 40, 20);
    _progTrack.frame = CGRectMake(20, 88, cardW - 40, 8);
    _progFill.frame = CGRectMake(0, 0, MAX(8, (cardW - 40) * _ratio), 8);
    CGFloat colW = (cardW - 40) / 4;
    for (int i = 0; i < 4; i++) {
        _sv[i].frame = CGRectMake(20 + colW * i, 112, colW, 24);
        _sl[i].frame = CGRectMake(20 + colW * i, 138, colW, 16);
    }
    CGFloat x = 16;
    for (M3Chip *c in _chips) {
        CGSize s = [c sizeThatFits:CGSizeZero];
        c.frame = CGRectMake(x, 8, s.width, s.height);
        x += s.width + 8;
    }
    _chipScroll.frame = CGRectMake(0, 8 + cardH + 8, w, 48);
    _chipScroll.contentSize = CGSizeMake(x + 8, 48);
    CGFloat hh = 8 + cardH + 8 + 48 + 8;
    if (_header.frame.size.height != hh || _header.frame.size.width != w) {
        _header.frame = CGRectMake(0, 0, w, hh);
        _table.tableHeaderView = _header;
    }
}

- (void)closeTapped { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)clearTapped {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Очистить историю?" message:@"Записи и счётчики будут удалены с этого телефона." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Очистить" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { YMCHistoryClear(); }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)chipTapped:(UITapGestureRecognizer *)g {
    _filter = g.view.tag;
    UIImpactFeedbackGenerator *h = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [h impactOccurred];
    [self reload];
}

- (void)reload {
    NSArray *all = YMCHistoryEntries();
    NSUInteger rep = 0, none = 0, err = 0, today = 0;
    NSCalendar *cal = [NSCalendar currentCalendar];
    for (NSDictionary *e in all) {
        NSInteger s = [e[@"s"] integerValue];
        if (s == YMCStatusReplaced) {
            rep++;
            if ([cal isDateInToday:[NSDate dateWithTimeIntervalSince1970:[e[@"ts"] doubleValue]]]) today++;
        } else if (s == YMCStatusError) err++;
        else none++;
    }
    NSUInteger total = all.count;
    _ratio = total ? (CGFloat)rep / (CGFloat)total : 0;
    _big.text = [NSString stringWithFormat:@"%lu%%", (unsigned long)(total ? rep * 100 / total : 0)];
    _bigSub.text = [NSString stringWithFormat:@"заменено %lu из %lu треков", (unsigned long)rep, (unsigned long)total];
    NSArray *vals = @[@(total), @(none), @(err), @(today)];
    for (int i = 0; i < 4; i++) _sv[i].text = [vals[i] stringValue];
    for (NSUInteger i = 0; i < _chips.count; i++) _chips[i].style = ((NSInteger)i == _filter) ? M3ChipFilterSelected : M3ChipFilter;
    if (_filter == 0) _shown = all;
    else {
        NSInteger want = _filter == 1 ? YMCStatusReplaced : (_filter == 2 ? YMCStatusNone : YMCStatusError);
        NSMutableArray *f = [NSMutableArray array];
        for (NSDictionary *e in all) if ([e[@"s"] integerValue] == want) [f addObject:e];
        _shown = f;
    }
    [self.view setNeedsLayout];
    [_table reloadData];
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _shown.count ?: 1; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_shown.count) {
        UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"empty"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"empty"];
        c.backgroundColor = UIColor.clearColor; c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"Пока пусто. Включите трек в приложении, и он появится здесь.";
        c.textLabel.numberOfLines = 0;
        c.textLabel.textColor = M3(@"onSurfaceVariant"); c.textLabel.font = M3Font(@"bodyMedium"); c.textLabel.textAlignment = NSTextAlignmentCenter;
        return c;
    }
    YMCHistoryCell *c = [t dequeueReusableCellWithIdentifier:@"h"] ?: [[YMCHistoryCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"h"];
    [c configure:_shown[ip.row]];
    return c;
}
@end

void YMCShowHistory(UIViewController *presenter) {
    YMCHistoryVC *vc = [YMCHistoryVC new];
    vc.modalPresentationStyle = UIModalPresentationFullScreen;
    [presenter presentViewController:vc animated:YES completion:nil];
}
