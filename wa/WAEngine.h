#import <UIKit/UIKit.h>
#include "yozora_core.h"

/* one hidden page of web.whatsapp.com, the native screens are drawn from what wa-bridge.js reads out of it.
   the page is never on the screen, the core keeps running it behind the chat screens. main thread only, the scripts of the bridge run on a queue of their own */

typedef enum {
    WAPhaseStarting,
    // the page and its scripts are loading
    WAPhaseLoading,
    // the login code is shown: the phone of the person scans it under linked devices
    WAPhaseQR,
    // linked, the page brings the chats over from the phone
    WAPhaseSyncing,
    WAPhaseReady,
    // the page says this browser cannot run it
    WAPhaseUnsupported,
    // the page did not load, see failure
    WAPhaseFailed
} WAPhase;

/* posted on the main thread, userInfo "what" is one of the keys below */
extern NSString *const WAEngineDidChangeNotification;
extern NSString *const WAChangePhase;
extern NSString *const WAChangeQR;
extern NSString *const WAChangeChats;
extern NSString *const WAChangeChat;
/* a chat that was not on the screen got new messages: userInfo "name", "preview", "count" */
extern NSString *const WAEngineNewMessagesNotification;

@interface WAEngine : NSObject {
    yozora_core *_core;
    dispatch_queue_t _queue;
    NSString *_library;
    NSTimer *_pump;
    CFTimeInterval _lastPoll;
    CFTimeInterval _phaseSince;
    WAPhase _phase;
    NSString *_failure;
    NSString *_qrRef;
    UIImage *_qrImage;
    BOOL _qrExpired;
    NSArray *_topChats;
    NSMutableArray *_moreChats;
    NSArray *_chats;
    NSDictionary *_chat;
    NSString *_openName;
    NSString *_wantedChat;
    NSString *_requestedChat;
    NSMutableDictionary *_lastUnread;
    NSInteger _totalUnread;
    BOOL _polling;
    NSInteger _busy;
    BOOL _paused;
    NSInteger _qrAnswers;
    NSMutableDictionary *_avatarAddresses;
    BOOL _sending;
    NSMutableArray *_outbox;
    NSCache *_images;
    NSMutableDictionary *_imageWaiters;
    NSMutableArray *_console;
    UIBackgroundTaskIdentifier _backgroundTask;
}

+ (WAEngine *)sharedEngine;

/* makes the core and loads the page, once. NO with a reason when the core cannot be made */
- (BOOL)start:(NSString **)error;

@property(nonatomic, readonly) yozora_core *core;
@property(nonatomic, readonly) WAPhase phase;
@property(nonatomic, readonly) NSString *failure;
@property(nonatomic, readonly) UIImage *qrImage;
@property(nonatomic, readonly) BOOL qrExpired;
/* the chats as dictionaries: name, preview, time, unread, muted, pinned, avatar, at */
@property(nonatomic, readonly) NSArray *chats;
/* the open chat: name, status, items (dictionaries of wa-bridge.js message and note) */
@property(nonatomic, readonly) NSDictionary *chat;
/* the chat the person asked for, nil on the list */
@property(nonatomic, readonly) NSString *wantedChat;
@property(nonatomic, readonly) NSInteger totalUnread;
/* the last lines the page wrote to its console, newest last, for the screen of the page */
@property(nonatomic, readonly) NSArray *consoleLines;

- (void)openChat:(NSDictionary *)chat completion:(void (^)(BOOL opened))completion;
/* the person went back to the list: the page keeps the chat open, the interface stops reading it */
- (void)leaveChat;
/* sends through the page as typed text and the return key. completion says whether the field took it */
- (void)sendText:(NSString *)text completion:(void (^)(BOOL sent))completion;
- (void)loadOlderMessages;
- (void)loadMoreChats;
- (void)reloadQR;
- (void)reloadPage;
/* the page's own log out, so the phone forgets this device; completion NO when the page did not get there */
- (void)logOut:(void (^)(BOOL done))completion;
/* the picture of a message, from the page */
- (void)imageForMessage:(NSString *)identifier completion:(void (^)(UIImage *image))completion;
/* the picture of a chat: the saved one at once, a newer one from the servers of whatsapp after it */
- (void)avatarOfChat:(NSDictionary *)chat completion:(void (^)(UIImage *image))completion;
/* the shape of the page, without text, for a report when whatsapp changed its markup */
- (void)diagnose:(void (^)(NSString *report))completion;
/* reads the page again now instead of at the next tick */
- (void)refreshNow;

/* the life of the app: the page goes on for the time the system gives a hidden app, then holds still */
- (void)applicationDidEnterBackground;
- (void)applicationWillEnterForeground;
- (void)applicationDidReceiveMemoryWarning;
- (void)flushAndWait;
@end
