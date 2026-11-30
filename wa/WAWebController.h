#import <UIKit/UIKit.h>
#import "../app/YZPageView.h"

@class YZSheet;
@class YZFilePicker;
@class WALinkController;

/* the whole app on the screen: the page of whatsapp web, edge to edge, in the layout of whatsapp-phone.user.js. what
   the page asks for while it is shown is answered here as the browser of yozora answers it: lists of a select, files
   to attach (photos, the files app), dates, voice messages and videos with the players of the system. at the start
   the picture of the last screen stands over it until the page has its code or its chats */
@interface WAWebController : UIViewController <YZPageViewDelegate, UIGestureRecognizerDelegate> {
    YZPageView *_page;
    CADisplayLink *_link;
    CGSize _coreSize;
    CGFloat _keyboard;
    NSMutableDictionary *_players;
    YZSheet *_sheet;
    YZFilePicker *_filePicker;
    UIImageView *_launchPicture;
    UIScreenEdgePanGestureRecognizer *_edgeSwipe;
    WALinkController *_link_screen;
}
/* the picture of the screen as it is now, for the next start */
- (void)keepLaunchPicture;
@end
