#import <UIKit/UIKit.h>
#include "yozora_core.h"

/* the one page of the app, web.whatsapp.com, in one core: made at the start with the caches, the profile and the user
   script of the phone layout (whatsapp-phone.user.js), kept through the life of the app. WAWebController draws it;
   this answers what the page asks of the app: notifications, windows of links, the unread count, hidden or shown.
   main thread only */

typedef enum {
    WAPageLoading,
    // the login code or the chats are on the page: the launch picture can go
    WAPageShown
} WAPageState;

extern NSString *const WAEngineStateNotification;

@interface WAEngine : NSObject {
    yozora_core *_core;
    dispatch_queue_t _queue;
    NSTimer *_pump;
    WAPageState _state;
    CFTimeInterval _loadStarted;
    CFTimeInterval _lastProbe;
    BOOL _probing;
    BOOL _paused;
    BOOL _hidden;
    NSMutableArray *_popups;
    NSInteger _unread;
    UIBackgroundTaskIdentifier _backgroundTask;
}

+ (WAEngine *)sharedEngine;

/* makes the core and loads the page, once. NO with a reason when the core cannot be made */
- (BOOL)start:(NSString **)error;

@property(nonatomic, readonly) yozora_core *core;
@property(nonatomic, readonly) WAPageState state;

/* back from a chat to the list, as the back button of the page does. NO when no chat is open */
- (void)goBack:(void (^)(BOOL wentBack))completion;
- (void)reloadPage;

- (void)applicationDidEnterBackground;
- (void)applicationWillEnterForeground;
- (void)applicationDidReceiveMemoryWarning;
- (void)flushAndWait;
@end
