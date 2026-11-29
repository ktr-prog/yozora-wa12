#import "WALinkController.h"
#import <QuartzCore/QuartzCore.h>
#import "WAEngine.h"
#import "WATheme.h"
#import "WAPageController.h"

@implementation WALinkController

- (void)loadView {
    UIView *view = [[[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    view.backgroundColor = [WATheme background];
    self.view = view;
    _scroll = [[UIScrollView alloc] initWithFrame:view.bounds];
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _scroll.alwaysBounceVertical = YES;
    [view addSubview:_scroll];

    _title = [[UILabel alloc] init];
    _title.text = @"Link this iPhone";
    _title.font = [UIFont systemFontOfSize:26 weight:UIFontWeightLight];
    _title.textColor = [UIColor colorWithWhite:0.2 alpha:1];
    _title.textAlignment = NSTextAlignmentCenter;
    [_scroll addSubview:_title];

    _codeFrame = [[UIView alloc] init];
    _codeFrame.backgroundColor = [UIColor whiteColor];
    _codeFrame.layer.borderColor = [UIColor colorWithWhite:0.88 alpha:1].CGColor;
    _codeFrame.layer.borderWidth = 1;
    _codeFrame.layer.cornerRadius = 8;
    [_scroll addSubview:_codeFrame];
    _code = [[UIImageView alloc] init];
    _code.contentMode = UIViewContentModeScaleAspectFit;
    // the modules of the code stay square when the picture is enlarged
    _code.layer.magnificationFilter = kCAFilterNearest;
    [_codeFrame addSubview:_code];
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    _spinner.color = [WATheme accent];
    [_codeFrame addSubview:_spinner];

    _status = [[UILabel alloc] init];
    _status.font = [UIFont systemFontOfSize:15];
    _status.textColor = [WATheme secondaryText];
    _status.textAlignment = NSTextAlignmentCenter;
    _status.numberOfLines = 0;
    [_scroll addSubview:_status];

    _steps = [[UILabel alloc] init];
    _steps.numberOfLines = 0;
    _steps.font = [UIFont systemFontOfSize:16];
    _steps.textColor = [UIColor colorWithWhite:0.25 alpha:1];
    _steps.text = @"1.  Open WhatsApp on your phone\n"
                  @"2.  Tap Settings (iPhone) or the menu ⋮ (Android)\n"
                  @"3.  Tap Linked devices, then Link a device\n"
                  @"4.  Point your phone at the code on this screen";
    [_scroll addSubview:_steps];

    _reload = [[UIButton buttonWithType:UIButtonTypeSystem] retain];
    [_reload setTitle:@"Get a new code" forState:UIControlStateNormal];
    _reload.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [_reload addTarget:self action:@selector(reloadCode) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:_reload];

    _page = [[UIButton buttonWithType:UIButtonTypeSystem] retain];
    [_page setTitle:@"Show the WhatsApp Web page" forState:UIControlStateNormal];
    _page.titleLabel.font = [UIFont systemFontOfSize:15];
    [_page addTarget:self action:@selector(showPage) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:_page];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(engineChanged:) name:WAEngineDidChangeNotification object:nil];
    [self update];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleDefault;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets safe = [WATheme safeInsetsOfView:self.view];
    CGFloat width = self.view.bounds.size.width;
    CGFloat column = MIN(width - 48, 420);
    CGFloat left = (width - column) / 2;
    CGFloat y = MAX(safe.top, 20) + 28;
    _title.frame = CGRectMake(left, y, column, 34);
    y += 34 + 24;
    CGFloat side = MIN(column, 300);
    _codeFrame.frame = CGRectMake((width - side) / 2, y, side, side);
    _code.frame = CGRectInset(_codeFrame.bounds, 14, 14);
    _spinner.center = CGPointMake(side / 2, side / 2);
    y += side + 14;
    CGSize status = [_status sizeThatFits:CGSizeMake(column, CGFLOAT_MAX)];
    _status.frame = CGRectMake(left, y, column, status.height);
    y += status.height + 10;
    _reload.frame = CGRectMake(left, y, column, _reload.hidden ? 0 : 40);
    y += _reload.hidden ? 0 : 48;
    CGSize steps = [_steps sizeThatFits:CGSizeMake(column, CGFLOAT_MAX)];
    _steps.frame = CGRectMake(left, y + 8, column, steps.height);
    y += steps.height + 32;
    _page.frame = CGRectMake(left, y, column, 40);
    y += 40 + MAX(safe.bottom, 20);
    _scroll.contentSize = CGSizeMake(width, y);
}

- (void)engineChanged:(NSNotification *)note {
    (void)note;
    [self update];
}

- (void)showFailure:(NSString *)failure {
    [_startFailure release];
    _startFailure = [failure copy];
    [self update];
}

- (void)update {
    if (![self isViewLoaded])
        return;
    WAEngine *engine = [WAEngine sharedEngine];
    UIImage *code = nil;
    NSString *status = nil;
    BOOL busy = NO;
    BOOL reload = NO;
    switch (engine.phase) {
    case WAPhaseStarting:
    case WAPhaseLoading:
        status = @"Opening WhatsApp Web…";
        busy = YES;
        break;
    case WAPhaseQR:
        code = engine.qrExpired ? nil : engine.qrImage;
        busy = !code && !engine.qrExpired;
        reload = engine.qrExpired;
        status = engine.qrExpired ? @"The code has expired." : @"Scan this code with WhatsApp on your phone.";
        break;
    case WAPhaseSyncing:
        status = @"Linked. Loading your chats…";
        busy = YES;
        break;
    case WAPhaseReady:
        status = @"Linked.";
        break;
    case WAPhaseUnsupported:
        status = @"WhatsApp Web says this browser is not supported. Open the page below to see what it shows.";
        reload = YES;
        break;
    case WAPhaseFailed:
        status = [NSString stringWithFormat:@"WhatsApp Web did not load: %@. Trying again…", engine.failure ? engine.failure : @"no connection"];
        busy = YES;
        reload = YES;
        break;
    }
    if (_startFailure) {
        status = _startFailure;
        busy = NO;
        reload = NO;
    }
    _code.image = code;
    _code.alpha = code ? 1 : 0;
    if (busy)
        [_spinner startAnimating];
    else
        [_spinner stopAnimating];
    _status.text = status;
    _reload.hidden = !reload;
    [self.view setNeedsLayout];
}

- (void)reloadCode {
    WAEngine *engine = [WAEngine sharedEngine];
    if (engine.phase == WAPhaseQR)
        [engine reloadQR];
    else
        [engine reloadPage];
}

- (void)showPage {
    WAPageController *page = [[[WAPageController alloc] init] autorelease];
    UINavigationController *navigation = [[[UINavigationController alloc] initWithRootViewController:page] autorelease];
    [WATheme styleNavigationBar:navigation.navigationBar];
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_scroll release];
    [_title release];
    [_codeFrame release];
    [_code release];
    [_spinner release];
    [_status release];
    [_steps release];
    [_reload release];
    [_page release];
    [_startFailure release];
    [super dealloc];
}
@end
