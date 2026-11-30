#import "WAEngine.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>
#import <SystemConfiguration/SystemConfiguration.h>
#include <netinet/in.h>
#include "webgl/yozora_gl.h"
#include "yozora_userscript.h"
#if defined(__arm64__)
#import "../core/core/YozoraMetal.h"
#endif

NSString *const WAEngineStateNotification = @"WAEngineState";
NSString *const WAEngineSavedNotification = @"WAEngineSaved";

static NSString *const WAAddress = @"https://web.whatsapp.com/";
// the engine is webkit, so the page is told it is safari on a mac: whatsapp serves its full app, the user script fits
// it to the phone
// chrome on a mac: whatsapp offers every feature of the web client to it
static NSString *const WADefaultUserAgent = @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36";
// the last time the document came from the server: the app runs its stored copy and asks for a new one once a day
static NSString *const WARootRefreshKey = @"WARootRefreshed";
// the scripts, styles, fonts and pictures of whatsapp come from these caches after the first start, and its scripts are
// not compiled again
static const unsigned long long WAHTTPCacheBytes = 512ull * 1024 * 1024;
static const unsigned long long WABytecodeCacheBytes = 192ull * 1024 * 1024;
// a document that loaded but shows neither the code nor the chats after this long is loaded again
static const CFTimeInterval WALoadPatience = 180;
// the most a value of the user scripts holds, with room
static const size_t WAValueCapacity = 300 * 1024;

static NSString *WADirectory(NSSearchPathDirectory root, NSString *name, BOOL backup) {
    NSArray *roots = NSSearchPathForDirectoriesInDomains(root, NSUserDomainMask, YES);
    if (![roots count])
        return nil;
    NSString *directory = [[roots objectAtIndex:0] stringByAppendingPathComponent:name];
    NSDictionary *owner = [NSDictionary dictionaryWithObject:[NSNumber numberWithUnsignedLong:0700] forKey:NSFilePosixPermissions];
    NSFileManager *files = [NSFileManager defaultManager];
    NSError *failure = nil;
    if (![files createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:owner error:&failure]) {
        NSLog(@"whatsapp: directory %@ unavailable: %@", name, failure);
        return nil;
    }
    if (!backup)
        [[NSURL fileURLWithPath:directory] setResourceValue:[NSNumber numberWithBool:YES] forKey:NSURLIsExcludedFromBackupKey error:NULL];
    return directory;
}

// the short hash whatsapp-phone.user.js ends the name of a picture with ("WhatsApp <time> 5fa61e.jpg")
static NSString *WAPictureHash(NSString *name) {
    NSString *stem = [name stringByDeletingPathExtension];
    NSRange space = [stem rangeOfString:@" " options:NSBackwardsSearch];
    if (space.location == NSNotFound)
        return nil;
    NSString *hash = [stem substringFromIndex:space.location + 1];
    if ([hash length] != 6 || [hash rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet]].location != NSNotFound)
        return nil;
    return hash;
}

// the hashes of the pictures in Documents/Pictures, read once; the download script gets them too (value "saved") so it
// does not hand a picture over again. touched on the queue of the downloads only
static NSMutableSet *WASavedHashes(void) {
    static NSMutableSet *hashes;
    if (!hashes) {
        hashes = [[NSMutableSet alloc] init];
        NSString *pictures = WADirectory(NSDocumentDirectory, @"Pictures", YES);
        for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:pictures error:NULL]) {
            NSString *hash = WAPictureHash(name);
            if (hash)
                [hashes addObject:hash];
        }
    }
    return hashes;
}

// whether the phone has a way to the internet now (wifi or cellular), without asking a server
static BOOL WAOnline(void) {
    struct sockaddr_in zero;
    memset(&zero, 0, sizeof zero);
    zero.sin_len = sizeof zero;
    zero.sin_family = AF_INET;
    SCNetworkReachabilityRef reachability = SCNetworkReachabilityCreateWithAddress(NULL, (const struct sockaddr *)&zero);
    if (!reachability)
        return YES;
    SCNetworkReachabilityFlags flags = 0;
    BOOL known = SCNetworkReachabilityGetFlags(reachability, &flags);
    CFRelease(reachability);
    if (!known)
        return YES;
    return (flags & kSCNetworkReachabilityFlagsReachable) && !(flags & kSCNetworkReachabilityFlagsConnectionRequired);
}

static UIImage *WAImageFromDataAddress(NSString *address) {
    NSRange comma = [address rangeOfString:@","];
    if (![address hasPrefix:@"data:"] || comma.location == NSNotFound)
        return nil;
    NSData *bytes = [[[NSData alloc] initWithBase64EncodedString:[address substringFromIndex:comma.location + 1]
                                                         options:NSDataBase64DecodingIgnoreUnknownCharacters] autorelease];
    return bytes ? [UIImage imageWithData:bytes] : nil;
}

// the code drawn from its text when the canvas of the page could not be read: square modules, no smoothing
static UIImage *WAImageFromCode(NSString *code) {
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    NSData *bytes = [code dataUsingEncoding:NSISOLatin1StringEncoding allowLossyConversion:YES];
    if (!filter || !bytes)
        return nil;
    [filter setValue:bytes forKey:@"inputMessage"];
    [filter setValue:@"L" forKey:@"inputCorrectionLevel"];
    CIImage *output = [filter outputImage];
    if (!output)
        return nil;
    CIContext *context = [CIContext contextWithOptions:nil];
    CGImageRef small = [context createCGImage:output fromRect:[output extent]];
    if (!small)
        return nil;
    size_t side = CGImageGetWidth(small) * 8;
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef bitmap = CGBitmapContextCreate(NULL, side, side, 8, 0, gray, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    UIImage *image = nil;
    if (bitmap) {
        CGContextSetInterpolationQuality(bitmap, kCGInterpolationNone);
        CGContextDrawImage(bitmap, CGRectMake(0, 0, side, side), small);
        CGImageRef large = CGBitmapContextCreateImage(bitmap);
        if (large) {
            image = [UIImage imageWithCGImage:large];
            CGImageRelease(large);
        }
        CGContextRelease(bitmap);
    }
    CGImageRelease(small);
    return image;
}

static id WAJSON(NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingAllowFragments error:NULL] : nil;
}

static NSString *WALiteral(NSString *text) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:[NSArray arrayWithObject:text ? text : @""] options:0 error:NULL];
    NSString *array = data ? [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease] : nil;
    return [array length] > 2 ? [array substringWithRange:NSMakeRange(1, [array length] - 2)] : @"\"\"";
}

// Documents/Logs/YozorWA.log, in the Files app: what the page wrote to its console and what the app did, for a report.
// at most about a megabyte, the older half goes
static void WALog(NSString *line) {
    static NSString *path;
    static dispatch_queue_t queue;
    if (!path) {
        NSString *folder = WADirectory(NSDocumentDirectory, @"Logs", NO);
        path = folder ? [[folder stringByAppendingPathComponent:@"YozorWA.log"] retain] : nil;
        queue = dispatch_queue_create("whatsapp.log", DISPATCH_QUEUE_SERIAL);
    }
    if (!path || !line)
        return;
    static NSDateFormatter *clock;
    if (!clock) {
        clock = [[NSDateFormatter alloc] init];
        [clock setDateFormat:@"yyyy-MM-dd HH:mm:ss"];
    }
    NSString *text = [NSString stringWithFormat:@"%@ %@\n", [clock stringFromDate:[NSDate date]], line];
    dispatch_async(queue, ^{
        NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!file) {
            [[NSData data] writeToFile:path atomically:NO];
            file = [NSFileHandle fileHandleForWritingAtPath:path];
        }
        unsigned long long size = [file seekToEndOfFile];
        if (size > 1024 * 1024) {
            [file closeFile];
            NSData *all = [NSData dataWithContentsOfFile:path];
            NSData *half = [all subdataWithRange:NSMakeRange([all length] / 2, [all length] - [all length] / 2)];
            [half writeToFile:path atomically:YES];
            file = [NSFileHandle fileHandleForWritingAtPath:path];
            [file seekToEndOfFile];
        }
        [file writeData:[text dataUsingEncoding:NSUTF8StringEncoding]];
        [file closeFile];
    });
}

@interface WAEngine ()
- (void)run:(NSString *)script completion:(void (^)(NSString *answer))completion;
- (void)setState:(WAPageState)state;
@end

@implementation WAEngine
@synthesize core = _core;
@synthesize state = _state;
@synthesize qrImage = _qrImage;
@synthesize qrExpired = _qrExpired;

+ (WAEngine *)sharedEngine {
    static WAEngine *engine;
    if (!engine)
        engine = [[WAEngine alloc] init];
    return engine;
}

- (id)init {
    self = [super init];
    if (!self)
        return nil;
    _queue = dispatch_queue_create("whatsapp.scripts", DISPATCH_QUEUE_SERIAL);
    _popups = [[NSMutableArray alloc] init];
    _backgroundTask = UIBackgroundTaskInvalid;
    _unread = -1;
    return self;
}

#pragma mark start

// the user scripts of the app, installed again at every start so a new app brings its new scripts
- (void)installUserscripts {
    NSString *library = WADirectory(NSLibraryDirectory, @"Userscripts", NO);
    if (!library)
        return;
    [_userscripts release];
    _userscripts = [library copy];
    for (NSString *name in [NSArray arrayWithObjects:@"whatsapp-wasm.user", @"whatsapp-phone.user", @"whatsapp-downloads.user", nil]) {
        NSString *path = [[NSBundle mainBundle] pathForResource:name ofType:@"js"];
        NSData *source = path ? [NSData dataWithContentsOfFile:path] : nil;
        if (!source) {
            NSLog(@"whatsapp: the user script %@ is missing", name);
            continue;
        }
        char identifier[YOZORA_USERSCRIPT_ID_LENGTH + 1] = {0};
        yozora_userscript_status status = yozora_userscripts_install([library fileSystemRepresentation], (const char *)[source bytes], [source length],
                                                                     identifier, sizeof identifier);
        if (status != YOZORA_USERSCRIPT_OK) {
            NSLog(@"whatsapp: the user script %@ was refused (%d)", name, (int)status);
            continue;
        }
        if ([name isEqualToString:@"whatsapp-downloads.user"]) {
            [_downloadScript release];
            _downloadScript = [[NSString alloc] initWithUTF8String:identifier];
            // the pictures already in Files: the script does not hand them over again
            NSData *json = [NSJSONSerialization dataWithJSONObject:[WASavedHashes() allObjects] options:0 error:NULL];
            if (json)
                yozora_userscripts_value_set([library fileSystemRepresentation], identifier, "saved", (const char *)[json bytes], [json length]);
        }
    }
    yozora_userscripts_set_directory([library fileSystemRepresentation]);
    yozora_userscripts_reload();
}

- (BOOL)start:(NSString **)error {
    if (_core)
        return YES;
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *documents = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0];
    NSString *library = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) objectAtIndex:0];
    // the profile of the first versions was in Library: moved once, the login stays
    NSString *profilePath = [documents stringByAppendingPathComponent:@"Profile"];
    NSString *oldProfile = [library stringByAppendingPathComponent:@"WhatsApp"];
    if ([files fileExistsAtPath:oldProfile] && ![files fileExistsAtPath:profilePath])
        [files moveItemAtPath:oldProfile toPath:profilePath error:NULL];
    [files removeItemAtPath:[documents stringByAppendingPathComponent:@"Chats"] error:NULL];
    [files removeItemAtPath:[[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) objectAtIndex:0]
                                stringByAppendingPathComponent:@"YozorWA"] error:NULL];

    char failure[256] = {0};
    NSString *downloads = WADirectory(NSDocumentDirectory, @"Downloads", YES);
    if (downloads)
        yozora_downloads_set_directory([downloads fileSystemRepresentation]);
    // the keys of the linked device and the chats whatsapp synced are in the indexeddb of this profile
    NSString *profile = WADirectory(NSDocumentDirectory, @"Profile", NO);
    if (!profile || !yozora_set_site_data([profile fileSystemRepresentation], failure, sizeof failure))
        NSLog(@"whatsapp: site data in memory only: %s", failure);
    NSString *cache = WADirectory(NSCachesDirectory, @"WhatsAppHTTP", NO);
    if (cache && !yozora_set_http_cache([cache fileSystemRepresentation], WAHTTPCacheBytes, failure, sizeof failure))
        NSLog(@"whatsapp: http cache off: %s", failure);
    NSString *bytecode = WADirectory(NSCachesDirectory, @"WhatsAppBytecode", NO);
    if (bytecode && !yozora_set_bytecode_cache([bytecode fileSystemRepresentation], WABytecodeCacheBytes, failure, sizeof failure))
        NSLog(@"whatsapp: bytecode cache off: %s", failure);

    yozora_options options;
    memset(&options, 0, sizeof options);
    options.javascript = 1;
    options.text_zoom_percent = 100;
    options.block_third_party_cookies = 0;
    options.reduce_motion = 0;
    options.web_fonts = 1;
    options.dark_appearance = 1;
    options.webgl = 0;
    options.external_links = 1;
    yozora_set_options(&options);
    if (yozora_set_user_agent([WADefaultUserAgent UTF8String]) != 0)
        yozora_set_user_agent([WADefaultUserAgent UTF8String]);
    [self installUserscripts];

    NSString *resources = [[NSBundle mainBundle] resourcePath];
    NSString *bundledFonts = [resources stringByAppendingPathComponent:@"fonts"];
    NSString *certificates = [resources stringByAppendingPathComponent:@"ca-bundle.crt"];
    // the copies of the system font of an earlier build
    [[NSFileManager defaultManager] removeItemAtPath:[[NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) objectAtIndex:0]
                                                         stringByAppendingPathComponent:@"Fonts"] error:NULL];
    // the page draws with whatsapp's own fonts, from the cache; Noto Sans is the one the engine needs of its own
    _core = yozora_core_create([bundledFonts fileSystemRepresentation], [certificates fileSystemRepresentation], failure, sizeof failure);
    if (!_core) {
        if (error)
            *error = [NSString stringWithFormat:@"the engine did not start: %s", failure];
        return NO;
    }
    CGRect screen = [[UIScreen mainScreen] bounds];
    yozora_core_resize(_core, (unsigned)screen.size.width, (unsigned)screen.size.height, (float)[[UIScreen mainScreen] scale]);
    [self loadPage];
    _pump = [[NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(pump:) userInfo:nil repeats:YES] retain];
    return YES;
}

// every load that failed, from the network threads: the log shows what an offline start is missing. 300 lines a start
static int WAFailuresLogged;
static void WALoadFailed(const char *line) {
    NSString *text = [[NSString alloc] initWithUTF8String:line ? line : "?"];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (WAFailuresLogged++ < 300)
            WALog([@"load failed: " stringByAppendingString:text ? text : @"?"]);
        [text release];
    });
}

// the app starts like an installed one. the engine keeps every answer of whatsapp (cache first): the document, its
// scripts, styles, fonts and pictures come from the disk however old, the network only for what is not stored. once a
// day with a network the document comes from the server, so a new version of whatsapp comes. offline what is not stored
// fails at once. the profile holds the login and the chats whatsapp synced
- (void)loadPage {
    _online = WAOnline();
    _lastNetworkCheck = CACurrentMediaTime();
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSDate *refreshed = [defaults objectForKey:WARootRefreshKey];
    BOOL fresh = _online && (![refreshed isKindOfClass:[NSDate class]] || -[refreshed timeIntervalSinceNow] > 24 * 3600);
    if (fresh)
        [defaults setObject:[NSDate date] forKey:WARootRefreshKey];
    yozora_set_cache_first(fresh ? 1 : 2);
    WALog(fresh ? @"app: the document comes from the server (once a day)" : @"app: the document comes from the disk");
    WAFailuresLogged = 0;
    yozora_set_load_failure_log(WALoadFailed);
    yozora_set_offline(_online ? 0 : 1);
    yozora_jit_info jit;
    yozora_jit_info_read(&jit);
    WALog([NSString stringWithFormat:@"app: load, %@; jit %s (asked %d, baseline %d, dfg %d, ftl %d)", _online ? @"online" : @"offline",
                                     jit.active ? "on" : "off", jit.requested, jit.active, jit.dfg, jit.ftl]);
    _loadStarted = CACurrentMediaTime();
    char failure[256] = {0};
    if (!yozora_core_load(_core, [WAAddress UTF8String], failure, sizeof failure))
        WALog([NSString stringWithFormat:@"app: load refused: %s", failure]);
}

// the network comes and goes: the engine hears it, whatsapp reconnects on its own
- (void)watchNetwork {
    if (CACurrentMediaTime() - _lastNetworkCheck < 2)
        return;
    _lastNetworkCheck = CACurrentMediaTime();
    BOOL online = WAOnline();
    if (online == _online)
        return;
    _online = online;
    yozora_set_offline(online ? 0 : 1);
    WALog(online ? @"app: the network is back" : @"app: the network is gone");
    // a start without a network that found nothing stored: now the page can come
    if (online && _state == WAPageLoading && yozora_core_state(_core) == YOZORA_LOAD_FAILED)
        [self reloadPage];
}

#pragma mark scripts

// a script in the isolated world of the core: it sees the document the user script changed, not the variables of the
// page. run_script waits for the core thread, so it runs on the queue
- (void)run:(NSString *)script completion:(void (^)(NSString *answer))completion {
    if (!_core || _paused) {
        if (completion)
            completion(nil);
        return;
    }
    yozora_core *core = _core;
    void (^done)(NSString *) = [completion copy];
    dispatch_async(_queue, ^{
        char *answer = yozora_core_run_script(core, [script UTF8String]);
        NSString *text = answer ? [[NSString alloc] initWithUTF8String:answer] : nil;
        free(answer);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done)
                done(text);
            [text release];
            [done release];
        });
    });
}

- (void)goBack:(void (^)(BOOL wentBack))completion {
    void (^done)(BOOL) = [[completion copy] autorelease];
    [self run:@"(function(){var b=document.getElementById('yz-back');if(!b||!document.getElementById('main'))return 'no';b.click();return 'yes';})()"
   completion:^(NSString *answer) {
        if (done)
            done([answer isEqualToString:@"yes"]);
    }];
}

- (void)reloadQR {
    [self run:@"(function(){var h=document.querySelector('[data-ref]');var c=document.querySelector('canvas[aria-label]');var a=h||(c&&c.parentNode);"
              @"var b=a&&(a.querySelector('button')||a.querySelector('[role=\"button\"]'));if(b){b.click();return 'yes';}return 'no';})()"
   completion:^(NSString *answer) {
        if (![answer isEqualToString:@"yes"])
            [self reloadPage];
        else
            _lastProbe = 0;
    }];
}

// while the page starts, every 5 s: the state of the load and whether the core answers a script. a core that does not
// answer is busy in a script of the page (or waits): the log tells it apart from a page that runs and waits for data
- (void)watchStart {
    static CFTimeInterval last, asked;
    static BOOL waiting;
    CFTimeInterval now = CACurrentMediaTime();
    if (_state == WAPageChats || now - last < 5)
        return;
    last = now;
    if (waiting) {
        WALog([NSString stringWithFormat:@"app: the core has not answered for %.0f s (load %d)", now - asked, (int)yozora_core_state(_core)]);
        return;
    }
    waiting = YES;
    asked = now;
    [self run:@"(function(){var a=document.getElementById('app');return document.readyState+', '+document.scripts.length+' scripts, app '+(a?a.childElementCount:-1)+', side '+(!!document.getElementById('side'))+', '+((a&&a.innerText)||'').replace(/\\s+/g,' ').slice(0,60);})()"
   completion:^(NSString *answer) {
        waiting = NO;
        WALog([NSString stringWithFormat:@"app: start %.0f s, load %d, answer in %.1f s: %@", CACurrentMediaTime() - _loadStarted,
                                         (int)yozora_core_state(_core), CACurrentMediaTime() - asked, answer ? answer : @"(none)"]);
    }];
}

- (void)reloadPage {
    if (!_core)
        return;
    [_qrRef release];
    _qrRef = nil;
    [self loadPage];
    [self setState:WAPageLoading];
}

- (void)setState:(WAPageState)state {
    if (state == _state)
        return;
    _state = state;
    WALog([NSString stringWithFormat:@"app: the page shows %@", state == WAPageChats ? @"the chats" : (state == WAPageQR ? @"the login code" : @"nothing yet")]);
    // linked or not, for the next start: the login screen of the app comes at once only when nothing is linked
    if (state != WAPageLoading) {
        [[NSUserDefaults standardUserDefaults] setBool:state == WAPageChats forKey:@"WALinked"];
        [[NSUserDefaults standardUserDefaults] synchronize];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:WAEngineStateNotification object:self];
}

#pragma mark the queues of the core

- (void)pump:(NSTimer *)timer {
    (void)timer;
    if (!_core || _paused)
        return;
    char line[1024];
    while (yozora_core_take_console(_core, line, sizeof line)) {
        // a message once per launch: whatsapp repeats some errors hundreds of times a second, and each line was a
        // file write on the main thread
        static NSMutableSet *seen;
        if (!seen)
            seen = [[NSMutableSet alloc] init];
        NSString *text = [NSString stringWithUTF8String:line];
        if (!text || [seen containsObject:text] || [seen count] > 400)
            continue;
        [seen addObject:text];
        WALog([@"page: " stringByAppendingString:text]);
    }
    [self watchNetwork];
    [self watchStart];
    // the page may show notifications: yes. whatsapp sends them while the app is hidden (the hidden state of the user script)
    yozora_notification_request question;
    while (yozora_core_take_notification_request(_core, &question))
        yozora_core_notification_answer(_core, question.id, 1);
    yozora_notification shown;
    while (yozora_core_take_notification(_core, &shown))
        [self notify:&shown];
    [self takePopups];
    char url[2048];
    int universal = 0;
    while (yozora_core_take_external(_core, url, sizeof url, &universal)) {
        NSURL *address = [NSURL URLWithString:[NSString stringWithUTF8String:url]];
        BOOL opened = address && [[UIApplication sharedApplication] canOpenURL:address];
        if (opened)
            [[UIApplication sharedApplication] openURL:address];
        yozora_core_answer_external(_core, opened);
    }
    yozora_load_state load = yozora_core_state(_core);
    // the page did not come (a network that dropped while it loaded, nothing stored yet): another try in a while
    if (load == YOZORA_LOAD_FAILED && _state != WAPageChats && CACurrentMediaTime() - _loadStarted > 10) {
        [self reloadPage];
        return;
    }
    if (load == YOZORA_LOAD_FAILED && !_loggedFailure) {
        _loggedFailure = YES;
        const char *status = yozora_core_status(_core);
        WALog([NSString stringWithFormat:@"app: the page did not load: %s", status ? status : "?"]);
    } else if (load != YOZORA_LOAD_FAILED)
        _loggedFailure = NO;
    // offline a new load brings nothing new: the page stays and the log tells what it waits for
    if (_online && _state == WAPageLoading && load == YOZORA_LOAD_COMPLETE && CACurrentMediaTime() - _loadStarted > WALoadPatience) {
        NSLog(@"whatsapp: the page did not come up, loading it again");
        [self reloadPage];
        return;
    }
    if (CACurrentMediaTime() - _lastProbe >= (_state == WAPageChats ? 1.5 : 0.6))
        [self probe];
}

// what the page shows (the code, the chats, or not yet), the code as a picture when it changed, the unread count of the
// title ("(3) WhatsApp"); and the files of the download script
- (void)probe {
    if (_probing)
        return;
    _probing = YES;
    _lastProbe = CACurrentMediaTime();
    NSString *script = [NSString stringWithFormat:
        @"(function(){var known=%@;var side=!!document.getElementById('side');var holder=document.querySelector('[data-ref]');"
        @"var canvas=(holder&&holder.querySelector('canvas'))||document.querySelector('canvas[aria-label]');var area=holder||(canvas&&canvas.parentNode);"
        @"var reload=area&&(area.querySelector('button')||area.querySelector('[role=\"button\"]'));var ref=holder?(holder.getAttribute('data-ref')||''):'';"
        @"var png='';if(canvas&&ref!==known){try{png=canvas.toDataURL('image/png');}catch(e){}}"
        @"var m=/^\\((\\d+)\\)/.exec(document.title||'');"
        @"return JSON.stringify({phase:side?'chats':(area?'qr':'loading'),ref:ref,expired:!!reload&&!canvas,png:png,unread:m?+m[1]:0});})()",
        WALiteral(_qrRef)];
    [self run:script completion:^(NSString *answer) {
        _probing = NO;
        NSDictionary *state = WAJSON(answer);
        if (![state isKindOfClass:[NSDictionary class]])
            return;
        NSString *phase = [state objectForKey:@"phase"];
        if ([phase isEqualToString:@"qr"])
            [self takeQR:state];
        if ([phase isEqualToString:@"chats"])
            [self setState:WAPageChats];
        else if ([phase isEqualToString:@"qr"])
            [self setState:WAPageQR];
        NSInteger unread = [[state objectForKey:@"unread"] integerValue];
        if (unread != _unread) {
            _unread = unread;
            UIApplication *application = [UIApplication sharedApplication];
            if ([[application currentUserNotificationSettings] types] & UIUserNotificationTypeBadge)
                application.applicationIconBadgeNumber = unread;
        }
    }];
    [self collectDownloads];
}

- (void)takeQR:(NSDictionary *)state {
    NSString *ref = [state objectForKey:@"ref"];
    NSString *png = [state objectForKey:@"png"];
    BOOL expired = [[state objectForKey:@"expired"] boolValue];
    BOOL changed = expired != _qrExpired;
    _qrExpired = expired;
    if ([ref isKindOfClass:[NSString class]] && ![ref isEqualToString:_qrRef]) {
        UIImage *image = [png isKindOfClass:[NSString class]] && [png length] ? WAImageFromDataAddress(png) : nil;
        if (!image && [ref length])
            image = WAImageFromCode(ref);
        if (image) {
            [_qrImage release];
            _qrImage = [image retain];
            [_qrRef release];
            _qrRef = [ref copy];
            changed = YES;
        }
    }
    if (changed)
        [[NSNotificationCenter defaultCenter] postNotificationName:WAEngineStateNotification object:self];
}

#pragma mark downloads

// a file whatsapp-downloads.user.js handed over: its pieces are values of that script, "dl:<token>:<n>" of base64 and
// "dl:<token>:done" = { name, type, count }. written to Documents/Downloads under its name, the values deleted. the
// reading runs on the queue, a video is many megabytes
- (void)collectDownloads {
    if (_collecting || !_userscripts || !_downloadScript)
        return;
    _collecting = YES;
    NSString *library = [[_userscripts copy] autorelease];
    NSString *script = [[_downloadScript copy] autorelease];
    NSString *downloads = WADirectory(NSDocumentDirectory, @"Downloads", YES);
    NSString *pictures = WADirectory(NSDocumentDirectory, @"Pictures", YES);
    dispatch_async(_queue, ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        NSMutableArray *saved = [NSMutableArray array];
        const char *dir = [library fileSystemRepresentation];
        const char *identifier = [script UTF8String];
        char *keys = (char *)malloc(64 * 1024);
        char *value = (char *)malloc(WAValueCapacity);
        yozora_userscript_status status = YOZORA_USERSCRIPT_OK;
        int count = keys && value ? yozora_userscripts_value_keys(dir, identifier, keys, 64 * 1024, &status) : -1;
        NSArray *names = count > 0 ? [[NSString stringWithUTF8String:keys] componentsSeparatedByString:@"\n"] : [NSArray array];
        for (NSString *key in names) {
            if (![key hasPrefix:@"dl:"] || ![key hasSuffix:@":done"])
                continue;
            NSString *token = [key substringWithRange:NSMakeRange(3, [key length] - 3 - 5)];
            size_t length = 0;
            if (yozora_userscripts_value_get(dir, identifier, [key UTF8String], value, WAValueCapacity, &length) != YOZORA_USERSCRIPT_OK)
                continue;
            NSDictionary *info = WAJSON([[[NSString alloc] initWithBytes:value length:length encoding:NSUTF8StringEncoding] autorelease]);
            NSInteger pieces = [info isKindOfClass:[NSDictionary class]] ? [[info objectForKey:@"count"] integerValue] : 0;
            NSMutableString *base64 = [NSMutableString string];
            BOOL whole = pieces > 0;
            for (NSInteger i = 0; whole && i < pieces; ++i) {
                NSString *part = [NSString stringWithFormat:@"dl:%@:%ld", token, (long)i];
                if (yozora_userscripts_value_get(dir, identifier, [part UTF8String], value, WAValueCapacity, &length) != YOZORA_USERSCRIPT_OK) {
                    whole = NO;
                    break;
                }
                NSString *text = WAJSON([[[NSString alloc] initWithBytes:value length:length encoding:NSUTF8StringEncoding] autorelease]);
                if (![text isKindOfClass:[NSString class]]) {
                    whole = NO;
                    break;
                }
                [base64 appendString:text];
            }
            NSString *folder = [[info objectForKey:@"folder"] isEqual:@"Pictures"] ? pictures : downloads;
            NSData *bytes = whole ? [[[NSData alloc] initWithBase64EncodedString:base64 options:NSDataBase64DecodingIgnoreUnknownCharacters] autorelease] : nil;
            NSString *name = [[[info objectForKey:@"name"] description] lastPathComponent];
            if (![name length] || [name isEqualToString:@"/"])
                name = [NSString stringWithFormat:@"WhatsApp %@", token];
            if (![[name pathExtension] length]) {
                NSString *type = [[info objectForKey:@"type"] description];
                BOOL media = [type hasPrefix:@"image/"] || [type hasPrefix:@"video/"] || [type hasPrefix:@"audio/"];
                NSString *extension = nil;
                if ([type hasPrefix:@"image/jpeg"])
                    extension = @"jpg";
                else if (media)
                    extension = [[type componentsSeparatedByString:@"/"] lastObject];
                if ([extension length])
                    name = [name stringByAppendingPathExtension:extension];
            }
            // a picture already kept (its hash ends the name) is not written again
            NSString *hash = WAPictureHash(name);
            if (hash && [WASavedHashes() containsObject:hash])
                bytes = nil;
            if (bytes && folder) {
                NSString *target = [folder stringByAppendingPathComponent:name];
                for (int n = 2; [[NSFileManager defaultManager] fileExistsAtPath:target]; ++n)
                    target = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ %d.%@", [name stringByDeletingPathExtension], n, [name pathExtension]]];
                if (hash)
                    [WASavedHashes() addObject:hash];
                if ([bytes writeToFile:target atomically:YES])
                    [saved addObject:[NSString stringWithFormat:@"%@/%@", [folder lastPathComponent], [target lastPathComponent]]];
            }
            // written or not usable, the pieces go: a broken file must not be read at every probe
            for (NSInteger i = 0; i < pieces; ++i)
                yozora_userscripts_value_delete(dir, identifier, [[NSString stringWithFormat:@"dl:%@:%ld", token, (long)i] UTF8String]);
            yozora_userscripts_value_delete(dir, identifier, [key UTF8String]);
        }
        free(keys);
        free(value);
        NSArray *done = [saved copy];
        dispatch_async(dispatch_get_main_queue(), ^{
            _collecting = NO;
            for (NSString *name in done)
                WALog([@"app: saved " stringByAppendingString:name]);
            for (NSString *name in done)
                [[NSNotificationCenter defaultCenter] postNotificationName:WAEngineSavedNotification object:self
                                                                  userInfo:[NSDictionary dictionaryWithObject:name forKey:@"name"]];
            [done release];
        });
        [pool drain];
    });
}

#pragma mark notifications and windows

- (void)notify:(const yozora_notification *)shown {
    NSString *title = [NSString stringWithUTF8String:shown->title];
    NSString *body = [NSString stringWithUTF8String:shown->body];
    if ([[UIApplication sharedApplication] applicationState] == UIApplicationStateActive)
        return;
    ++_notified;
    UILocalNotification *note = [[[UILocalNotification alloc] init] autorelease];
    note.alertBody = [body length] ? ([title length] ? [NSString stringWithFormat:@"%@: %@", title, body] : body) : title;
    note.soundName = UILocalNotificationDefaultSoundName;
    [[UIApplication sharedApplication] presentLocalNotificationNow:note];
}

// a link of a message opens as a window: its address goes to safari once the window has one, the window is closed
- (void)takePopups {
    yozora_core *popup;
    while ((popup = yozora_core_take_popup(_core)))
        [_popups addObject:[NSArray arrayWithObjects:[NSValue valueWithPointer:popup], [NSNumber numberWithDouble:CACurrentMediaTime()], nil]];
    for (NSArray *entry in [[_popups copy] autorelease]) {
        yozora_core *window = (yozora_core *)[[entry objectAtIndex:0] pointerValue];
        const char *address = yozora_core_url(window);
        NSString *text = address ? [NSString stringWithUTF8String:address] : nil;
        BOOL usable = [text hasPrefix:@"http"];
        BOOL stale = CACurrentMediaTime() - [[entry objectAtIndex:1] doubleValue] > 8;
        if (!usable && !stale)
            continue;
        if (usable) {
            NSURL *url = [NSURL URLWithString:text];
            if (url)
                [[UIApplication sharedApplication] openURL:url];
        }
        yozora_core_destroy_async(window);
        [_popups removeObject:entry];
    }
}

#pragma mark the life of the app

// whatsapp hears it is hidden: it sends its notifications from now on and leaves new messages unread
- (void)setHidden:(BOOL)hidden {
    [self run:[NSString stringWithFormat:@"(function(){document.documentElement.setAttribute('data-yz-hidden','%d');"
                                         @"document.dispatchEvent(new Event('visibilitychange'));window.dispatchEvent(new Event('%@'));return '';})()",
                                         hidden ? 1 : 0, hidden ? @"blur" : @"focus"]
   completion:nil];
}

- (void)applicationDidEnterBackground {
    UIApplication *application = [UIApplication sharedApplication];
    [self setHidden:YES];
#if defined(__arm64__)
    yozora_metal_set_allowed(0);
#endif
    if (_backgroundTask == UIBackgroundTaskInvalid)
        _backgroundTask = [application beginBackgroundTaskWithExpirationHandler:^{ [self backgroundTimeEnded]; }];
    dispatch_async(_queue, ^{
        yozora_flush_site_data();
        yozora_flush_http_cache();
        yozora_flush_bytecode_cache();
    });
    if (_backgroundTask == UIBackgroundTaskInvalid)
        [self backgroundTimeEnded];
    yozora_gl_set_allowed(0);
}

- (void)syncInBackground:(void (^)(BOOL notified))completion {
    void (^done)(BOOL) = [completion copy];
    if (!_core || !_paused) {
        // already running (the app was just left): the running background task syncs
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            done(NO);
            [done release];
        });
        return;
    }
    WALog(@"app: background sync");
    _paused = NO;
    yozora_set_background(0);
    NSInteger before = _notified;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([[UIApplication sharedApplication] applicationState] == UIApplicationStateBackground && !_paused) {
            _paused = YES;
            yozora_set_background(1);
            dispatch_async(_queue, ^{
                yozora_flush_site_data();
                yozora_flush_http_cache();
            });
        }
        done(_notified != before);
        [done release];
    });
}

- (void)backgroundTimeEnded {
    if (!_paused) {
        _paused = YES;
        yozora_set_background(1);
    }
    if (_backgroundTask != UIBackgroundTaskInvalid) {
        UIBackgroundTaskIdentifier task = _backgroundTask;
        _backgroundTask = UIBackgroundTaskInvalid;
        [[UIApplication sharedApplication] endBackgroundTask:task];
    }
}

- (void)applicationWillEnterForeground {
    yozora_gl_set_allowed(1);
#if defined(__arm64__)
    yozora_metal_set_allowed(1);
#endif
    if (_paused) {
        _paused = NO;
        yozora_set_background(0);
    }
    if (_backgroundTask != UIBackgroundTaskInvalid) {
        UIBackgroundTaskIdentifier task = _backgroundTask;
        _backgroundTask = UIBackgroundTaskInvalid;
        [[UIApplication sharedApplication] endBackgroundTask:task];
    }
    [self setHidden:NO];
}

- (void)applicationDidReceiveMemoryWarning {
    if (_core)
        yozora_core_release_memory(_core);
    yozora_release_memory_async();
#if defined(__arm64__)
    yozora_metal_trim();
#endif
}

- (void)flushAndWait {
    yozora_flush_site_data();
    yozora_flush_http_cache();
    yozora_flush_bytecode_cache();
}

- (void)dealloc {
    [_pump invalidate];
    [_pump release];
    for (NSArray *entry in _popups)
        yozora_core_destroy_async((yozora_core *)[[entry objectAtIndex:0] pointerValue]);
    [_popups release];
    [_qrRef release];
    [_qrImage release];
    [_userscripts release];
    [_downloadScript release];
    if (_core)
        yozora_core_destroy(_core);
    dispatch_release(_queue);
    [super dealloc];
}
@end
