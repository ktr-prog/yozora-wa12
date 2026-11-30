#if defined(__arm64__)
#import "../core/core/YozoraMetal.h"
#endif
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "WAEngine.h"
#import "WAWebController.h"
#import "../app/YZSettings.h"
#include "yozora_core.h"


@interface WAAppDelegate : UIResponder <UIApplicationDelegate> {
    UIWindow *_window;
    WAWebController *_web;
}
@property(nonatomic, retain) UIWindow *window;
@end

@implementation WAAppDelegate
@synthesize window = _window;

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)options;
    // the sheets and pickers that come from the browser of yozora (files to attach, lists) draw dark like the page
    if ([YZSettings theme] != YZThemeDark)
        [YZSettings setTheme:YZThemeDark];
    self.window = [[[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    self.window.backgroundColor = [UIColor blackColor];
    // the engine first: the screen takes the core when it appears
    NSString *failure = nil;
    BOOL started = [[WAEngine sharedEngine] start:&failure];
    _web = [[WAWebController alloc] init];
    self.window.rootViewController = _web;
    [self.window makeKeyAndVisible];
    if (!started) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"YozorWA did not start" message:failure preferredStyle:UIAlertControllerStyleAlert];
        [_web presentViewController:alert animated:YES completion:nil];
    }
    // whatsapp notifies while the app is hidden, through local notifications and the badge of the icon
    UIUserNotificationType types = UIUserNotificationTypeAlert | UIUserNotificationTypeBadge | UIUserNotificationTypeSound;
    // ios wakes the app now and then: whatsapp syncs in the background and notifies of new messages
    [application setMinimumBackgroundFetchInterval:UIApplicationBackgroundFetchIntervalMinimum];
    [application registerUserNotificationSettings:[UIUserNotificationSettings settingsForTypes:types categories:nil]];
    return YES;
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

- (void)applicationWillResignActive:(UIApplication *)application {
    (void)application;
    // the screen as the person leaves it is the first thing the next start shows
    [_web keepLaunchPicture];
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    (void)application;
    [[WAEngine sharedEngine] applicationDidEnterBackground];
}

- (void)applicationWillEnterForeground:(UIApplication *)application {
    (void)application;
    [[WAEngine sharedEngine] applicationWillEnterForeground];
}

- (void)application:(UIApplication *)application performFetchWithCompletionHandler:(void (^)(UIBackgroundFetchResult result))completion {
    (void)application;
    void (^done)(UIBackgroundFetchResult) = [completion copy];
    [[WAEngine sharedEngine] syncInBackground:^(BOOL notified) {
        done(notified ? UIBackgroundFetchResultNewData : UIBackgroundFetchResultNoData);
        [done release];
    }];
}

- (void)applicationWillTerminate:(UIApplication *)application {
    (void)application;
    [[WAEngine sharedEngine] flushAndWait];
}

- (void)dealloc {
    [_web release];
    [_window release];
    [super dealloc];
}
@end

int main(int argc, char **argv) {
    setenv("CFLOG_FORCE_STDERR", "1", 1);
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    // no jit: a phone without a debugger or trollstore refuses the executable memory, and native webassembly without
    // the jit crashed the interpreter entry. whatsapp gets its webassembly from whatsapp-wasm.user.js (polywasm) instead
    // what the engine says (every request, cache hits and misses, failures) goes to Documents/Logs/engine.log, new at each
    // launch: it is how a start that stops is read
    NSString *documents = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0];
    NSString *logs = [documents stringByAppendingPathComponent:@"Logs"];
    [[NSFileManager defaultManager] createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:NULL];
    if (freopen([[logs stringByAppendingPathComponent:@"engine.log"] fileSystemRepresentation], "w", stderr))
        setvbuf(stderr, NULL, _IOLBF, 0);
    setenv("YOZORA_LOG_REQUESTS", "1", 1);
    yozora_set_jit_requested(0);
    yozora_initialize_javascript();
    int result = UIApplicationMain(argc, argv, nil, NSStringFromClass([WAAppDelegate class]));
    [pool drain];
    return result;
}
