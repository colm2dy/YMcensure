#import "YMCTheme.h"

static UIColor *H(uint32_t h) {
    return [UIColor colorWithRed:((h >> 16) & 255) / 255.0 green:((h >> 8) & 255) / 255.0 blue:(h & 255) / 255.0 alpha:1];
}

UIColor *M3(NSString *role) {
    static NSDictionary *dark, *light; static NSMutableDictionary *cache; static dispatch_once_t o;
    dispatch_once(&o, ^{
        cache = [NSMutableDictionary dictionary];
        dark = @{
            @"surface": H(0x15130B), @"surfaceContainerLow": H(0x1E1B13), @"surfaceContainer": H(0x221F17),
            @"surfaceContainerHigh": H(0x2D2A21), @"surfaceContainerHighest": H(0x38342C),
            @"onSurface": H(0xE9E2D4), @"onSurfaceVariant": H(0xCDC6B4), @"outline": H(0x969080), @"outlineVariant": H(0x4B4739),
            @"primary": H(0xE9C349), @"onPrimary": H(0x3C2F00), @"primaryContainer": H(0x574500), @"onPrimaryContainer": H(0xFFE088),
            @"secondaryContainer": H(0x4D4632), @"onSecondaryContainer": H(0xEBE1BF),
            @"good": H(0xA6D28E), @"goodContainer": H(0x23441A), @"onGoodContainer": H(0xC2EFA8),
            @"warn": H(0xFFB77A), @"warnContainer": H(0x5C3A00), @"onWarnContainer": H(0xFFDDB5),
            @"error": H(0xFFB4AB), @"errorContainer": H(0x93000A), @"onErrorContainer": H(0xFFDAD6),
        };
        light = @{
            @"surface": H(0xFFF8EE), @"surfaceContainerLow": H(0xFAF3E5), @"surfaceContainer": H(0xF4EDDF),
            @"surfaceContainerHigh": H(0xEEE7D9), @"surfaceContainerHighest": H(0xE8E1D4),
            @"onSurface": H(0x1E1B13), @"onSurfaceVariant": H(0x4B4739), @"outline": H(0x7C7767), @"outlineVariant": H(0xCDC6B4),
            @"primary": H(0x6D5E00), @"onPrimary": H(0xFFFFFF), @"primaryContainer": H(0xF9E076), @"onPrimaryContainer": H(0x211B00),
            @"secondaryContainer": H(0xEFE2BB), @"onSecondaryContainer": H(0x211B00),
            @"good": H(0x3A6A27), @"goodContainer": H(0xC2EFA8), @"onGoodContainer": H(0x042100),
            @"warn": H(0x8B4F00), @"warnContainer": H(0xFFDDB5), @"onWarnContainer": H(0x2D1600),
            @"error": H(0xBA1A1A), @"errorContainer": H(0xFFDAD6), @"onErrorContainer": H(0x410002),
        };
    });
    @synchronized (cache) {
        UIColor *c = cache[role];
        if (!c) {
            UIColor *d = dark[role], *l = light[role];
            if (!d || !l) return UIColor.magentaColor;
            c = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
                return tc.userInterfaceStyle == UIUserInterfaceStyleLight ? l : d;
            }];
            cache[role] = c;
        }
        return c;
    }
}

UIFont *M3Font(NSString *style) {
    static NSDictionary *map; static dispatch_once_t o;
    dispatch_once(&o, ^{
        map = @{
            @"displaySmall": @[@36, @(UIFontWeightRegular)], @"headlineMedium": @[@28, @(UIFontWeightRegular)],
            @"headlineSmall": @[@24, @(UIFontWeightMedium)], @"titleLarge": @[@22, @(UIFontWeightRegular)],
            @"titleMedium": @[@16, @(UIFontWeightMedium)], @"titleSmall": @[@14, @(UIFontWeightMedium)],
            @"bodyLarge": @[@16, @(UIFontWeightRegular)], @"bodyMedium": @[@14, @(UIFontWeightRegular)], @"bodySmall": @[@12, @(UIFontWeightRegular)],
            @"labelLarge": @[@14, @(UIFontWeightMedium)], @"labelMedium": @[@12, @(UIFontWeightMedium)], @"labelSmall": @[@11, @(UIFontWeightMedium)],
        };
    });
    NSArray *a = map[style] ?: map[@"bodyMedium"];
    return [UIFont systemFontOfSize:[a[0] doubleValue] weight:[a[1] doubleValue]];
}

void M3Elevate(UIView *v, NSInteger level) {
    v.layer.shadowColor = UIColor.blackColor.CGColor;
    v.layer.shadowOpacity = level ? 0.32 : 0;
    v.layer.shadowRadius = level * 1.6 + 1;
    v.layer.shadowOffset = CGSizeMake(0, level);
    v.layer.masksToBounds = NO;
}

static void Haptic(void) {
    UIImpactFeedbackGenerator *g = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [g impactOccurred];
}

#pragma mark - жидкое стекло

@interface M3GlassHost : UIVisualEffectView
@property (nonatomic, strong) UIView *tintView;
@property (nonatomic, strong) CAGradientLayer *sheen;
@property (nonatomic) BOOL capsule;   // радиус = половине высоты, всегда, на любой размер — настоящая капсула, а не скруглённый прямоугольник
@end
@implementation M3GlassHost
- (void)layoutSubviews {
    [super layoutSubviews];
    self.tintView.frame = self.bounds;
    self.sheen.frame = self.bounds;
    if (self.capsule) {
        CGFloat r = self.bounds.size.height / 2.0;
        self.layer.cornerRadius = r;
        self.sheen.cornerRadius = r;
    }
}
@end

static UIVisualEffectView *GlassBase(CGFloat r, BOOL capsule) {
    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]; // следует теме вью
    M3GlassHost *glass = [[M3GlassHost alloc] initWithEffect:blur];
    glass.capsule = capsule;
    glass.layer.cornerRadius = r;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.clipsToBounds = YES;
    glass.layer.borderWidth = 1;
    glass.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.4].CGColor;

    // блик: высветление сверху, как на выпуклой линзе стекла — заметно даже в покое, не только при касании
    CAGradientLayer *sheen = [CAGradientLayer layer];
    sheen.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.32].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.0].CGColor];
    sheen.locations = @[@0, @0.6];
    sheen.startPoint = CGPointMake(0.5, 0); sheen.endPoint = CGPointMake(0.5, 1);
    sheen.cornerRadius = r;
    [glass.contentView.layer addSublayer:sheen];
    glass.sheen = sheen;

    UIView *tint = [UIView new];
    tint.backgroundColor = UIColor.clearColor;
    tint.userInteractionEnabled = NO;
    [glass.contentView addSubview:tint];
    glass.tintView = tint;
    return glass;
}

UIVisualEffectView *M3GlassPanel(CGFloat r) { return GlassBase(r, NO); }
UIVisualEffectView *M3GlassCapsule(void) { return GlassBase(999, YES); }   // плашка, дорожка ползунка и т.п.

void M3GlassTint(UIVisualEffectView *glass, UIColor *color, CGFloat alpha) {
    if (![glass isKindOfClass:[M3GlassHost class]]) return;
    M3GlassHost *h = (M3GlassHost *)glass;
    [UIView animateWithDuration:0.3 animations:^{ h.tintView.backgroundColor = color; h.tintView.alpha = alpha; }];
}

#pragma mark - стеклянный ползунок

@implementation M3GlassSlider {
    UIVisualEffectView *_track;
    UIView *_fill;
    UIView *_thumb, *_thumbBody;
    UIView *_lens;             // бугорок стекла, который «выгибает» дорожку под пальцем — приём slide/flip
    CAGradientLayer *_lensGlow;
    CAGradientLayer *_thumbGloss;
    UILabel *_label;
    CAGradientLayer *_fillGradient;
    NSInteger _lastNotchIdx;
    BOOL _primed;
    UIPanGestureRecognizer *_panGR;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    // баг из жизни: внутри UIScrollView наш палец спорил с её собственным жестом пролистывания,
    // значение прыгало рывками во время протяжки — требуем, чтобы скролл уступал нам
    UIView *v = self.superview;
    while (v && ![v isKindOfClass:[UIScrollView class]]) v = v.superview;
    if ([v isKindOfClass:[UIScrollView class]]) {
        [((UIScrollView *)v).panGestureRecognizer requireGestureRecognizerToFail:_panGR];
    }
}

- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        _minimumValue = 0; _maximumValue = 1; _value = 0;
        _track = M3GlassCapsule();
        _track.userInteractionEnabled = NO;
        [self addSubview:_track];
        _fillGradient = [CAGradientLayer layer];
        _fillGradient.colors = @[(id)M3(@"primary").CGColor, (id)M3(@"onPrimaryContainer").CGColor];
        _fillGradient.startPoint = CGPointMake(0, 0.5); _fillGradient.endPoint = CGPointMake(1, 0.5);
        _fill = [UIView new];
        _fill.layer.cornerCurve = kCACornerCurveContinuous;
        _fill.clipsToBounds = YES;
        [_fill.layer addSublayer:_fillGradient];
        [self addSubview:_fill];

        // линза: мягкое свечение, бегущее под пальцем по дорожке — как будто стекло вспучивается
        _lens = [UIView new]; _lens.alpha = 0; _lens.userInteractionEnabled = NO; _lens.clipsToBounds = YES;
        _lensGlow = [CAGradientLayer layer];
        _lensGlow.type = kCAGradientLayerRadial;
        _lensGlow.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.7].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
        _lensGlow.startPoint = CGPointMake(0.5, 0.5); _lensGlow.endPoint = CGPointMake(1, 1);
        [_lens.layer addSublayer:_lensGlow];
        [self addSubview:_lens];

        // бегунок: заметный стеклянный шарик в цвете акцента, а не плоский белый кружок — видно и без протяжки.
        // Тень и обрезка круга — на разных вью: один слой не может одновременно и клипать сублеи, и ронять незаклипанную тень.
        _thumb = [UIView new];                 // внешний: только цветное свечение-тень, без clipping
        _thumb.layer.shadowColor = M3(@"primary").CGColor;
        _thumb.layer.shadowOpacity = 0.8; _thumb.layer.shadowRadius = 8; _thumb.layer.shadowOffset = CGSizeMake(0, 2);
        _thumbBody = [UIView new];             // внутренний: сам стеклянный шарик, обрезанный по кругу
        _thumbBody.layer.cornerCurve = kCACornerCurveContinuous;
        _thumbBody.clipsToBounds = YES;
        _thumbGloss = [CAGradientLayer layer];
        _thumbGloss.type = kCAGradientLayerRadial;
        _thumbGloss.colors = @[(id)UIColor.whiteColor.CGColor, (id)M3(@"primary").CGColor, (id)M3(@"onPrimaryContainer").CGColor];
        _thumbGloss.locations = @[@0, @0.55, @1];
        _thumbGloss.startPoint = CGPointMake(0.28, 0.22); _thumbGloss.endPoint = CGPointMake(1, 1);
        [_thumbBody.layer addSublayer:_thumbGloss];
        _thumbBody.layer.borderWidth = 1.25; _thumbBody.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.95].CGColor;
        [_thumb addSubview:_thumbBody];
        [self addSubview:_thumb];
        _label = [UILabel new];
        _label.font = M3Font(@"labelLarge"); _label.textColor = M3(@"onSurface");
        _label.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_label];
        _panGR = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)];
        [self addGestureRecognizer:_panGR];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tap:)];
        [self addGestureRecognizer:tap];
    }
    return self;
}

- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 56); }

- (CGFloat)ratio { return _maximumValue > _minimumValue ? (self.value - _minimumValue) / (_maximumValue - _minimumValue) : 0; }

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, trackH = 36, ty = self.bounds.size.height - trackH;
    _track.frame = CGRectMake(0, ty, w, trackH);
    CGFloat r = [self ratio];
    CGFloat fw = MAX(trackH, r * w);
    _fill.frame = CGRectMake(0, ty, fw, trackH);
    _fill.layer.cornerRadius = trackH / 2.0;
    _fillGradient.frame = _fill.bounds;
    CGFloat thumbSize = 32;
    CGFloat tx = MIN(MAX(fw - thumbSize / 2.0, 2), w - thumbSize);
    _thumb.frame = CGRectMake(tx, ty + (trackH - thumbSize) / 2.0, thumbSize, thumbSize);
    _thumbBody.frame = _thumb.bounds;
    _thumbBody.layer.cornerRadius = thumbSize / 2.0;
    _thumbGloss.frame = _thumbBody.bounds;
    _thumbGloss.cornerRadius = thumbSize / 2.0;
    CGFloat lensW = 72, lensH = trackH + 14;
    _lens.frame = CGRectMake(CGRectGetMidX(_thumb.frame) - lensW / 2.0, CGRectGetMidY(_thumb.frame) - lensH / 2.0, lensW, lensH);
    _lens.layer.cornerRadius = lensH / 2.0;
    _lensGlow.frame = _lens.bounds;
    _label.frame = CGRectMake(0, 0, w, ty);
}

- (NSString *)text { return self.formatter ? self.formatter(self.value) : [NSString stringWithFormat:@"%.2f", self.value]; }

- (void)refresh {
    _label.text = [self text];
    [self setNeedsLayout];
}

- (void)setValue:(float)v { [self setValue:v animated:NO]; }
- (void)setValue:(float)v animated:(BOOL)animated {
    _value = MIN(MAX(v, _minimumValue), _maximumValue);
    if (animated) [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0 options:0 animations:^{ [self refresh]; } completion:nil];
    else [self refresh];
}

- (void)applyFromLocation:(CGPoint)p send:(BOOL)send {
    CGFloat w = self.bounds.size.width;
    float r = (float)MIN(MAX((p.x) / MAX(w, 1), 0), 1);
    float nv = _minimumValue + r * (_maximumValue - _minimumValue);
    // лёгкое притяжение к отметкам у самого значения — удобно попасть точно
    for (NSNumber *n in self.notches) if (fabsf(n.floatValue - nv) < (_maximumValue - _minimumValue) * 0.012f) { nv = n.floatValue; break; }
    BOOL crossedNotch = NO;
    for (NSUInteger i = 0; i < self.notches.count; i++) {
        float n = self.notches[i].floatValue;
        if ((self.value < n) != (nv < n) || fabsf(nv - n) < 0.0001f) { crossedNotch = YES; }
    }
    self.value = nv;
    [self refresh];
    if (crossedNotch) { UISelectionFeedbackGenerator *g = [UISelectionFeedbackGenerator new]; [g selectionChanged]; }
    if (send) [self sendActionsForControlEvents:UIControlEventValueChanged];
}

- (void)pan:(UIPanGestureRecognizer *)g {
    CGPoint p = [g locationInView:self];
    switch (g.state) {
        case UIGestureRecognizerStateBegan: {
            _dragging = YES;
            UIImpactFeedbackGenerator *imp = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
            [imp prepare]; [imp impactOccurred];
            [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.55 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
                self->_thumb.transform = CGAffineTransformMakeScale(1.22, 1.22);
                self->_lens.alpha = 1;
            } completion:nil];
            [self applyFromLocation:p send:YES];
            break;
        }
        case UIGestureRecognizerStateChanged:
            [self applyFromLocation:p send:YES];
            break;
        default:
            _dragging = NO;
            [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.55 initialSpringVelocity:0 options:0 animations:^{
                self->_thumb.transform = CGAffineTransformIdentity;
                self->_lens.alpha = 0;
            } completion:nil];
            [self sendActionsForControlEvents:UIControlEventEditingDidEnd];
    }
}

- (void)tap:(UITapGestureRecognizer *)g {
    [self applyFromLocation:[g locationInView:self] send:YES];
    [self sendActionsForControlEvents:UIControlEventEditingDidEnd];
}
@end

#pragma mark - чип

@implementation M3Chip {
    UILabel *_label;
}
+ (instancetype)chip:(NSString *)text style:(M3ChipStyle)style {
    M3Chip *c = [M3Chip new];
    c.style = style; c.text = text;
    return c;
}
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        _label = [UILabel new];
        _label.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_label];
        self.layer.cornerRadius = 8;
        self.layer.borderWidth = 0;
    }
    return self;
}
- (void)setText:(NSString *)t { _text = [t copy]; [self restyle]; }
- (void)setNoCheck:(BOOL)n { _noCheck = n; [self restyle]; }
- (void)traitCollectionDidChange:(UITraitCollection *)prev {
    [super traitCollectionDidChange:prev];
    if (prev.userInterfaceStyle != self.traitCollection.userInterfaceStyle) [self restyle];
}
- (void)setStyle:(M3ChipStyle)s { _style = s; [self restyle]; }
- (void)restyle {
    BOOL small = (_style == M3ChipGood || _style == M3ChipNeutral || _style == M3ChipError || _style == M3ChipBadge);
    _label.font = small ? M3Font(@"labelMedium") : M3Font(@"labelLarge");
    NSString *t = _text ?: @"";
    if (_style == M3ChipFilterSelected && !_noCheck) t = [@"✓ " stringByAppendingString:t];
    _label.text = t;
    UIColor *bg = UIColor.clearColor, *fg = M3(@"onSurfaceVariant"), *border = nil;
    switch (_style) {
        case M3ChipFilter: border = M3(@"outline"); break;
        case M3ChipFilterSelected: bg = M3(@"secondaryContainer"); fg = M3(@"onSecondaryContainer"); break;
        case M3ChipGood: bg = M3(@"goodContainer"); fg = M3(@"onGoodContainer"); break;
        case M3ChipBadge: bg = M3(@"good"); fg = H(0x0A3910); break;
        case M3ChipNeutral: bg = M3(@"surfaceContainerHighest"); fg = M3(@"onSurfaceVariant"); break;
        case M3ChipError: bg = M3(@"errorContainer"); fg = M3(@"onErrorContainer"); break;
    }
    self.backgroundColor = bg; _label.textColor = fg;
    self.layer.borderWidth = border ? 1 : 0;
    self.layer.borderColor = border.CGColor;
    self.layer.cornerRadius = small ? 8 : 8;
    [self invalidateIntrinsicContentSize];
}
- (CGSize)sizeThatFits:(CGSize)s {
    BOOL small = (_style == M3ChipGood || _style == M3ChipNeutral || _style == M3ChipError || _style == M3ChipBadge);
    CGSize ls = [_label sizeThatFits:CGSizeMake(300, 30)];
    return CGSizeMake(ceil(ls.width) + (small ? 16 : 28), small ? 24 : 32);
}
- (CGSize)intrinsicContentSize { return [self sizeThatFits:CGSizeZero]; }
- (void)layoutSubviews { [super layoutSubviews]; _label.frame = self.bounds; }
@end

#pragma mark - переключатель

@implementation M3Switch {
    UIView *_track, *_thumb;
    CAGradientLayer *_sheen;
    CAShapeLayer *_check;
}
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:CGRectMake(0, 0, 52, 32)])) {
        _track = [[UIView alloc] initWithFrame:self.bounds];
        _track.layer.cornerRadius = 16; _track.layer.borderWidth = 2; _track.userInteractionEnabled = NO;
        _sheen = [CAGradientLayer layer];
        _sheen.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.35].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
        _sheen.locations = @[@0, @0.6]; _sheen.startPoint = CGPointMake(0.5, 0); _sheen.endPoint = CGPointMake(0.5, 1);
        _sheen.frame = _track.bounds; _sheen.cornerRadius = 16;
        [_track.layer addSublayer:_sheen];
        _thumb = [UIView new]; _thumb.userInteractionEnabled = NO;
        _check = [CAShapeLayer layer];
        UIBezierPath *p = [UIBezierPath bezierPath];
        [p moveToPoint:CGPointMake(7, 12.5)]; [p addLineToPoint:CGPointMake(10.5, 16)]; [p addLineToPoint:CGPointMake(17, 8.5)];
        _check.path = p.CGPath; _check.fillColor = UIColor.clearColor.CGColor; _check.lineWidth = 2;
        _check.lineCap = kCALineCapRound; _check.lineJoin = kCALineJoinRound;
        [self addSubview:_track]; [self addSubview:_thumb]; [_thumb.layer addSublayer:_check];
        [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
        [self apply];
    }
    return self;
}
- (CGSize)intrinsicContentSize { return CGSizeMake(52, 32); }
- (void)traitCollectionDidChange:(UITraitCollection *)prev {
    [super traitCollectionDidChange:prev];
    if (prev.userInterfaceStyle != self.traitCollection.userInterfaceStyle) [self apply];
}
- (void)apply {
    if (_on) {
        _track.backgroundColor = M3(@"primary"); _track.layer.borderColor = M3(@"primary").CGColor;
        _thumb.frame = CGRectMake(24, 4, 24, 24); _thumb.backgroundColor = M3(@"onPrimary");
        _check.strokeColor = M3(@"onPrimaryContainer").CGColor; _check.hidden = NO;
    } else {
        _track.backgroundColor = M3(@"surfaceContainerHighest"); _track.layer.borderColor = M3(@"outline").CGColor;
        _thumb.frame = CGRectMake(8, 8, 16, 16); _thumb.backgroundColor = M3(@"outline");
        _check.hidden = YES;
    }
    _thumb.layer.cornerRadius = _thumb.bounds.size.width / 2;
}
- (void)setOn:(BOOL)on { [self setOn:on animated:NO]; }
- (void)setOn:(BOOL)on animated:(BOOL)animated {
    if (_on == on && !animated) { [self apply]; return; }
    _on = on;
    if (animated) {
        // «flip»: бегунок вздувается в прозрачное стекло, пока пересекает дорожку, и оседает на месте
        [UIView animateWithDuration:0.16 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            self->_thumb.transform = CGAffineTransformMakeScale(1.3, 1.3);
            self->_thumb.alpha = 0.72;
        } completion:^(BOOL done) {
            [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.62 initialSpringVelocity:0 options:0 animations:^{
                [self apply];
                self->_thumb.transform = CGAffineTransformIdentity;
                self->_thumb.alpha = 1;
            } completion:nil];
        }];
    } else [self apply];
}
- (void)layoutSubviews { [super layoutSubviews]; _sheen.frame = _track.bounds; }
- (void)tapped {
    [self setOn:!_on animated:YES];
    Haptic();
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}
@end

#pragma mark - кнопка

@implementation M3Button {
    M3ButtonStyle _style;
    BOOL _hasSymbol;
}
+ (instancetype)button:(NSString *)title style:(M3ButtonStyle)style symbol:(NSString *)symbol {
    M3Button *b = [M3Button buttonWithType:UIButtonTypeCustom];
    b->_style = style;
    UIColor *bg = UIColor.clearColor, *fg = M3(@"primary");
    switch (style) {
        case M3ButtonFilled: bg = M3(@"primary"); fg = M3(@"onPrimary"); break;
        case M3ButtonTonal: bg = M3(@"secondaryContainer"); fg = M3(@"onSecondaryContainer"); break;
        case M3ButtonOutlined: b.layer.borderWidth = 1; b.layer.borderColor = M3(@"outline").CGColor; break;
        case M3ButtonText: break;
    }
    b.backgroundColor = bg;
    b.layer.cornerRadius = 20; b.clipsToBounds = YES;
    b.titleLabel.font = M3Font(@"labelLarge");
    b.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:fg forState:UIControlStateNormal];
    b.tintColor = fg;
    if (symbol.length) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightMedium];
        [b setImage:[UIImage systemImageNamed:symbol withConfiguration:cfg] forState:UIControlStateNormal];
        b.imageEdgeInsets = UIEdgeInsetsMake(0, -4, 0, 4);
        b.titleEdgeInsets = UIEdgeInsetsMake(0, 4, 0, -4);
        b->_hasSymbol = YES;
    }
    return b;
}
- (CGSize)intrinsicContentSize {
    CGSize s = [super intrinsicContentSize];
    return CGSizeMake(s.width + 40 + (_hasSymbol ? 8 : 0), 40);
}
- (void)setHighlighted:(BOOL)h {
    [super setHighlighted:h];
    // «press»: под пальцем стекло слегка вздувается, а не просто тускнеет
    [UIView animateWithDuration:h ? 0.12 : 0.4 delay:0 usingSpringWithDamping:0.55 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        self.transform = h ? CGAffineTransformMakeScale(1.045, 1.09) : CGAffineTransformIdentity;
        self.alpha = h ? 0.86 : 1;
    } completion:nil];
}
- (void)traitCollectionDidChange:(UITraitCollection *)prev {
    [super traitCollectionDidChange:prev];
    if (_style == M3ButtonOutlined) self.layer.borderColor = M3(@"outline").CGColor;
}
@end
