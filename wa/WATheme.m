#import "WATheme.h"

static UIColor *WARGB(unsigned value) {
    return [UIColor colorWithRed:((value >> 16) & 0xff) / 255.0 green:((value >> 8) & 0xff) / 255.0 blue:(value & 0xff) / 255.0 alpha:1];
}

@implementation WATheme

+ (UIColor *)accent {
    return WARGB(0x00a884);
}

+ (UIColor *)accentDark {
    return WARGB(0x008069);
}

+ (UIColor *)background {
    return [UIColor whiteColor];
}

+ (UIColor *)chatBackground {
    return WARGB(0xefeae2);
}

+ (UIColor *)ownBubble {
    return WARGB(0xd9fdd3);
}

+ (UIColor *)otherBubble {
    return [UIColor whiteColor];
}

+ (UIColor *)noteBubble {
    return WARGB(0xe1f2fb);
}

+ (UIColor *)secondaryText {
    return WARGB(0x667781);
}

+ (UIColor *)readTicks {
    return WARGB(0x53bdeb);
}

+ (void)styleNavigationBar:(UINavigationBar *)bar {
    bar.barTintColor = [self accentDark];
    bar.tintColor = [UIColor whiteColor];
    bar.translucent = NO;
    bar.titleTextAttributes = [NSDictionary dictionaryWithObject:[UIColor whiteColor] forKey:NSForegroundColorAttributeName];
    bar.barStyle = UIBarStyleBlack;
}

+ (UIEdgeInsets)safeInsetsOfView:(UIView *)view {
    if ([view respondsToSelector:NSSelectorFromString(@"safeAreaInsets")])
        return [[view valueForKey:@"safeAreaInsets"] UIEdgeInsetsValue];
    return UIEdgeInsetsZero;
}

+ (UIImage *)placeholderForName:(NSString *)name side:(CGFloat)side {
    NSMutableString *letters = [NSMutableString string];
    for (NSString *word in [name componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]) {
        if (![word length] || [letters length] >= 2)
            continue;
        NSRange first = [word rangeOfComposedCharacterSequenceAtIndex:0];
        [letters appendString:[[word substringWithRange:first] uppercaseString]];
    }
    // a steady color for each name, from a small palette
    static const unsigned palette[] = { 0x25d366, 0x34b7f1, 0xf15c6d, 0xa166d4, 0xffa52e, 0x3aa38a, 0x5f66cd };
    unsigned hash = (unsigned)[name hash];
    UIColor *color = WARGB(palette[hash % (sizeof palette / sizeof palette[0])]);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    [color setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, side, side)] fill];
    UIFont *font = [UIFont boldSystemFontOfSize:side * 0.38];
    NSDictionary *attributes = [NSDictionary dictionaryWithObjectsAndKeys:font, NSFontAttributeName, [UIColor whiteColor], NSForegroundColorAttributeName, nil];
    CGSize size = [letters sizeWithAttributes:attributes];
    [letters drawAtPoint:CGPointMake((side - size.width) / 2, (side - size.height) / 2) withAttributes:attributes];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

@end
