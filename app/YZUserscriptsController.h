#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import "YZControls.h"
#include "yozora_userscript.h"

/* the user scripts of the Tampermonkey format. a card under a bar with the logo, a key that installs the script on the clipboard (the accent one)
   and a key that loads one from a file or an address, then the catalogs of the person as chips and the scripts of the open catalog with a switch
   each. a tap on a script opens its menu (switch, details, catalog, copy the code, delete). a change goes to the core at once
   (yozora_userscripts_reload) */
@interface YZUserscriptsController : UIViewController <UITableViewDataSource, UITableViewDelegate> {
    yozora_userscript_item *_items;
    int _count;
    /* indexes into _items of the scripts the open catalog shows */
    NSMutableArray *_rows;
    /* the open catalog, nil for all scripts */
    NSString *_filter;
    /* the ids that were in the library before an install, to find the script it added */
    NSSet *_before;
    UIView *_card;
    UIView *_bar;
    UIImageView *_logo;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    UIButton *_paste;
    UIButton *_upload;
    UIScrollView *_chips;
    UITableView *_table;
    UILabel *_emptyLabel;
    YZBarFill *_fill;
    BOOL _picking;
    BOOL _animateRows;
}
@end

/* the install of one script: the address is fetched (or the text is given), the person is shown what the script is and asks it, and the library
   takes it. one question at a time, a second offer waits until the first is answered */
@interface YZUserscriptInstaller : NSObject
+ (BOOL)busy;
/* fetches the address, asks, installs. done runs on the main thread with whether it was installed and the name of the script, or a text that says
   why it was not (nil when the person declined) */
+ (void)installFromAddress:(NSString *)address inView:(UIView *)host done:(void (^)(BOOL installed, NSString *name, NSString *problem))done;
+ (void)installFromSource:(NSString *)source inView:(UIView *)host done:(void (^)(BOOL installed, NSString *name, NSString *problem))done;
@end
