#import <UIKit/UIKit.h>

/* the login: the code of whatsapp web drawn large on white, the steps on the phone, a new code when it expired. it lies
   over the page while the page shows its code (WAEngine state WAPageQR), WAWebController puts it there and takes it away */
@interface WALinkController : UIViewController {
    UIScrollView *_scroll;
    UILabel *_title;
    UIView *_codeFrame;
    UIImageView *_code;
    UIActivityIndicatorView *_spinner;
    UILabel *_status;
    UILabel *_steps;
    UIButton *_reload;
}
- (void)update;
@end
