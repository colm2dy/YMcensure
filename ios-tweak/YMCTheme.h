// Material 3 (тёмная схема) для интерфейса мода: цвета, типографика, формы, компоненты.
#import <UIKit/UIKit.h>

UIColor *M3(NSString *role);          // surface, surfaceContainerHigh, primary, onPrimary, ...
UIFont *M3Font(NSString *style);      // titleLarge, bodyMedium, labelLarge, ...
void M3Elevate(UIView *v, NSInteger level);   // тень уровня 1–5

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
