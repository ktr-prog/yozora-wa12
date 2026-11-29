#import "WAPageController.h"
#import <QuartzCore/QuartzCore.h>
#import "WAEngine.h"
#import "WATheme.h"

@implementation WAPageController

- (id)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self)
        self.title = @"WhatsApp Web";
    return self;
}

- (void)loadView {
    UIView *view = [[[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    view.backgroundColor = [UIColor whiteColor];
    self.view = view;
    _page = [[YZPageView alloc] initWithFrame:view.bounds];
    _page.delegate = self;
    [view addSubview:_page];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                            target:self action:@selector(done)] autorelease];
    self.navigationItem.leftBarButtonItem = [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                                                           target:self action:@selector(reload)] autorelease];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets safe = [WATheme safeInsetsOfView:self.view];
    CGRect bounds = self.view.bounds;
    CGFloat top = [self.topLayoutGuide length];
    _page.frame = CGRectMake(safe.left, top, bounds.size.width - safe.left - safe.right, bounds.size.height - top - safe.bottom);
    [self sizeCore];
}

- (void)sizeCore {
    CGSize size = _page.bounds.size;
    if (size.width < 1 || size.height < 1 || !self.view.window || CGSizeEqualToSize(size, _shownSize))
        return;
    _shownSize = size;
    [[WAEngine sharedEngine] pageWillShowWithSize:size scale:[[UIScreen mainScreen] scale] * _page.rasterFactor];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    _page.core = [WAEngine sharedEngine].core;
    [self sizeCore];
    if (!_link) {
        _link = [[CADisplayLink displayLinkWithTarget:self selector:@selector(frame:)] retain];
        [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self stop];
}

// the display link holds this controller, so it is ended before the controller goes
- (void)stop {
    [_link invalidate];
    [_link release];
    _link = nil;
    [_page resignFirstResponder];
    [_page clearSelection];
    if (!CGSizeEqualToSize(_shownSize, CGSizeZero)) {
        _shownSize = CGSizeZero;
        [[WAEngine sharedEngine] pageDidHide];
    }
}

- (void)frame:(CADisplayLink *)link {
    yozora_core *core = [WAEngine sharedEngine].core;
    if (!core)
        return;
    [_page advanceFlingAtTime:link.timestamp];
    [_page updateInput];
    yozora_scene *scene = yozora_core_take_scene(core);
    if (scene) {
        [_page showScene:scene];
        yozora_scene_release(scene);
    } else
        [_page syncScrollOffset];
    [_page updateSelection];
}

- (void)done {
    [self stop];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)reload {
    [[WAEngine sharedEngine] reloadPage];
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
    _shownSize = CGSizeZero;
    [self sizeCore];
}

- (void)pageView:(YZPageView *)view shareText:(NSString *)text fromRect:(CGRect)rect {
    UIActivityViewController *share = [[[UIActivityViewController alloc] initWithActivityItems:[NSArray arrayWithObject:text] applicationActivities:nil] autorelease];
    share.popoverPresentationController.sourceView = view;
    share.popoverPresentationController.sourceRect = rect;
    [self presentViewController:share animated:YES completion:nil];
}

- (void)dealloc {
    [_link invalidate];
    [_link release];
    _page.delegate = nil;
    _page.core = NULL;
    [_page release];
    [super dealloc];
}
@end
