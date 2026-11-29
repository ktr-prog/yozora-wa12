#import "WATheme.h"

static UIColor *WARGB(unsigned value) {
    return [UIColor colorWithRed:((value >> 16) & 0xff) / 255.0 green:((value >> 8) & 0xff) / 255.0 blue:(value & 0xff) / 255.0 alpha:1];
}

@implementation WATheme

+ (UIColor *)accent {
    return WARGB(0x00a884);
}

+ (UIColor *)accentDark {
    return WARGB(0x005c4b);
}

+ (UIColor *)background {
    return WARGB(0x111b21);
}

+ (UIColor *)bar {
    return WARGB(0x202c33);
}

+ (UIColor *)primaryText {
    return WARGB(0xe9edef);
}

+ (UIColor *)separator {
    return WARGB(0x222d34);
}

+ (UIColor *)field {
    return WARGB(0x2a3942);
}

+ (UIColor *)selection {
    return WARGB(0x2a3942);
}

+ (UIColor *)chatBackground {
    return WARGB(0x0b141a);
}

+ (UIColor *)ownBubble {
    return WARGB(0x005c4b);
}

+ (UIColor *)otherBubble {
    return WARGB(0x202c33);
}

+ (UIColor *)noteBubble {
    return WARGB(0x182229);
}

+ (UIColor *)secondaryText {
    return WARGB(0x8696a0);
}

+ (UIColor *)readTicks {
    return WARGB(0x53bdeb);
}

+ (void)styleNavigationBar:(UINavigationBar *)bar {
    bar.barTintColor = [self bar];
    bar.tintColor = [self primaryText];
    bar.translucent = NO;
    bar.titleTextAttributes = [NSDictionary dictionaryWithObject:[self primaryText] forKey:NSForegroundColorAttributeName];
    bar.barStyle = UIBarStyleBlack;
    // no hairline under the bar, as in whatsapp
    bar.shadowImage = [[[UIImage alloc] init] autorelease];
}

+ (void)applyAppearance {
    [[UINavigationBar appearance] setBarTintColor:[self bar]];
    [[UINavigationBar appearance] setTintColor:[self primaryText]];
    [[UINavigationBar appearance] setBarStyle:UIBarStyleBlack];
    [[UINavigationBar appearance] setTranslucent:NO];
    [[UINavigationBar appearance] setTitleTextAttributes:[NSDictionary dictionaryWithObject:[self primaryText] forKey:NSForegroundColorAttributeName]];
    [[UITableView appearance] setBackgroundColor:[self background]];
    [[UITableView appearance] setSeparatorColor:[self separator]];
    [[UITableViewCell appearance] setBackgroundColor:[self background]];
    [[UIRefreshControl appearance] setTintColor:[self secondaryText]];
    [[UIActivityIndicatorView appearance] setColor:[self secondaryText]];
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
    static const unsigned palette[] = { 0x1f7a5c, 0x1d6a8f, 0x9c3b4a, 0x6b4a91, 0xa36b1e, 0x2c6e62, 0x48508f };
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
