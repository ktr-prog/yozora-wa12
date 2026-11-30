#import "WAWebController.h"
#import <QuartzCore/QuartzCore.h>
#import "WAEngine.h"
#import "WALinkController.h"
#import "../app/YZMediaPlayer.h"
#import "../app/YZSheets.h"

// whatsapp's dark ground: the strips the page does not cover (the status bar, the home indicator, the moment before the
// first frame) take it
static UIColor *WAGroundColor(void) {
    return [UIColor colorWithRed:0x11 / 255.0 green:0x1b / 255.0 blue:0x21 / 255.0 alpha:1];
}

static NSString *WALaunchPicturePath(void) {
    NSArray *roots = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
    return [roots count] ? [[roots objectAtIndex:0] stringByAppendingPathComponent:@"last-screen.jpg"] : nil;
}

static UIEdgeInsets WASafeInsets(UIView *view) {
    if ([view respondsToSelector:NSSelectorFromString(@"safeAreaInsets")])
        return [[view valueForKey:@"safeAreaInsets"] UIEdgeInsetsValue];
    return UIEdgeInsetsZero;
}

@implementation WAWebController

- (void)loadView {
    UIView *view = [[[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    view.backgroundColor = WAGroundColor();
    self.view = view;
    _page = [[YZPageView alloc] initWithFrame:view.bounds];
    _page.delegate = self;
    _page.backgroundColor = WAGroundColor();
    [view addSubview:_page];
    _players = [[NSMutableDictionary alloc] init];

    // a swipe from the left edge goes back from a chat to the list, as in the apps of ios
    _edgeSwipe = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(edgeSwiped:)];
    _edgeSwipe.edges = UIRectEdgeLeft;
    _edgeSwipe.delegate = self;
    [view addGestureRecognizer:_edgeSwipe];

    // the last screen of the last time, until the page is up: the app opens on what was left
    NSString *path = WALaunchPicturePath();
    UIImage *picture = path ? [UIImage imageWithContentsOfFile:path] : nil;
    if (picture && [WAEngine sharedEngine].state == WAPageLoading) {
        _launchPicture = [[UIImageView alloc] initWithImage:picture];
        _launchPicture.frame = view.bounds;
        _launchPicture.contentMode = UIViewContentModeScaleAspectFill;
        _launchPicture.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _launchPicture.userInteractionEnabled = YES;
        [view addSubview:_launchPicture];
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [center addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
    [center addObserver:self selector:@selector(engineState:) name:WAEngineStateNotification object:nil];
    [center addObserver:self selector:@selector(fileSaved:) name:WAEngineSavedNotification object:nil];
}

// no status bar: the page has the whole screen, as an app
- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    _page.core = [WAEngine sharedEngine].core;
    [self sizeCore];
    if (!_link) {
        _link = [[CADisplayLink displayLinkWithTarget:self selector:@selector(frame:)] retain];
        [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
    // a page that is up already
    if (_launchPicture && [WAEngine sharedEngine].state != WAPageLoading)
        [self dropLaunchPicture];
    [self showLinkIfNeeded];
    [self performSelector:@selector(dropLaunchPicture) withObject:nil afterDelay:30];
}

#pragma mark layout

// the page under the status bar and above the home indicator and the keyboard: the strips keep the colors of the bars
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutPage];
}

- (void)layoutPage {
    UIEdgeInsets safe = WASafeInsets(self.view);
    CGRect bounds = self.view.bounds;
    CGFloat bottom = MAX(safe.bottom, _keyboard);
    CGRect frame = CGRectMake(safe.left, safe.top, bounds.size.width - safe.left - safe.right, bounds.size.height - safe.top - bottom);
    if (!CGRectEqualToRect(_page.frame, frame))
        _page.frame = frame;
    self.view.backgroundColor = WAGroundColor();
    [self sizeCore];
}

// the core lays out for the size of the page view: the viewport of the page is the screen of the phone
- (void)sizeCore {
    yozora_core *core = [WAEngine sharedEngine].core;
    CGSize size = _page.bounds.size;
    if (!core || size.width < 1 || size.height < 1 || CGSizeEqualToSize(size, _coreSize))
        return;
    _coreSize = size;
    // the page lays itself out above the keyboard: whatsapp keeps its field at the bottom and the header of the chat at the
    // top. revealing the field would scroll the whole page and push the header away
    yozora_core_resize(core, (unsigned)size.width, (unsigned)size.height, (float)([[UIScreen mainScreen] scale] * _page.rasterFactor));
}

- (void)keyboardWillChange:(NSNotification *)note {
    CGRect frame = [[[note userInfo] objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = [self.view convertRect:frame fromView:nil];
    _keyboard = MAX(0, self.view.bounds.size.height - local.origin.y);
    [self layoutPage];
}

- (void)keyboardWillHide:(NSNotification *)note {
    (void)note;
    _keyboard = 0;
    [self layoutPage];
}

#pragma mark the launch picture

- (void)engineState:(NSNotification *)note {
    (void)note;
    if ([WAEngine sharedEngine].state != WAPageLoading)
        // a moment for the first frames of the page to be drawn under the picture
        [self performSelector:@selector(dropLaunchPicture) withObject:nil afterDelay:0.35];
    [self showLinkIfNeeded];
}

// the login screen of the app over the page while the page shows its code, gone with the chats
- (void)showLinkIfNeeded {
    // and from the first frame when nothing is linked, so whatsapp's own login page is never seen
    WAPageState state = [WAEngine sharedEngine].state;
    BOOL wanted = state == WAPageQR || (state == WAPageLoading && ![[NSUserDefaults standardUserDefaults] boolForKey:@"WALinked"]);
    if (wanted && !_link_screen) {
        _link_screen = [[WALinkController alloc] init];
        [self addChildViewController:_link_screen];
        _link_screen.view.frame = self.view.bounds;
        _link_screen.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self.view addSubview:_link_screen.view];
        [_link_screen didMoveToParentViewController:self];
        [_page resignFirstResponder];
    } else if (!wanted && _link_screen) {
        WALinkController *screen = _link_screen;
        _link_screen = nil;
        [screen willMoveToParentViewController:nil];
        [UIView animateWithDuration:0.25 animations:^{ screen.view.alpha = 0; } completion:^(BOOL finished) {
            (void)finished;
            [screen.view removeFromSuperview];
            [screen removeFromParentViewController];
            [screen release];
        }];
    }
    if (_launchPicture)
        [self.view bringSubviewToFront:_launchPicture];
}

// a file of a chat is in Files: a short line at the bottom says so
- (void)fileSaved:(NSNotification *)note {
    NSString *name = [[note userInfo] objectForKey:@"name"];
    // the pictures the person sees are kept quietly, a download is said
    if (![name hasPrefix:@"Downloads/"])
        return;
    UILabel *toast = [[[UILabel alloc] init] autorelease];
    toast.text = [NSString stringWithFormat:@"Saved to Files \u203a YozorWA \u203a Downloads\n%@", [name lastPathComponent]];
    toast.numberOfLines = 2;
    toast.font = [UIFont systemFontOfSize:14];
    toast.textColor = [UIColor colorWithRed:0xe9 / 255.0 green:0xed / 255.0 blue:0xef / 255.0 alpha:1];
    toast.backgroundColor = [UIColor colorWithRed:0x2a / 255.0 green:0x39 / 255.0 blue:0x42 / 255.0 alpha:0.96];
    toast.textAlignment = NSTextAlignmentCenter;
    toast.layer.cornerRadius = 12;
    toast.clipsToBounds = YES;
    CGRect bounds = self.view.bounds;
    CGFloat bottom = MAX(WASafeInsets(self.view).bottom, _keyboard) + 80;
    toast.frame = CGRectMake(24, bounds.size.height - bottom - 56, bounds.size.width - 48, 56);
    toast.alpha = 0;
    [self.view addSubview:toast];
    [UIView animateWithDuration:0.2 animations:^{ toast.alpha = 1; } completion:^(BOOL finished) {
        (void)finished;
        [UIView animateWithDuration:0.3 delay:2.5 options:0 animations:^{ toast.alpha = 0; } completion:^(BOOL gone) {
            (void)gone;
            [toast removeFromSuperview];
        }];
    }];
}

- (void)dropLaunchPicture {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(dropLaunchPicture) object:nil];
    if (!_launchPicture)
        return;
    UIImageView *picture = _launchPicture;
    _launchPicture = nil;
    [UIView animateWithDuration:0.2 animations:^{ picture.alpha = 0; } completion:^(BOOL finished) {
        (void)finished;
        [picture removeFromSuperview];
        [picture release];
    }];
}

- (void)keepLaunchPicture {
    NSString *path = WALaunchPicturePath();
    if (!path || !self.view.window || _launchPicture || [WAEngine sharedEngine].state != WAPageChats)
        return;
    UIGraphicsBeginImageContextWithOptions(self.view.bounds.size, YES, 0);
    [self.view drawViewHierarchyInRect:self.view.bounds afterScreenUpdates:NO];
    UIImage *picture = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    NSData *data = picture ? UIImageJPEGRepresentation(picture, 0.7f) : nil;
    if (data)
        [data writeToFile:path options:NSDataWritingAtomic error:NULL];
}

#pragma mark every frame

- (void)frame:(CADisplayLink *)link {
    yozora_core *core = [WAEngine sharedEngine].core;
    if (!core)
        return;
    yozora_media_request media;
    while (yozora_core_take_media(core, &media))
        [self handleMedia:&media];
    [_page advanceFlingAtTime:link.timestamp];
    [_page updateInput];
    yozora_scene *scene = yozora_core_take_scene(core);
    if (scene) {
        [_page showScene:scene];
        yozora_scene_release(scene);
    } else
        [_page syncScrollOffset];
    // a voice message or a video plays with no full screen player: the page draws its own controls
    [_page showMediaPlayers:[_players allValues] excluding:0];
    [_page updateSelection];
    [self answerControls:core];
}

- (void)handleMedia:(const yozora_media_request *)request {
    yozora_core *core = [WAEngine sharedEngine].core;
    NSNumber *key = [NSNumber numberWithUnsignedInt:request->id];
    YZMediaPlayer *player = [_players objectForKey:key];
    if (request->command == YOZORA_MEDIA_OPEN) {
        [player shutDown];
        player = [[[YZMediaPlayer alloc] initWithRequest:request core:core] autorelease];
        [_players setObject:player forKey:key];
        return;
    }
    [player handleRequest:request];
    // the full screen of a video: the page stays as it was, it plays in place
    if (request->command == YOZORA_MEDIA_FULLSCREEN && request->value > 0)
        yozora_core_media_event(core, request->id, YOZORA_MEDIA_FULLSCREEN_LEFT, 0, 0);
    if (request->command == YOZORA_MEDIA_CLOSE) {
        [player shutDown];
        [_players removeObjectForKey:key];
    }
}

// one question of the page at a time, while no sheet is up: a list of a select, files for an attachment, a date, a color
- (void)answerControls:(yozora_core *)core {
    if (_sheet || _filePicker || self.presentedViewController)
        return;
    CGFloat inset = WASafeInsets(self.view).bottom;
    static yozora_choice *choice;
    if (!choice)
        choice = (yozora_choice *)malloc(sizeof(yozora_choice));
    if (choice && yozora_core_take_choice(core, choice)) {
        NSMutableArray *texts = [NSMutableArray array], *flags = [NSMutableArray array];
        for (int i = 0; i < choice->count; ++i) {
            NSString *text = [NSString stringWithUTF8String:choice->items[i].text];
            [texts addObject:text ? text : @""];
            [flags addObject:[NSNumber numberWithInt:choice->items[i].flags]];
        }
        unsigned identifier = choice->id;
        if (choice->multiple) {
            _sheet = [[YZPickers presentMultipleChoicesInView:self.view title:nil texts:texts flags:flags bottomInset:inset
                                                   completion:^(NSIndexSet *chosen) {
                [_sheet release];
                _sheet = nil;
                int indexes[YOZORA_CHOICE_MAX];
                int count = chosen ? 0 : -1;
                for (NSUInteger index = [chosen firstIndex]; index != NSNotFound && count < YOZORA_CHOICE_MAX; index = [chosen indexGreaterThanIndex:index])
                    indexes[count++] = (int)index;
                yozora_core_choices_respond(core, identifier, indexes, count);
            }] retain];
            return;
        }
        _sheet = [[YZPickers presentChoicesInView:self.view title:nil texts:texts flags:flags selected:choice->selected bottomInset:inset
                                       completion:^(NSInteger index) {
            [_sheet release];
            _sheet = nil;
            yozora_core_choice_respond(core, identifier, (int)index);
        }] retain];
        return;
    }
    yozora_file_request file;
    if (yozora_core_take_files(core, &file)) {
        unsigned identifier = file.id;
        __block YZFilePicker *picker = nil;
        picker = [[YZFilePicker alloc] initWithHost:self accept:[NSString stringWithUTF8String:file.accept] multiple:file.multiple != 0 bottomInset:inset
                                         completion:^(NSArray *paths) {
            if (_filePicker != picker)
                return;
            YZFilePicker *done = _filePicker;
            _filePicker = nil;
            const char *list[64];
            int count = 0;
            for (NSString *path in paths) {
                if (count < 64)
                    list[count++] = [path fileSystemRepresentation];
            }
            yozora_core_files_respond(core, identifier, list, count);
            [done release];
        }];
        _filePicker = picker;
        [picker present];
        return;
    }
    yozora_date_request date;
    if (yozora_core_take_date(core, &date)) {
        unsigned identifier = date.id;
        _sheet = [[YZPickers presentDateInView:self.view type:[NSString stringWithUTF8String:date.type] value:[NSString stringWithUTF8String:date.value]
                                       minimum:date.minimum maximum:date.maximum step:date.step bottomInset:inset
                                    completion:^(NSString *value) {
            [_sheet release];
            _sheet = nil;
            yozora_core_date_respond(core, identifier, [value UTF8String]);
        }] retain];
        return;
    }
    yozora_color_request color;
    if (yozora_core_take_color(core, &color)) {
        unsigned identifier = color.id;
        _sheet = [[YZPickers presentColorInView:self.view value:[NSString stringWithUTF8String:color.value] bottomInset:inset
                                     completion:^(NSString *hex) {
            [_sheet release];
            _sheet = nil;
            yozora_core_color_respond(core, identifier, [hex UTF8String]);
        }] retain];
    }
}

#pragma mark going back

- (void)edgeSwiped:(UIScreenEdgePanGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateEnded)
        return;
    if ([gesture translationInView:self.view].x < 60)
        return;
    [[WAEngine sharedEngine] goBack:nil];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    (void)gestureRecognizer;
    (void)other;
    return YES;
}

#pragma mark the page view

- (void)pageView:(YZPageView *)view tappedAtPoint:(CGPoint)point {
    (void)view;
    yozora_core *core = [WAEngine sharedEngine].core;
    if (core)
        yozora_core_tap(core, (int)point.x, (int)point.y);
}

- (void)pageViewDidScroll:(YZPageView *)view {
    (void)view;
}

- (void)pageViewDidChangeRasterFactor:(YZPageView *)view {
    (void)view;
    _coreSize = CGSizeZero;
    [self sizeCore];
}

- (void)pageView:(YZPageView *)view shareText:(NSString *)text fromRect:(CGRect)rect {
    UIActivityViewController *share = [[[UIActivityViewController alloc] initWithActivityItems:[NSArray arrayWithObject:text] applicationActivities:nil] autorelease];
    share.popoverPresentationController.sourceView = view;
    share.popoverPresentationController.sourceRect = rect;
    [self presentViewController:share animated:YES completion:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_link invalidate];
    [_link release];
    for (YZMediaPlayer *player in [_players allValues])
        [player shutDown];
    [_players release];
    [_sheet release];
    [_filePicker release];
    [_launchPicture release];
    [_link_screen release];
    [_edgeSwipe release];
    _page.delegate = nil;
    _page.core = NULL;
    [_page release];
    [super dealloc];
}
@end
