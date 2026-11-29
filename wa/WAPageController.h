#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "../app/YZPageView.h"

/* the hidden page itself, on the screen: for the login by phone number, voice messages, calls to set up, or
   anything else the native screens do not do. the core is sized to this view while it is shown and given back to
   the hidden layout when it closes */
@interface WAPageController : UIViewController <YZPageViewDelegate> {
    YZPageView *_page;
    CADisplayLink *_link;
    CGSize _shownSize;
}
@end
