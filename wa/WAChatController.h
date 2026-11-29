#import <UIKit/UIKit.h>

/* one chat: the messages the page has rendered for it, as bubbles, and a field that types into the page */
@interface WAChatController : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextViewDelegate> {
    NSDictionary *_chatInfo;
    NSString *_name;
    UITableView *_table;
    UIView *_composer;
    UITextView *_field;
    UILabel *_placeholder;
    UIButton *_send;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    UIActivityIndicatorView *_opening;
    NSArray *_items;
    NSMutableArray *_pending;
    NSMutableDictionary *_pictures;
    NSMutableSet *_asked;
    CGFloat _keyboard;
    BOOL _group;
    BOOL _loadingOlder;
    BOOL _opened;
    BOOL _openingNow;
    CFTimeInterval _lastOlder;
}
- (id)initWithChat:(NSDictionary *)chat;
@end
