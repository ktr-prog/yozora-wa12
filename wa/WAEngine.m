#import "WAEngine.h"
#import "WAStore.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>
#include "webgl/yozora_gl.h"
#if defined(__arm64__)
#import "../core/core/YozoraMetal.h"
#endif

NSString *const WAEngineDidChangeNotification = @"WAEngineDidChange";
NSString *const WAEngineNewMessagesNotification = @"WAEngineNewMessages";
NSString *const WAChangePhase = @"phase";
NSString *const WAChangeQR = @"qr";
NSString *const WAChangeChats = @"chats";
NSString *const WAChangeChat = @"chat";

static NSString *const WAAddress = @"https://web.whatsapp.com/";
// the page is laid out as on a computer: whatsapp shows the list and the chat side by side from about 900 points,
// and a tall view keeps more rows of its virtual chat list in the document. scale 1, nobody looks at these pixels
static const unsigned WAHiddenWidth = 1100;
static const unsigned WAHiddenHeight = 1800;
// the engine is webkit, so the page is told it is safari on a mac: what it detects is then what it gets
static NSString *const WADefaultUserAgent = @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15";
static const NSUInteger WAMessageLimit = 250;
static const NSUInteger WAConsoleLimit = 200;
// a page whose document is complete but whose app has not come up after this long is loaded again. long, because on an
// a7 in the interpreter the first start of whatsapp takes a minute and more
static const CFTimeInterval WALoadPatience = 180;

static id WAJSON(NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingAllowFragments error:NULL] : nil;
}

// a string as a javascript literal: the json of a one item array without its brackets
static NSString *WALiteral(NSString *text) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:[NSArray arrayWithObject:text ? text : @""] options:0 error:NULL];
    NSString *array = data ? [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease] : nil;
    return [array length] > 2 ? [array substringWithRange:NSMakeRange(1, [array length] - 2)] : @"\"\"";
}

static NSDictionary *WADict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

static NSString *WAString(id value) {
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static BOOL WAOK(id answer) {
    return [[WADict(answer) objectForKey:@"ok"] boolValue];
}

static CGPoint WAPoint(id answer) {
    NSDictionary *point = WADict([WADict(answer) objectForKey:@"point"]);
    return CGPointMake([[point objectForKey:@"x"] floatValue], [[point objectForKey:@"y"] floatValue]);
}

static UIImage *WAImageFromDataAddress(NSString *address) {
    NSRange comma = [address rangeOfString:@","];
    if (![address hasPrefix:@"data:"] || comma.location == NSNotFound)
        return nil;
    NSData *bytes = [[[NSData alloc] initWithBase64EncodedString:[address substringFromIndex:comma.location + 1]
                                                         options:NSDataBase64DecodingIgnoreUnknownCharacters] autorelease];
    return bytes ? [UIImage imageWithData:bytes] : nil;
}

// the code drawn from its text when the picture of the page could not be read: square modules, no smoothing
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

static NSString *WADirectory(NSSearchPathDirectory root, NSString *name) {
    NSArray *roots = NSSearchPathForDirectoriesInDomains(root, NSUserDomainMask, YES);
    if (![roots count])
        return nil;
    NSString *directory = [[roots objectAtIndex:0] stringByAppendingPathComponent:name];
    NSDictionary *owner = [NSDictionary dictionaryWithObject:[NSNumber numberWithUnsignedLong:0700] forKey:NSFilePosixPermissions];
    NSFileManager *files = [NSFileManager defaultManager];
    NSError *failure = nil;
    if (![files createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:owner error:&failure]
        || ![files setAttributes:owner ofItemAtPath:directory error:&failure]) {
        NSLog(@"whatsapp: directory %@ unavailable: %@", name, failure);
        return nil;
    }
    return directory;
}

@interface WAEngine ()
- (void)setPhase:(WAPhase)phase;
- (void)post:(NSString *)what;
- (void)call:(NSString *)expression completion:(void (^)(id answer))completion;
- (void)poll;
@end

@implementation WAEngine
@synthesize core = _core;
@synthesize phase = _phase;
@synthesize failure = _failure;
@synthesize qrImage = _qrImage;
@synthesize qrExpired = _qrExpired;
@synthesize chats = _chats;
@synthesize chat = _chat;
@synthesize wantedChat = _wantedChat;
@synthesize totalUnread = _totalUnread;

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
    _queue = dispatch_queue_create("whatsapp.bridge", DISPATCH_QUEUE_SERIAL);
    _moreChats = [[NSMutableArray alloc] init];
    _lastUnread = [[NSMutableDictionary alloc] init];
    _outbox = [[NSMutableArray alloc] init];
    _images = [[NSCache alloc] init];
    [_images setCountLimit:120];
    _imageWaiters = [[NSMutableDictionary alloc] init];
    _avatarAddresses = [[NSMutableDictionary alloc] init];
    _console = [[NSMutableArray alloc] init];
    _backgroundTask = UIBackgroundTaskInvalid;
    // the chats of the last time, shown before the page is up, and with no connection at all
    _chats = [[[WAStore sharedStore] chats] retain];
    _topChats = [_chats retain];
    return self;
}

- (NSArray *)consoleLines {
    return [[_console copy] autorelease];
}

#pragma mark start

- (BOOL)start:(NSString **)error {
    if (_core)
        return YES;
    NSString *bridge = [[NSBundle mainBundle] pathForResource:@"wa-bridge" ofType:@"js"];
    _library = [[NSString alloc] initWithContentsOfFile:bridge encoding:NSUTF8StringEncoding error:NULL];
    if (!_library) {
        if (error)
            *error = @"wa-bridge.js is missing from the app";
        return NO;
    }
    // a log out that the page could not finish asked for an empty profile at this launch, before the core opens it
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *documents = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) objectAtIndex:0];
    NSString *profilePath = [documents stringByAppendingPathComponent:@"Profile"];
    NSFileManager *files = [NSFileManager defaultManager];
    // the profile lived in Library before the app showed its folder in the Files app: moved once, the login stays
    NSString *library = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) objectAtIndex:0];
    NSString *oldProfile = [library stringByAppendingPathComponent:@"WhatsApp"];
    if ([files fileExistsAtPath:oldProfile] && ![files fileExistsAtPath:profilePath])
        [files moveItemAtPath:oldProfile toPath:profilePath error:NULL];
    if ([defaults boolForKey:@"WAWipeProfile"]) {
        [files removeItemAtPath:profilePath error:NULL];
        [defaults removeObjectForKey:@"WAWipeProfile"];
        [defaults synchronize];
    }
    char failure[256] = {0};
    NSString *downloads = WADirectory(NSDocumentDirectory, @"Downloads");
    if (downloads)
        yozora_downloads_set_directory([downloads fileSystemRepresentation]);
    // the keys of the linked device live in indexeddb and local storage: without this directory every launch is a new login
    NSString *profile = WADirectory(NSDocumentDirectory, @"Profile");
    // the keys of the linked device: in the Files app with the rest, never in a backup of the phone
    if (profile)
        [[NSURL fileURLWithPath:profile] setResourceValue:[NSNumber numberWithBool:YES] forKey:NSURLIsExcludedFromBackupKey error:NULL];
    if (!profile || !yozora_set_site_data([profile fileSystemRepresentation], failure, sizeof failure))
        NSLog(@"whatsapp: site data in memory only: %s", failure);
    NSString *cache = WADirectory(NSCachesDirectory, @"WhatsAppHTTP");
    if (cache && !yozora_set_http_cache([cache fileSystemRepresentation], 48 * 1024 * 1024, failure, sizeof failure))
        NSLog(@"whatsapp: http cache off: %s", failure);
    NSString *bytecode = WADirectory(NSCachesDirectory, @"WhatsAppBytecode");
    if (bytecode && !yozora_set_bytecode_cache([bytecode fileSystemRepresentation], 48 * 1024 * 1024, failure, sizeof failure))
        NSLog(@"whatsapp: bytecode cache off: %s", failure);

    yozora_options options;
    memset(&options, 0, sizeof options);
    options.javascript = 1;
    options.text_zoom_percent = 100;
    options.block_third_party_cookies = 0;
    // the page runs its animation frames at 30 a second: half the work for pixels nobody sees
    options.reduce_motion = 1;
    options.web_fonts = 1;
    // the page is never on the screen, light keeps the login code as it was scanned: dark modules on white
    options.dark_appearance = 0;
    options.webgl = 0;
    // links are opened by the native screens, the page never sends the person to another app
    options.external_links = 0;
    yozora_set_options(&options);
    yozora_set_economy_raster(1);
    NSString *agent = [defaults stringForKey:@"WAUserAgent"];
    if (yozora_set_user_agent([([agent length] ? agent : WADefaultUserAgent) UTF8String]) != 0)
        yozora_set_user_agent([WADefaultUserAgent UTF8String]);

    NSString *resources = [[NSBundle mainBundle] resourcePath];
    _core = yozora_core_create([[resources stringByAppendingPathComponent:@"fonts"] fileSystemRepresentation],
                               [[resources stringByAppendingPathComponent:@"ca-bundle.crt"] fileSystemRepresentation],
                               failure, sizeof failure);
    if (!_core) {
        if (error)
            *error = [NSString stringWithFormat:@"the engine did not start: %s", failure];
        return NO;
    }
    yozora_core_resize(_core, WAHiddenWidth, WAHiddenHeight, 1.0f);
    if (!yozora_core_load(_core, [WAAddress UTF8String], failure, sizeof failure)) {
        if (error)
            *error = [NSString stringWithUTF8String:failure];
        return NO;
    }
    [self setPhase:WAPhaseLoading];
    _pump = [[NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(pump:) userInfo:nil repeats:YES] retain];
    return YES;
}

#pragma mark state

- (void)post:(NSString *)what {
    [[NSNotificationCenter defaultCenter] postNotificationName:WAEngineDidChangeNotification object:self
                                                      userInfo:[NSDictionary dictionaryWithObject:what forKey:@"what"]];
}

- (void)setPhase:(WAPhase)phase {
    if (phase == _phase)
        return;
    NSLog(@"whatsapp: phase %d -> %d", (int)_phase, (int)phase);
    _phase = phase;
    _phaseSince = CACurrentMediaTime();
    [self post:WAChangePhase];
}

- (void)setFailure:(NSString *)failure {
    [failure retain];
    [_failure release];
    _failure = failure;
}

#pragma mark the bridge

// the bridge, then one expression of it: the core runs the script in the isolated world and hands back a json text.
// run_script waits for the core thread, so it runs on the queue and never on the main thread
- (void)call:(NSString *)expression completion:(void (^)(id answer))completion {
    if (!_core || _paused || !_library) {
        if (completion)
            completion(nil);
        return;
    }
    NSString *script = [NSString stringWithFormat:@"%@\n(function(){try{return JSON.stringify(%@);}catch(e){return JSON.stringify({error:String(e)});}})()",
                        _library, expression];
    yozora_core *core = _core;
    void (^done)(id) = [completion copy];
    dispatch_async(_queue, ^{
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        char *answer = yozora_core_run_script(core, [script UTF8String]);
        NSString *text = answer ? [NSString stringWithUTF8String:answer] : nil;
        free(answer);
        id json = [WAJSON(text) retain];
        NSString *problem = [[WAString([WADict(json) objectForKey:@"error"]) copy] autorelease];
        if (problem)
            NSLog(@"whatsapp: bridge %@: %@", [expression length] > 60 ? [expression substringToIndex:60] : expression, problem);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done)
                done(json);
            [json release];
            [done release];
        });
        [pool drain];
    });
}

- (void)refreshNow {
    _lastPoll = 0;
    [self poll];
}

// four times a second: what the core queued for the interface. the page is read less often, see interval
- (void)pump:(NSTimer *)timer {
    (void)timer;
    if (!_core || _paused)
        return;
    // nobody draws these, but a scene left in the core holds its tiles
    yozora_scene *scene = yozora_core_take_scene(_core);
    if (scene)
        yozora_scene_release(scene);
    char line[1024];
    while (yozora_core_take_console(_core, line, sizeof line)) {
        NSString *text = [NSString stringWithUTF8String:line];
        if (!text)
            continue;
        [_console addObject:text];
        if ([_console count] > WAConsoleLimit)
            [_console removeObjectAtIndex:0];
    }
    // the page may ask to show notifications: yes, the native screens tell new messages themselves, so what the page
    // shows is only drained
    yozora_notification_request question;
    while (yozora_core_take_notification_request(_core, &question))
        yozora_core_notification_answer(_core, question.id, 1);
    yozora_notification shown;
    while (yozora_core_take_notification(_core, &shown)) {
    }
    // a link of a message opened as a window: the native screens open links in safari, the window is closed
    yozora_core *popup;
    while ((popup = yozora_core_take_popup(_core)))
        yozora_core_destroy_async(popup);
    yozora_load_state state = yozora_core_state(_core);
    if (state == YOZORA_LOAD_FAILED) {
        const char *status = yozora_core_status(_core);
        [self setFailure:status ? [NSString stringWithUTF8String:status] : @"the page did not load"];
        if (_phase != WAPhaseFailed) {
            [self setPhase:WAPhaseFailed];
            [self performSelector:@selector(reloadPage) withObject:nil afterDelay:8];
        }
        return;
    }
    if ((_phase == WAPhaseLoading || _phase == WAPhaseStarting) && state == YOZORA_LOAD_COMPLETE && CACurrentMediaTime() - _phaseSince > WALoadPatience) {
        NSLog(@"whatsapp: still loading after %.0f s, loading again", WALoadPatience);
        [self reloadPage];
        return;
    }
    CFTimeInterval interval = 1.0;
    if (_wantedChat)
        interval = 0.8;
    else if (_phase == WAPhaseReady)
        interval = 1.5;
    if ([[UIApplication sharedApplication] applicationState] != UIApplicationStateActive)
        interval = 4.0;
    if (CACurrentMediaTime() - _lastPoll >= interval)
        [self poll];
}

- (void)poll {
    if (_polling || _busy > 0 || !_core || _paused)
        return;
    _polling = YES;
    _lastPoll = CACurrentMediaTime();
    BOOL wantMessages = _wantedChat != nil;
    NSString *options = [NSString stringWithFormat:@"{chats:true,messages:%@,limit:%lu,knownRef:%@}",
                         wantMessages ? @"true" : @"false", (unsigned long)WAMessageLimit, WALiteral(_qrRef)];
    [self call:[NSString stringWithFormat:@"WA.snapshot(%@)", options] completion:^(id answer) {
        _polling = NO;
        [self takeSnapshot:WADict(answer)];
    }];
}

- (void)takeSnapshot:(NSDictionary *)snapshot {
    if (!snapshot)
        return;
    NSString *phase = WAString([snapshot objectForKey:@"phase"]);
    _qrAnswers = [phase isEqualToString:@"qr"] ? _qrAnswers + 1 : 0;
    if ([phase isEqualToString:@"qr"]) {
        [self takeQR:WADict([snapshot objectForKey:@"qr"])];
        // a linked phone sees the code only when whatsapp ended the link (logged out on the phone, two weeks unused):
        // the code has to stand for a few answers before the saved chats of that account go
        WAStore *store = [WAStore sharedStore];
        if (store.linked && _qrAnswers >= 3) {
            NSLog(@"whatsapp: the page asks for a new login, the saved chats go");
            [store forgetEverything];
            [_lastUnread removeAllObjects];
            [_moreChats removeAllObjects];
            [_topChats release];
            _topChats = nil;
            [_chats release];
            _chats = [[NSArray alloc] init];
            [self post:WAChangeChats];
        }
        if (!store.linked)
            [self setPhase:WAPhaseQR];
    } else if ([phase isEqualToString:@"syncing"]) {
        // the code was scanned: linked from here on, the chat screens come up while the page syncs
        [WAStore sharedStore].linked = YES;
        [self setPhase:WAPhaseSyncing];
    }
    else if ([phase isEqualToString:@"unsupported"])
        [self setPhase:WAPhaseUnsupported];
    else if ([phase isEqualToString:@"loading"]) {
        // the moment between two screens of the page reads as loading: a linked page keeps its screens, a log out or
        // a new login shows its code in the next answers
        if (_phase != WAPhaseReady)
            [self setPhase:WAPhaseLoading];
    } else if ([phase isEqualToString:@"ready"]) {
        [WAStore sharedStore].linked = YES;
        [self setPhase:WAPhaseReady];
        NSDictionary *chats = WADict([snapshot objectForKey:@"chats"]);
        if (chats)
            [self takeChats:chats];
        NSString *open = WAString([snapshot objectForKey:@"open"]);
        [open retain];
        [_openName release];
        _openName = open;
        NSDictionary *chat = WADict([snapshot objectForKey:@"chat"]);
        // a chat is shown only once the page has it open, the list of the chat before stays out
        if (_wantedChat && chat && [[chat objectForKey:@"name"] isEqual:_wantedChat] && ![chat isEqual:_chat]) {
            [chat retain];
            [_chat release];
            _chat = chat;
            // kept under the name of the row the person tapped, which is the name the chat screen asks the store for
            if ([[chat objectForKey:@"items"] count] && [_requestedChat length]) {
                NSMutableDictionary *saved = [[chat mutableCopy] autorelease];
                [saved setObject:_requestedChat forKey:@"name"];
                [[WAStore sharedStore] saveChat:saved];
            }
            [self post:WAChangeChat];
        }
    }
}

- (void)takeQR:(NSDictionary *)qr {
    if (!qr)
        return;
    NSString *ref = WAString([qr objectForKey:@"ref"]);
    BOOL expired = [[qr objectForKey:@"expired"] boolValue];
    NSString *png = WAString([qr objectForKey:@"png"]);
    BOOL changed = expired != _qrExpired;
    _qrExpired = expired;
    if (ref && ![ref isEqualToString:_qrRef]) {
        UIImage *image = [png length] ? WAImageFromDataAddress(png) : nil;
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
        [self post:WAChangeQR];
}

// the rows the page has in its document now. with the side bar at its top they are the head of the list, rows read
// while it was scrolled down for more are kept after them until the head has them too
- (void)takeChats:(NSDictionary *)answer {
    NSArray *list = [answer objectForKey:@"list"];
    if (![list isKindOfClass:[NSArray class]])
        return;
    BOOL top = [[answer objectForKey:@"scrolled"] intValue] < 40;
    if (top) {
        [list retain];
        [_topChats release];
        _topChats = list;
    }
    NSMutableSet *known = [NSMutableSet set];
    for (NSDictionary *chat in _topChats)
        [known addObject:[chat objectForKey:@"name"]];
    NSMutableArray *more = [NSMutableArray array];
    NSMutableSet *inMore = [NSMutableSet set];
    for (NSDictionary *chat in _moreChats) {
        NSString *name = [chat objectForKey:@"name"];
        if (![known containsObject:name] && ![inMore containsObject:name]) {
            [more addObject:chat];
            [inMore addObject:name];
        }
    }
    if (!top) {
        for (NSDictionary *chat in list) {
            NSString *name = [chat objectForKey:@"name"];
            if ([known containsObject:name] || [inMore containsObject:name])
                continue;
            [more addObject:chat];
            [inMore addObject:name];
        }
    }
    [_moreChats setArray:more];
    NSArray *all = [(_topChats ? _topChats : [NSArray array]) arrayByAddingObjectsFromArray:_moreChats];
    if ([all isEqual:_chats])
        return;
    [self noticeNewMessages:all];
    [all retain];
    [_chats release];
    _chats = all;
    if ([_topChats count])
        [[WAStore sharedStore] saveChats:_chats];
    [self post:WAChangeChats];
}

// more unread messages in a chat than at the last look: the person hears of it unless the chat is on the screen
- (void)noticeNewMessages:(NSArray *)chats {
    BOOL first = [_lastUnread count] == 0;
    NSInteger total = 0;
    for (NSDictionary *chat in chats) {
        NSString *name = [chat objectForKey:@"name"];
        NSInteger unread = [[chat objectForKey:@"unread"] integerValue];
        total += [[chat objectForKey:@"muted"] boolValue] ? 0 : unread;
        NSInteger before = [[_lastUnread objectForKey:name] integerValue];
        [_lastUnread setObject:[NSNumber numberWithInteger:unread] forKey:name];
        if (first || unread <= before || [[chat objectForKey:@"muted"] boolValue])
            continue;
        BOOL onScreen = [name isEqual:_wantedChat] && [[UIApplication sharedApplication] applicationState] == UIApplicationStateActive;
        if (onScreen)
            continue;
        NSDictionary *info = [NSDictionary dictionaryWithObjectsAndKeys:name, @"name",
                              [chat objectForKey:@"preview"] ? [chat objectForKey:@"preview"] : @"", @"preview",
                              [NSNumber numberWithInteger:unread], @"count", nil];
        [[NSNotificationCenter defaultCenter] postNotificationName:WAEngineNewMessagesNotification object:self userInfo:info];
    }
    _totalUnread = total;
}

#pragma mark chats

- (void)openChat:(NSDictionary *)chat completion:(void (^)(BOOL opened))completion {
    NSString *name = [chat objectForKey:@"name"];
    if (![name length]) {
        if (completion)
            completion(NO);
        return;
    }
    [_wantedChat release];
    _wantedChat = [name copy];
    [_requestedChat release];
    _requestedChat = [name copy];
    [_chat release];
    _chat = nil;
    [self post:WAChangeChat];
    if ([name isEqual:_openName]) {
        [self call:@"WA.newest()" completion:nil];
        [self refreshNow];
        if (completion)
            completion(YES);
        return;
    }
    ++_busy;
    [self tryOpen:name at:[chat objectForKey:@"at"] attempt:0 completion:completion];
}

static BOOL WASameName(NSString *one, NSString *other) {
    if (![one length] || ![other length])
        return NO;
    return [one isEqual:other] || [one localizedCaseInsensitiveContainsString:other] || [other localizedCaseInsensitiveContainsString:one];
}

// three ways to open a row, in turn until one works: a tap of the core where the row is (a real click for the page),
// script events on the innermost box of the row, the row focused and enter pressed. a row out of the document is scrolled
// to first. the chat is open when the page marks the row selected, its header shows the name, or a chat other than the
// one before came up
- (void)tryOpen:(NSString *)name at:(NSNumber *)at attempt:(int)attempt completion:(void (^)(BOOL opened))completion {
    void (^done)(BOOL) = [[completion copy] autorelease];
    void (^finish)(BOOL) = ^(BOOL opened) {
        --_busy;
        [self refreshNow];
        if (done)
            done(opened);
    };
    if (![name isEqual:_wantedChat] || attempt > 11 || !_core || _phase != WAPhaseReady) {
        finish(NO);
        return;
    }
    NSString *expression = [NSString stringWithFormat:@"WA.chatTarget(%@,%d)", WALiteral(name), [at intValue]];
    [self call:expression completion:^(id answer) {
        NSDictionary *target = WADict(answer);
        if (!WAOK(target)) {
            if ([[target objectForKey:@"retry"] boolValue]) {
                // the row comes into the document a moment after the scroll, the busy count stays with the retry
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [self tryOpen:name at:at attempt:attempt + 1 completion:done];
                });
                return;
            }
            finish(NO);
            return;
        }
        NSString *before = [[WAString([target objectForKey:@"before"]) copy] autorelease];
        int way = attempt % 3;
        void (^check)(void) = ^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self call:@"WA.openState()" completion:^(id state) {
                    NSDictionary *now = WADict(state);
                    NSString *open = WAString([now objectForKey:@"open"]);
                    BOOL hasMain = [[now objectForKey:@"hasMain"] boolValue];
                    BOOL opened = hasMain && ([WAString([now objectForKey:@"selected"]) isEqual:name]
                                              || WASameName(WAString([now objectForKey:@"header"]), name)
                                              || ([open length] && ![open isEqual:before]));
                    NSLog(@"whatsapp: open way %d: main %d selected %d header %d", way, hasMain,
                          [WAString([now objectForKey:@"selected"]) isEqual:name], WASameName(WAString([now objectForKey:@"header"]), name));
                    if (opened && [name isEqual:_wantedChat]) {
                        [_openName release];
                        _openName = [([open length] ? open : name) copy];
                        // the snapshots name the chat as openName of the bridge: the chat screen follows that name
                        [_wantedChat release];
                        _wantedChat = [_openName copy];
                        finish(YES);
                        return;
                    }
                    [self tryOpen:name at:at attempt:attempt + 1 completion:done];
                }];
            });
        };
        if (way == 0) {
            CGPoint point = WAPoint(target);
            yozora_core_tap(_core, (int)point.x, (int)point.y);
            check();
        } else {
            NSString *call = [NSString stringWithFormat:@"WA.%@(%@)", way == 1 ? @"clickChat" : @"keyChat", WALiteral(name)];
            [self call:call completion:^(id fired) {
                (void)fired;
                check();
            }];
        }
    }];
}

- (void)leaveChat {
    BOOL wasOpen = _wantedChat != nil;
    [_wantedChat release];
    _wantedChat = nil;
    [_chat release];
    _chat = nil;
    if (!wasOpen || _phase != WAPhaseReady)
        return;
    [self call:@"WA.closeChat()" completion:^(id answer) {
        (void)answer;
        [self refreshNow];
    }];
}

- (void)loadOlderMessages {
    [self call:@"WA.older()" completion:^(id answer) {
        (void)answer;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self refreshNow]; });
    }];
}

- (void)loadMoreChats {
    if (_busy > 0 || _phase != WAPhaseReady)
        return;
    ++_busy;
    [self call:@"WA.moreChats()" completion:^(id answer) {
        (void)answer;
        // the virtual list draws the new rows a moment after the scroll
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self call:@"WA.snapshot({chats:true})" completion:^(id snapshot) {
                NSDictionary *chats = WADict([WADict(snapshot) objectForKey:@"chats"]);
                if (chats)
                    [self takeChats:chats];
                [self call:@"WA.chatsTop()" completion:^(id top) {
                    (void)top;
                    --_busy;
                }];
            }];
        });
    }];
}

#pragma mark sending

- (void)sendText:(NSString *)text completion:(void (^)(BOOL sent))completion {
    NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![trimmed length] || !_core) {
        if (completion)
            completion(NO);
        return;
    }
    void (^done)(BOOL) = [[completion copy] autorelease];
    if (!done)
        done = ^(BOOL sent) { (void)sent; };
    [_outbox addObject:[NSArray arrayWithObjects:trimmed, done, nil]];
    [self sendNext];
}

- (void)sendNext {
    if (_sending || ![_outbox count])
        return;
    _sending = YES;
    ++_busy;
    NSArray *job = [[[_outbox objectAtIndex:0] retain] autorelease];
    [_outbox removeObjectAtIndex:0];
    NSString *text = [job objectAtIndex:0];
    void (^done)(BOOL) = (void (^)(BOOL))[job objectAtIndex:1];
    void (^finish)(BOOL) = [[^(BOOL sent) {
        _sending = NO;
        --_busy;
        done(sent);
        [self refreshNow];
        [self sendNext];
    } copy] autorelease];
    [self call:@"WA.composer()" completion:^(id answer) {
        if (!WAOK(answer) || !_core) {
            finish(NO);
            return;
        }
        // the focus a script gave is enough for the core to type into; a page that wants a click gets one
        if (yozora_core_input_kind(_core) == YOZORA_INPUT_NONE) {
            CGPoint point = WAPoint(answer);
            yozora_core_tap(_core, (int)point.x, (int)point.y);
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self typeLines:[text componentsSeparatedByString:@"\n"] index:0 completion:finish];
        });
    }];
}

// typed as the keyboard would: each line as text, a line break between them, the return key at the end sends
- (void)typeLines:(NSArray *)lines index:(NSUInteger)index completion:(void (^)(BOOL sent))finish {
    if (!_core) {
        finish(NO);
        return;
    }
    if (index >= [lines count]) {
        [self pressReturnWithCompletion:finish];
        return;
    }
    NSString *line = [lines objectAtIndex:index];
    if ([line length] && !yozora_core_insert_text(_core, [line UTF8String])) {
        NSLog(@"whatsapp: the field of the page is not focused, the text was not typed");
        finish(NO);
        return;
    }
    if (index + 1 >= [lines count]) {
        [self typeLines:lines index:index + 1 completion:finish];
        return;
    }
    [self call:@"WA.lineBreak()" completion:^(id answer) {
        (void)answer;
        [self typeLines:lines index:index + 1 completion:finish];
    }];
}

- (void)pressReturnWithCompletion:(void (^)(BOOL sent))finish {
    [self call:@"WA.composerText()" completion:^(id typed) {
        if (![[WADict(typed) objectForKey:@"text"] length] || !_core) {
            finish(NO);
            return;
        }
        yozora_core_insert_text(_core, "\n");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self call:@"WA.composerText()" completion:^(id left) {
                if (![[WADict(left) objectForKey:@"text"] length]) {
                    finish(YES);
                    return;
                }
                // the return key made a new line instead: the send button of the page
                [self call:@"WA.clickSend()" completion:^(id clicked) {
                    (void)clicked;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [self call:@"WA.composerText()" completion:^(id after) {
                            finish(![[WADict(after) objectForKey:@"text"] length]);
                        }];
                    });
                }];
            }];
        });
    }];
}

#pragma mark login

- (void)reloadQR {
    [self call:@"WA.reloadQR()" completion:^(id answer) {
        if (!WAOK(answer))
            [self reloadPage];
        else
            [self refreshNow];
    }];
}

- (void)reloadPage {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reloadPage) object:nil];
    if (!_core)
        return;
    char failure[256] = {0};
    [self setFailure:nil];
    [_qrRef release];
    _qrRef = nil;
    if (!yozora_core_load(_core, [WAAddress UTF8String], failure, sizeof failure))
        NSLog(@"whatsapp: reload refused: %s", failure);
    _phase = WAPhaseStarting;
    [self setPhase:WAPhaseLoading];
}

- (void)logOut:(void (^)(BOOL done))completion {
    void (^done)(BOOL) = [[completion copy] autorelease];
    ++_busy;
    [self logOutStep:0 completion:^(BOOL finished) {
        --_busy;
        if (!finished) {
            // the next launch starts from an empty profile, the page could not log itself out
            [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"WAWipeProfile"];
            [[NSUserDefaults standardUserDefaults] synchronize];
            yozora_clear_site_data();
        }
        [self leaveChat];
        [[WAStore sharedStore] forgetEverything];
        [_lastUnread removeAllObjects];
        [_moreChats removeAllObjects];
        [_topChats release];
        _topChats = nil;
        [_chats release];
        _chats = [[NSArray alloc] init];
        [self post:WAChangeChats];
        [self refreshNow];
        if (done)
            done(finished);
    }];
}

- (void)logOutStep:(int)attempt completion:(void (^)(BOOL finished))completion {
    void (^done)(BOOL) = [[completion copy] autorelease];
    if (attempt > 8) {
        done(NO);
        return;
    }
    [self call:@"WA.logOutStep()" completion:^(id answer) {
        NSString *step = WAString([WADict(answer) objectForKey:@"step"]);
        if ([step isEqualToString:@"done"]) {
            done(YES);
            return;
        }
        if (!step || [step isEqualToString:@"none"]) {
            done(NO);
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(([step isEqualToString:@"confirm"] ? 2.5 : 0.6) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self logOutStep:attempt + 1 completion:done];
        });
    }];
}

#pragma mark pictures

- (void)imageForMessage:(NSString *)identifier completion:(void (^)(UIImage *image))completion {
    if (![identifier length])
        return;
    UIImage *cached = [_images objectForKey:identifier];
    if (!cached) {
        cached = [[WAStore sharedStore] pictureOfMessage:identifier];
        if (cached)
            [_images setObject:cached forKey:identifier];
    }
    if (cached) {
        completion(cached);
        return;
    }
    if (_phase != WAPhaseReady) {
        completion(nil);
        return;
    }
    NSMutableArray *waiters = [_imageWaiters objectForKey:identifier];
    void (^done)(UIImage *) = [[completion copy] autorelease];
    if (waiters) {
        [waiters addObject:done];
        return;
    }
    [_imageWaiters setObject:[NSMutableArray arrayWithObject:done] forKey:identifier];
    NSString *expression = [NSString stringWithFormat:@"WA.image(%@,%d)", WALiteral(identifier), (int)(240 * [[UIScreen mainScreen] scale])];
    [self call:expression completion:^(id answer) {
        UIImage *image = WAImageFromDataAddress(WAString([WADict(answer) objectForKey:@"data"]));
        if (image) {
            [_images setObject:image forKey:identifier];
            [[WAStore sharedStore] savePicture:image ofMessage:identifier];
        }
        NSArray *list = [[[_imageWaiters objectForKey:identifier] retain] autorelease];
        [_imageWaiters removeObjectForKey:identifier];
        for (id waiter in list)
            ((void (^)(UIImage *))waiter)(image);
    }];
}

// the pictures of the chats are on the servers of whatsapp under signed addresses that need no cookie. the address changes,
// the picture is kept under the name of the chat
- (void)avatarOfChat:(NSDictionary *)chat completion:(void (^)(UIImage *image))completion {
    NSString *name = [chat objectForKey:@"name"];
    NSString *address = [chat objectForKey:@"avatar"];
    if (![name isKindOfClass:[NSString class]] || ![name length]) {
        completion(nil);
        return;
    }
    NSString *key = [@"avatar:" stringByAppendingString:name];
    UIImage *cached = [_images objectForKey:key];
    if (!cached) {
        cached = [[WAStore sharedStore] avatarOfChat:name];
        if (cached)
            [_images setObject:cached forKey:key];
    }
    NSURL *url = [address isKindOfClass:[NSString class]] && [address length] ? [NSURL URLWithString:address] : nil;
    BOOL fresh = [[_avatarAddresses objectForKey:name] isEqual:address];
    if (cached)
        completion(cached);
    // a known picture is fetched again once per launch, when its address changed
    if (!url || ![[url scheme] isEqualToString:@"https"] || fresh || _phase != WAPhaseReady) {
        if (!cached)
            completion(nil);
        return;
    }
    [_avatarAddresses setObject:address forKey:name];
    void (^done)(UIImage *) = [[completion copy] autorelease];
    NSCache *images = _images;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        (void)response;
        (void)error;
        UIImage *image = data ? [UIImage imageWithData:data] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!image)
                return;
            [images setObject:image forKey:key];
            [[WAStore sharedStore] saveAvatar:image ofChat:name];
            done(image);
        });
    }];
    [task resume];
}

- (void)diagnose:(void (^)(NSString *report))completion {
    void (^done)(NSString *) = [[completion copy] autorelease];
    [self call:@"WA.diagnose()" completion:^(id answer) {
        NSString *text = WAString([WADict(answer) objectForKey:@"text"]);
        done([NSString stringWithFormat:@"phase %d linked %d chats %lu\n%@", (int)_phase, [WAStore sharedStore].linked,
                                        (unsigned long)[_chats count], text ? text : @"(the page did not answer)"]);
    }];
}

#pragma mark the life of the app

// the system gives a hidden app some minutes: the page keeps receiving and the unread counts become notifications.
// then the core thread holds still until the app is back
- (void)applicationDidEnterBackground {
    UIApplication *application = [UIApplication sharedApplication];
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
    // last: the system takes the graphics chip back soon after this returns, gl calls of the page wait from here
    yozora_gl_set_allowed(0);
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
    [self refreshNow];
}

- (void)applicationDidReceiveMemoryWarning {
    [_images removeAllObjects];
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
    if (_core)
        yozora_core_destroy(_core);
    dispatch_release(_queue);
    [_library release];
    [_failure release];
    [_qrRef release];
    [_qrImage release];
    [_topChats release];
    [_moreChats release];
    [_chats release];
    [_chat release];
    [_openName release];
    [_wantedChat release];
    [_requestedChat release];
    [_lastUnread release];
    [_outbox release];
    [_images release];
    [_imageWaiters release];
    [_avatarAddresses release];
    [_console release];
    [super dealloc];
}
@end
