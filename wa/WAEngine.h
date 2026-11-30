#import <UIKit/UIKit.h>
#include "yozora_core.h"

/* the one page of the app, web.whatsapp.com, in one core: made at the start with the caches, the profile and the user
   scripts (whatsapp-phone.user.js for the layout, whatsapp-downloads.user.js for files), kept through the life of the
   app. WAWebController draws it; this answers what the page asks of the app: notifications, windows of links, files it
   downloads, the unread count, hidden or shown. it keeps the html of whatsapp web, so the app starts from it at once and
   without a network. main thread only */

typedef enum {
    WAPageLoading,
    // the login code is on the page: WALinkController shows it
    WAPageQR,
    // the chats are on the page
    WAPageChats
} WAPageState;

/* the state or the login code changed */
extern NSString *const WAEngineStateNotification;
/* a file the page downloaded, or a picture the person saw, is in Documents: userInfo "name" is "Downloads/<file>" or
   "Pictures/<file>" */
extern NSString *const WAEngineSavedNotification;

@interface WAEngine : NSObject {
    yozora_core *_core;
    dispatch_queue_t _queue;
    NSTimer *_pump;
    WAPageState _state;
    CFTimeInterval _loadStarted;
    CFTimeInterval _lastProbe;
    BOOL _probing;
    BOOL _paused;
    BOOL _online;
    BOOL _loggedFailure;
    CFTimeInterval _lastNetworkCheck;
    NSMutableArray *_popups;
    NSInteger _unread;
    NSInteger _notified;
    NSString *_qrRef;
    UIImage *_qrImage;
    BOOL _qrExpired;
    NSString *_userscripts;
    NSString *_downloadScript;
    BOOL _collecting;
    UIBackgroundTaskIdentifier _backgroundTask;
}

+ (WAEngine *)sharedEngine;

/* makes the core and loads the page, once. NO with a reason when the core cannot be made */
- (BOOL)start:(NSString **)error;

@property(nonatomic, readonly) yozora_core *core;
@property(nonatomic, readonly) WAPageState state;
@property(nonatomic, readonly) UIImage *qrImage;
@property(nonatomic, readonly) BOOL qrExpired;

/* back from a chat to the list, as the back button of the page does */
- (void)goBack:(void (^)(BOOL wentBack))completion;
/* a new login code when the shown one expired */
- (void)reloadQR;
- (void)reloadPage;

- (void)applicationDidEnterBackground;
// ios woke the app for a background fetch: whatsapp runs hidden for a while, syncs and notifies, then pauses again
- (void)syncInBackground:(void (^)(BOOL notified))completion;
- (void)applicationWillEnterForeground;
- (void)applicationDidReceiveMemoryWarning;
- (void)flushAndWait;
@end
