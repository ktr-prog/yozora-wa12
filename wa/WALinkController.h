#import <UIKit/UIKit.h>

/* the first screen: the login code of whatsapp web, drawn natively, and what the page is doing until it is linked */
@interface WALinkController : UIViewController {
    UIScrollView *_scroll;
    UILabel *_title;
    UIView *_codeFrame;
    UIImageView *_code;
    UIActivityIndicatorView *_spinner;
    UILabel *_status;
    UILabel *_steps;
    UIButton *_reload;
    UIButton *_page;
    NSString *_startFailure;
}
/* the engine itself did not start: the reason stays on the screen */
- (void)showFailure:(NSString *)failure;
@end
