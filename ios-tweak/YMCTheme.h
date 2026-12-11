// Material 3 (тёмная схема) для интерфейса мода: цвета, типографика, формы, компоненты.
#import <UIKit/UIKit.h>

UIColor *M3(NSString *role);          // surface, surfaceContainerHigh, primary, onPrimary, ...
UIFont *M3Font(NSString *style);      // titleLarge, bodyMedium, labelLarge, ...
void M3Elevate(UIView *v, NSInteger level);   // тень уровня 1–5

// «Жидкое стекло»: блюр, следующий системной теме, с лёгким бликом сверху и тонкой световой обводкой.
UIVisualEffectView *M3GlassPanel(CGFloat cornerRadius);
UIVisualEffectView *M3GlassCapsule(void);     // радиус = половине высоты на любом размере — настоящая капсула
void M3GlassTint(UIVisualEffectView *glass, UIColor *color, CGFloat alpha);   // цветная подсветка поверх стекла; alpha 0 — убрать

typedef NS_ENUM(NSInteger, M3ChipStyle) { M3ChipFilter, M3ChipFilterSelected, M3ChipGood, M3ChipNeutral, M3ChipError, M3ChipBadge };

@interface M3Chip : UIView
@property (nonatomic, copy) NSString *text;
@property (nonatomic) BOOL noCheck;   // без галочки у выбранного
@property (nonatomic) M3ChipStyle style;
+ (instancetype)chip:(NSString *)text style:(M3ChipStyle)style;
@end

@interface M3Switch : UIControl
@property (nonatomic) BOOL on;
- (void)setOn:(BOOL)on animated:(BOOL)animated;
@end

typedef NS_ENUM(NSInteger, M3ButtonStyle) { M3ButtonFilled, M3ButtonTonal, M3ButtonOutlined, M3ButtonText };

@interface M3Button : UIButton
+ (instancetype)button:(NSString *)title style:(M3ButtonStyle)style symbol:(NSString *)symbol;
@end

// Стеклянный ползунок с тактильными щелчками на заданных отметках.
@interface M3GlassSlider : UIControl
@property (nonatomic) float minimumValue, maximumValue;
@property (nonatomic) float value;                 // программная установка — без отправки событий и щелчков
@property (nonatomic, copy) NSArray<NSNumber *> *notches;      // значения, на которых ощущается щелчок при протяжке
@property (nonatomic, copy) NSString *(^formatter)(float value);  // текст над ползунком; nil — без подписи
@property (nonatomic, readonly) BOOL dragging;
- (void)setValue:(float)v animated:(BOOL)animated;
// После добавления в иерархию сам находит родительский UIScrollView и требует,
// чтобы его собственный жест пролистывания уступал нашему — без этого протяжка дёргается.
@end
