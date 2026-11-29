#import <UIKit/UIKit.h>

/* the colors and measures of the chat screens, one place for all of them */
@interface WATheme : NSObject
+ (UIColor *)accent;
+ (UIColor *)accentDark;
+ (UIColor *)background;
+ (UIColor *)chatBackground;
+ (UIColor *)ownBubble;
+ (UIColor *)otherBubble;
+ (UIColor *)noteBubble;
+ (UIColor *)secondaryText;
+ (UIColor *)readTicks;
+ (void)styleNavigationBar:(UINavigationBar *)bar;
/* the insets of the safe area on ios 11 and later, zero before */
+ (UIEdgeInsets)safeInsetsOfView:(UIView *)view;
/* a round picture with the first letters of a name, for a chat that has no photo */
+ (UIImage *)placeholderForName:(NSString *)name side:(CGFloat)side;
@end
