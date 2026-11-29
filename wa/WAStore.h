#import <UIKit/UIKit.h>

/* what the app shows without the page: whether this phone is linked, the chat list, the messages of each chat that was
   opened, the pictures of messages and of chats. Library/Application Support/WhatsApp, kept by the system like the
   documents of the app, written on a queue of its own. main thread only */
@interface WAStore : NSObject {
    NSString *_root;
    dispatch_queue_t _queue;
    NSMutableDictionary *_chatsByName;
    NSArray *_chats;
    BOOL _linked;
}

+ (WAStore *)sharedStore;

/* the page was linked the last time it was seen: the chats open at once, the code shows only when the page asks for one */
@property(nonatomic) BOOL linked;
@property(nonatomic, readonly) NSArray *chats;

- (void)saveChats:(NSArray *)chats;
/* name, status, items as the bridge gives them */
- (NSDictionary *)chatNamed:(NSString *)name;
- (void)saveChat:(NSDictionary *)chat;

- (UIImage *)pictureOfMessage:(NSString *)identifier;
- (void)savePicture:(UIImage *)picture ofMessage:(NSString *)identifier;
- (UIImage *)avatarOfChat:(NSString *)name;
- (void)saveAvatar:(UIImage *)avatar ofChat:(NSString *)name;

/* a log out: nothing of the account stays */
- (void)forgetEverything;
@end
