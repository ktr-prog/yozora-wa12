#if defined(__arm64__)
#import "../core/core/YozoraMetal.h"
#endif
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "WAEngine.h"
#import "WATheme.h"
#import "WALinkController.h"
#import "WAChatsController.h"
#import "WAChatController.h"
#import "WAStore.h"
#include "yozora_core.h"
#include "webgl/yozora_gl.h"

// the launch that sets this and does not clear it died while javascriptcore mapped its jit: the next one starts without
static NSString *const WAJitStartingKey = @"WAJitStarting";
static NSString *const WAJitOffKey = @"WAJitOff";

// local notifications of ios 8 to 12: the app asks once, after the first login, and posts while it is hidden
static void WAAskNotifications(void) {
    UIApplication *application = [UIApplication sharedApplication];
    UIUserNotificationType types = UIUserNotificationTypeAlert | UIUserNotificationTypeBadge | UIUserNotificationTypeSound;
    [application registerUserNotificationSettings:[UIUserNotificationSettings settingsForTypes:types categories:nil]];
}

static void WANotify(NSString *text) {
    UILocalNotification *note = [[[UILocalNotification alloc] init] autorelease];
    note.alertBody = text;
    note.soundName = UILocalNotificationDefaultSoundName;
    [[UIApplication sharedApplication] presentLocalNotificationNow:note];
}

static void WASetBadge(NSInteger count) {
    UIApplication *application = [UIApplication sharedApplication];
    if ([[application currentUserNotificationSettings] types] & UIUserNotificationTypeBadge)
        application.applicationIconBadgeNumber = MAX(0, count);
}

@interface WAAppDelegate : UIResponder <UIApplicationDelegate> {
    UIWindow *_window;
    UINavigationController *_chatsNavigation;
    WALinkController *_link;
    BOOL _everReady;
    UILabel *_banner;
}
@property(nonatomic, retain) UIWindow *window;
@end

@implementation WAAppDelegate
@synthesize window = _window;

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)application;
    (void)options;
    [WATheme applyAppearance];
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    self.window.backgroundColor = [WATheme background];
    self.window.tintColor = [WATheme accent];
    _link = [[WALinkController alloc] init];
    // linked the last time: the saved chats at once, the page catches up behind them. the code only for a new login
    if ([WAStore sharedStore].linked) {
        _everReady = YES;
        [self showChats];
    } else
        self.window.rootViewController = _link;
    [self.window makeKeyAndVisible];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(engineChanged:) name:WAEngineDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(newMessages:) name:WAEngineNewMessagesNotification object:nil];
    // the first screen is drawn before the engine takes its second to start
    [CATransaction flush];
    [self performSelector:@selector(startEngine) withObject:nil afterDelay:0.05];
    return YES;
}

- (void)startEngine {
    NSString *failure = nil;
    BOOL started = [[WAEngine sharedEngine] start:&failure];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults removeObjectForKey:WAJitStartingKey];
    [defaults synchronize];
    if (!started)
        [_link showFailure:failure];
}

- (void)engineChanged:(NSNotification *)note {
    WAEngine *engine = [WAEngine sharedEngine];
    NSString *what = [[note userInfo] objectForKey:@"what"];
    if ([what isEqualToString:WAChangeChats])
        WASetBadge(engine.totalUnread);
    if (![what isEqualToString:WAChangePhase])
        return;
    if (engine.phase == WAPhaseReady) {
        if (!_everReady || ![[NSUserDefaults standardUserDefaults] boolForKey:@"WAAskedNotifications"]) {
            [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"WAAskedNotifications"];
            WAAskNotifications();
        }
        _everReady = YES;
        [self showChats];
    } else if (engine.phase == WAPhaseSyncing || [WAStore sharedStore].linked) {
        // linked: the chats, whatever the page is doing. the saved ones until it catches up
        [self showChats];
    } else if (engine.phase == WAPhaseQR) {
        // a log out, or a phone that removed this device, brings the code back
        [self showLink];
    }
}

- (void)showChats {
    if (_chatsNavigation && self.window.rootViewController == _chatsNavigation)
        return;
    if (!_chatsNavigation) {
        WAChatsController *chats = [[[WAChatsController alloc] init] autorelease];
        _chatsNavigation = [[UINavigationController alloc] initWithRootViewController:chats];
        [WATheme styleNavigationBar:_chatsNavigation.navigationBar];
    }
    [self swapTo:_chatsNavigation];
}

- (void)showLink {
    if (self.window.rootViewController == _link)
        return;
    if (_chatsNavigation) {
        [_chatsNavigation dismissViewControllerAnimated:NO completion:nil];
        [_chatsNavigation popToRootViewControllerAnimated:NO];
    }
    [[WAEngine sharedEngine] leaveChat];
    [self swapTo:_link];
}

- (void)swapTo:(UIViewController *)controller {
    if (!self.window.rootViewController) {
        self.window.rootViewController = controller;
        return;
    }
    UIView *snapshot = [self.window snapshotViewAfterScreenUpdates:NO];
    self.window.rootViewController = controller;
    if (!snapshot)
        return;
    [self.window addSubview:snapshot];
    [UIView animateWithDuration:0.3 animations:^{ snapshot.alpha = 0; } completion:^(BOOL finished) {
        (void)finished;
        [snapshot removeFromSuperview];
    }];
}

// new messages in a chat that is not on the screen: a notification while the app is hidden, a banner while it is shown
- (void)newMessages:(NSNotification *)note {
    NSDictionary *info = [note userInfo];
    NSString *name = [info objectForKey:@"name"];
    NSString *preview = [info objectForKey:@"preview"];
    NSString *text = [preview length] ? [NSString stringWithFormat:@"%@: %@", name, preview] : name;
    if ([[UIApplication sharedApplication] applicationState] != UIApplicationStateActive) {
        WANotify(text);
        return;
    }
    [self showBanner:text];
}

- (void)showBanner:(NSString *)text {
    if (!_banner) {
        _banner = [[UILabel alloc] init];
        _banner.backgroundColor = [WATheme accentDark];
        _banner.textColor = [UIColor whiteColor];
        _banner.font = [UIFont systemFontOfSize:15];
        _banner.numberOfLines = 2;
        _banner.textAlignment = NSTextAlignmentCenter;
        _banner.layer.cornerRadius = 12;
        _banner.clipsToBounds = YES;
    }
    CGRect bounds = self.window.bounds;
    CGFloat top = 24;
    if ([self.window respondsToSelector:NSSelectorFromString(@"safeAreaInsets")])
        top = MAX(top, [[self.window valueForKey:@"safeAreaInsets"] UIEdgeInsetsValue].top + 4);
    _banner.text = text;
    _banner.frame = CGRectMake(12, top, bounds.size.width - 24, 52);
    _banner.alpha = 0;
    [self.window addSubview:_banner];
    [UIView animateWithDuration:0.2 animations:^{ _banner.alpha = 1; }];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideBanner) object:nil];
    [self performSelector:@selector(hideBanner) withObject:nil afterDelay:3.5];
}

- (void)hideBanner {
    [UIView animateWithDuration:0.3 animations:^{ _banner.alpha = 0; } completion:^(BOOL finished) {
        if (finished)
            [_banner removeFromSuperview];
    }];
}

#if defined(__arm64__)
- (void)applicationDidBecomeActive:(UIApplication *)application {
    (void)application;
    yozora_metal_set_allowed(1);
}
#endif

- (void)applicationDidReceiveMemoryWarning:(UIApplication *)application {
    (void)application;
    [[WAEngine sharedEngine] applicationDidReceiveMemoryWarning];
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    (void)application;
    [[WAEngine sharedEngine] applicationDidEnterBackground];
}

- (void)applicationWillEnterForeground:(UIApplication *)application {
    (void)application;
    [[WAEngine sharedEngine] applicationWillEnterForeground];
}

- (void)applicationWillTerminate:(UIApplication *)application {
    (void)application;
    [[WAEngine sharedEngine] flushAndWait];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_banner release];
    [_link release];
    [_chatsNavigation release];
    [_window release];
    [super dealloc];
}
@end

int main(int argc, char **argv) {
    setenv("CFLOG_FORCE_STDERR", "1", 1);
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    // the jit is chosen once, while javascriptcore starts, and ios allows one executable mapping per process: this
    // comes before anything else. a launch that died here last time starts in the interpreter from now on
    if ([defaults boolForKey:WAJitStartingKey]) {
        NSLog(@"whatsapp: the last launch ended while the jit started, the interpreter runs from now on");
        [defaults setBool:YES forKey:WAJitOffKey];
    }
    [defaults setBool:YES forKey:WAJitStartingKey];
    [defaults synchronize];
    yozora_set_jit_requested([defaults boolForKey:WAJitOffKey] ? 0 : 1);
    yozora_initialize_javascript();
    yozora_jit_info jit;
    yozora_jit_info_read(&jit);
    NSLog(@"whatsapp: jit %s, baseline %d dfg %d regexp %d", jit.compiled ? "built" : "not built", jit.active, jit.dfg, jit.regexp);
    int result = UIApplicationMain(argc, argv, nil, NSStringFromClass([WAAppDelegate class]));
    [pool drain];
    return result;
}
