#import <UIKit/UIKit.h>

/* the chats of the linked phone as the side bar of whatsapp web lists them, most recent first */
@interface WAChatsController : UITableViewController <UISearchBarDelegate> {
    NSArray *_shown;
    NSString *_filter;
    UISearchBar *_search;
    CFTimeInterval _lastMore;
}
@end
