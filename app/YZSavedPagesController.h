#import <UIKit/UIKit.h>
#include "yozora_pagesave.h"

@protocol YZSavedPagesControllerDelegate;

/* the pages kept whole (yozora_pagesave.h): newest first, a tap shows the page again without the network, swipe to delete */
@interface YZSavedPagesController : UITableViewController {
    yozora_saved_page *_pages;
    int _count;
    id<YZSavedPagesControllerDelegate> _savedDelegate;
}
@property(nonatomic, assign) id<YZSavedPagesControllerDelegate> savedDelegate;
@end

@protocol YZSavedPagesControllerDelegate <NSObject>
/* the person chose a page: the identifier is that of yozora_pagesave_read, the address is the one the page was saved from */
- (void)savedPagesController:(YZSavedPagesController *)controller openPage:(NSString *)identifier address:(NSString *)address saved:(NSDate *)date;
- (void)savedPagesControllerDidFinish:(YZSavedPagesController *)controller;
@end
