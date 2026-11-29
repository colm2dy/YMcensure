#import <UIKit/UIKit.h>
#import "YMCHistory.h"

#pragma mark - ячейка

static NSCache *CoverCache(void) { static NSCache *c; static dispatch_once_t o; dispatch_once(&o, ^{ c = [NSCache new]; c.countLimit = 300; }); return c; }

static NSURL *CoverURL(NSString *c) {
    if (!c.length) return nil;
    NSString *s = [c stringByReplacingOccurrencesOfString:@"%%" withString:@"100x100"];
    if (![s hasPrefix:@"http"]) s = [@"https://" stringByAppendingString:s];
    return [NSURL URLWithString:s];
}

@interface YMCHistoryCell : UITableViewCell
@property (nonatomic, strong) UIImageView *cover;
@property (nonatomic, strong) UILabel *titleL, *artistL, *timeL, *pill;
@property (nonatomic, copy) NSString *coverKey;
- (void)configure:(NSDictionary *)e;
@end

@implementation YMCHistoryCell
- (instancetype)initWithStyle:(UITableViewCellStyle)st reuseIdentifier:(NSString *)rid {
    if ((self = [super initWithStyle:st reuseIdentifier:rid])) {
        self.backgroundColor = UIColor.clearColor;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _cover = [UIImageView new]; _cover.layer.cornerRadius = 7; _cover.clipsToBounds = YES;
        _cover.backgroundColor = [UIColor colorWithWhite:0.2 alpha:1]; _cover.contentMode = UIViewContentModeScaleAspectFill;
        _titleL = [UILabel new]; _titleL.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]; _titleL.textColor = UIColor.whiteColor;
        _artistL = [UILabel new]; _artistL.font = [UIFont systemFontOfSize:12]; _artistL.textColor = [UIColor colorWithWhite:1 alpha:0.55];
        _timeL = [UILabel new]; _timeL.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightRegular]; _timeL.textColor = [UIColor colorWithWhite:1 alpha:0.55];
        _timeL.textAlignment = NSTextAlignmentRight;
        _pill = [UILabel new]; _pill.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold]; _pill.textAlignment = NSTextAlignmentCenter;
        _pill.layer.cornerRadius = 9; _pill.clipsToBounds = YES;
        for (UIView *v in @[_cover, _titleL, _artistL, _timeL, _pill]) [self.contentView addSubview:v];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width, h = self.contentView.bounds.size.height;
    self.cover.frame = CGRectMake(16, (h - 44) / 2, 44, 44);
    CGFloat pw = 84, rx = w - 16 - pw;
    self.pill.frame = CGRectMake(rx, 14, pw, 20);
    self.timeL.frame = CGRectMake(rx, 36, pw, 16);
    CGFloat tx = 72;
    self.titleL.frame = CGRectMake(tx, 12, rx - tx - 8, 20);
    self.artistL.frame = CGRectMake(tx, 33, rx - tx - 8, 16);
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
        case YMCStatusReplaced: self.pill.text = @"заменён"; self.pill.backgroundColor = UIColor.systemGreenColor; self.pill.textColor = UIColor.whiteColor; break;
        case YMCStatusError: self.pill.text = @"ошибка"; self.pill.backgroundColor = UIColor.systemRedColor; self.pill.textColor = UIColor.whiteColor; break;
        default: self.pill.text = @"без замены"; self.pill.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14]; self.pill.textColor = [UIColor colorWithWhite:1 alpha:0.7];
    }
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
    UILabel *_title, *_sub, *_stats;
    UIButton *_close, *_clear;
    UISegmentedControl *_seg;
    UITableView *_table;
    NSArray<NSDictionary *> *_shown;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor colorWithWhite:0.06 alpha:1];
    _title = [UILabel new]; _title.text = @"история"; _title.font = [UIFont systemFontOfSize:26 weight:UIFontWeightHeavy]; _title.textColor = UIColor.whiteColor;
    _sub = [UILabel new]; _sub.text = @"треки, которые играли в Яндекс Музыке · by t.me/censuregram"; _sub.font = [UIFont systemFontOfSize:11];
    _sub.textColor = [UIColor colorWithWhite:1 alpha:0.5];
    _stats = [UILabel new]; _stats.numberOfLines = 2; _stats.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium]; _stats.textColor = [UIColor colorWithWhite:1 alpha:0.85];
    _close = [UIButton buttonWithType:UIButtonTypeSystem]; [_close setTitle:@"Закрыть" forState:UIControlStateNormal];
    [_close addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    _clear = [UIButton buttonWithType:UIButtonTypeSystem]; [_clear setTitle:@"Очистить" forState:UIControlStateNormal];
    [_clear setTitleColor:UIColor.systemRedColor forState:UIControlStateNormal];
    [_clear addTarget:self action:@selector(clearTapped) forControlEvents:UIControlEventTouchUpInside];
    _seg = [[UISegmentedControl alloc] initWithItems:@[@"все", @"заменённые", @"без замены", @"ошибки"]];
    _seg.selectedSegmentIndex = 0;
    [_seg addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.backgroundColor = UIColor.clearColor; _table.dataSource = self; _table.delegate = self; _table.rowHeight = 64;
    _table.separatorColor = [UIColor colorWithWhite:1 alpha:0.08];
    for (UIView *v in @[_title, _sub, _stats, _close, _clear, _seg, _table]) [self.view addSubview:v];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:YMCHistoryChanged object:nil];
    [self reload];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets si = self.view.safeAreaInsets;
    CGFloat w = self.view.bounds.size.width, y = si.top + 10;
    _close.frame = CGRectMake(w - 96, y, 84, 32);
    _clear.frame = CGRectMake(w - 96, y + 30, 84, 28);
    _title.frame = CGRectMake(16, y, w - 120, 32);
    _sub.frame = CGRectMake(16, y + 32, w - 120, 16);
    _seg.frame = CGRectMake(16, y + 66, w - 32, 32);
    _stats.frame = CGRectMake(16, y + 106, w - 32, 36);
    CGFloat ty = y + 148;
    _table.frame = CGRectMake(0, ty, w, self.view.bounds.size.height - ty);
}

- (void)closeTapped { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)clearTapped {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Очистить историю?" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Очистить" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { YMCHistoryClear(); }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)reload {
    NSArray *all = YMCHistoryEntries();
    NSUInteger rep = 0, none = 0, err = 0, today = 0;
    NSCalendar *cal = [NSCalendar currentCalendar];
    for (NSDictionary *e in all) {
        switch ([e[@"s"] integerValue]) { case YMCStatusReplaced: rep++; break; case YMCStatusError: err++; break; default: none++; }
        if ([e[@"s"] integerValue] == YMCStatusReplaced && [cal isDateInToday:[NSDate dateWithTimeIntervalSince1970:[e[@"ts"] doubleValue]]]) today++;
    }
    NSUInteger total = all.count;
    _stats.text = [NSString stringWithFormat:@"всего %lu · заменено %lu (%lu%%) · без замены %lu · ошибок %lu\nзаменено сегодня: %lu",
                   (unsigned long)total, (unsigned long)rep, (unsigned long)(total ? rep * 100 / total : 0),
                   (unsigned long)none, (unsigned long)err, (unsigned long)today];
    NSInteger sel = _seg.selectedSegmentIndex;
    if (sel == 0) _shown = all;
    else {
        NSInteger want = sel == 1 ? YMCStatusReplaced : (sel == 2 ? YMCStatusNone : YMCStatusError);
        NSMutableArray *f = [NSMutableArray array];
        for (NSDictionary *e in all) if ([e[@"s"] integerValue] == want) [f addObject:e];
        _shown = f;
    }
    [_table reloadData];
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return _shown.count ?: 1;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_shown.count) {
        UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"empty"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"empty"];
        c.backgroundColor = UIColor.clearColor; c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"Пока пусто: включите трек в приложении"; c.textLabel.textColor = [UIColor colorWithWhite:1 alpha:0.5];
        c.textLabel.font = [UIFont systemFontOfSize:14]; c.textLabel.textAlignment = NSTextAlignmentCenter;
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
