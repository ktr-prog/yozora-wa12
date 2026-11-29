#import <UIKit/UIKit.h>
#include "yozora_userscript.h"

/* the user scripts of the Tampermonkey format: a list with a switch for each and swipe to delete, an add button that asks for the address of a
   .user.js file, a row that installs a script copied to the clipboard. a change goes to the core at once (yozora_userscripts_reload) */
@interface YZUserscriptsController : UITableViewController {
    yozora_userscript_item *_items;
    int _count;
    BOOL _clipboardHasScript;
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
