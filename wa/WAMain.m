#if defined(__arm64__)
#import "../core/core/YozoraMetal.h"
#endif
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "WAEngine.h"
#import "WAWebController.h"
#import "../app/YZSettings.h"
#include "yozora_core.h"

// the launch that sets this and does not clear it died while javascriptcore mapped its jit: the next one starts without
static NSString *const WAJitStartingKey = @"WAJitStarting";
static NSString *const WAJitOffKey = @"WAJitOff";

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
    self.window.backgroundColor = [UIColor colorWithRed:0x11 / 255.0 green:0x1b / 255.0 blue:0x21 / 255.0 alpha:1];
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
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    // the jit is chosen once, while javascriptcore starts, and ios allows one executable mapping per process: this
    // comes before anything else. a launch that died here last time starts in the interpreter from now on
    // a new build tries the jit again: the crash that turned it off may be gone, and whatsapp needs it for webassembly
    NSString *build = [NSString stringWithUTF8String:__DATE__ " " __TIME__];
    if (![build isEqualToString:[defaults stringForKey:@"WAJitBuild"]]) {
        [defaults removeObjectForKey:WAJitOffKey];
        [defaults removeObjectForKey:WAJitStartingKey];
        [defaults setObject:build forKey:@"WAJitBuild"];
    }
    if ([defaults boolForKey:WAJitStartingKey]) {
        NSLog(@"whatsapp: the last launch ended while the jit started, the interpreter runs from now on");
        [defaults setBool:YES forKey:WAJitOffKey];
    }
    [defaults setBool:YES forKey:WAJitStartingKey];
    [defaults synchronize];
    yozora_set_jit_requested([defaults boolForKey:WAJitOffKey] ? 0 : 1);
    yozora_initialize_javascript();
    // javascriptcore started: a launch closed later than this is no reason to give the jit up
    [defaults removeObjectForKey:WAJitStartingKey];
    [defaults synchronize];
    int result = UIApplicationMain(argc, argv, nil, NSStringFromClass([WAAppDelegate class]));
    [pool drain];
    return result;
}
