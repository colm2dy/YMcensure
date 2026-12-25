#import "YMCTheme.h"
#import "YMCGlassMotion.h"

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
    // UIVisualEffectView requires its own rounded clip; use an external shadow host.
    if ([v isKindOfClass:[UIVisualEffectView class]]) return;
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
        CGFloat r = MIN(self.bounds.size.width, self.bounds.size.height) / 2.0;
        self.layer.cornerRadius = r;
        self.sheen.cornerRadius = r;
    }
}
@end

static UIVisualEffectView *GlassBase(CGFloat r, BOOL capsule) {
    UIVisualEffect *effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
    BOOL nativeGlass = NO;
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000
    if (@available(iOS 26.0, *)) {
        // Один настоящий интерактивный эффект на парящей капсуле. Вложенные
        // карточки оставляем матовыми, чтобы не наслаивать несколько линз.
        if (capsule) {
            UIGlassEffect *liquid = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
            liquid.interactive = YES;
            effect = liquid;
            nativeGlass = YES;
        }
    }
#endif
    M3GlassHost *glass = [[M3GlassHost alloc] initWithEffect:effect];
    glass.capsule = capsule;
    glass.layer.cornerRadius = r;
    glass.layer.cornerCurve = capsule ? kCACornerCurveCircular : kCACornerCurveContinuous;
    glass.clipsToBounds = YES;
    glass.layer.borderWidth = nativeGlass ? 0 : 1;
    glass.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.4].CGColor;

    // блик: высветление сверху, как на выпуклой линзе стекла — заметно даже в покое, не только при касании
    CAGradientLayer *sheen = [CAGradientLayer layer];
    sheen.colors = @[(id)[UIColor colorWithWhite:1 alpha:nativeGlass ? 0 : 0.16].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.0].CGColor];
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
UIVisualEffectView *M3GlassCapsule(void) { return GlassBase(999, YES); }   // парящая плашка

void M3GlassTint(UIVisualEffectView *glass, UIColor *color, CGFloat alpha) {
    if (![glass isKindOfClass:[M3GlassHost class]]) return;
    M3GlassHost *h = (M3GlassHost *)glass;
    [UIView animateWithDuration:0.3 animations:^{ h.tintView.backgroundColor = color; h.tintView.alpha = alpha; }];
}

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
        _thumb.bounds = CGRectMake(0, 0, 24, 24); _thumb.center = CGPointMake(36, 16); _thumb.backgroundColor = M3(@"onPrimary");
        _check.strokeColor = M3(@"onPrimaryContainer").CGColor; _check.hidden = NO;
    } else {
        _track.backgroundColor = M3(@"surfaceContainerHighest"); _track.layer.borderColor = M3(@"outline").CGColor;
        _thumb.bounds = CGRectMake(0, 0, 16, 16); _thumb.center = CGPointMake(16, 16); _thumb.backgroundColor = M3(@"outline");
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
    if (UIAccessibilityIsReduceMotionEnabled()) {
        self.transform = CGAffineTransformIdentity;
        self.alpha = 1;
        return;
    }
    // Size-aware press/release from liquid-glass, driven by UIKit's spring.
    YMCGlassMotion m = YMCGlassMotionForSize(self.bounds.size.width, self.bounds.size.height);
    [UIView animateWithDuration:h ? m.pressDuration : m.releaseDuration delay:0
         usingSpringWithDamping:h ? m.pressDamping : m.releaseDamping initialSpringVelocity:0
         options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.transform = h ? CGAffineTransformMakeScale(m.scale, m.scale) : CGAffineTransformIdentity;
    } completion:nil];
}
- (void)traitCollectionDidChange:(UITraitCollection *)prev {
    [super traitCollectionDidChange:prev];
    if (_style == M3ButtonOutlined) self.layer.borderColor = M3(@"outline").CGColor;
}
@end
