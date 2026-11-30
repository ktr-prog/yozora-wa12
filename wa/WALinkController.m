#import "WALinkController.h"
#import <QuartzCore/QuartzCore.h>
#import "WAEngine.h"

static UIColor *WAColor(unsigned value) {
    return [UIColor colorWithRed:((value >> 16) & 0xff) / 255.0 green:((value >> 8) & 0xff) / 255.0 blue:(value & 0xff) / 255.0 alpha:1];
}

@implementation WALinkController

- (void)loadView {
    UIView *view = [[[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    view.backgroundColor = [UIColor blackColor];
    self.view = view;
    _scroll = [[UIScrollView alloc] initWithFrame:view.bounds];
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    // the screen stands still: everything fits an iphone 8 in portrait
    _scroll.alwaysBounceVertical = NO;
    _scroll.scrollEnabled = NO;
    _scroll.showsVerticalScrollIndicator = NO;
    [view addSubview:_scroll];

    _title = [[UILabel alloc] init];
    _title.text = @"Link this iPhone";
    _title.font = [UIFont systemFontOfSize:26 weight:UIFontWeightLight];
    _title.textColor = WAColor(0xe9edef);
    _title.textAlignment = NSTextAlignmentCenter;
    [_scroll addSubview:_title];

    // the code stays dark on white: phones read it best that way, and the page draws it so
    _codeFrame = [[UIView alloc] init];
    _codeFrame.backgroundColor = [UIColor whiteColor];
    _codeFrame.layer.cornerRadius = 10;
    [_scroll addSubview:_codeFrame];
    _code = [[UIImageView alloc] init];
    _code.contentMode = UIViewContentModeScaleAspectFit;
    // the modules of the code stay square when the picture is enlarged
    _code.layer.magnificationFilter = kCAFilterNearest;
    [_codeFrame addSubview:_code];
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    _spinner.color = WAColor(0x00a884);
    [_codeFrame addSubview:_spinner];

    _status = [[UILabel alloc] init];
    _status.font = [UIFont systemFontOfSize:15];
    _status.textColor = WAColor(0x8696a0);
    _status.textAlignment = NSTextAlignmentCenter;
    _status.numberOfLines = 0;
    [_scroll addSubview:_status];

    _reload = [[UIButton buttonWithType:UIButtonTypeSystem] retain];
    [_reload setTitle:@"Get a new code" forState:UIControlStateNormal];
    [_reload setTitleColor:WAColor(0x00a884) forState:UIControlStateNormal];
    _reload.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [_reload addTarget:self action:@selector(reloadCode) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:_reload];

    _steps = [[UILabel alloc] init];
    _steps.numberOfLines = 0;
    _steps.font = [UIFont systemFontOfSize:16];
    _steps.textColor = WAColor(0xe9edef);
    _steps.text = @"1.  Open WhatsApp on your phone\n"
                  @"2.  Tap Settings (iPhone) or the menu ⋮ (Android)\n"
                  @"3.  Tap Linked devices, then Link a device\n"
                  @"4.  Point your phone at the code on this screen";
    [_scroll addSubview:_steps];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(engineChanged:) name:WAEngineStateNotification object:nil];
    [self update];
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets safe = UIEdgeInsetsZero;
    if ([self.view respondsToSelector:NSSelectorFromString(@"safeAreaInsets")])
        safe = [[self.view valueForKey:@"safeAreaInsets"] UIEdgeInsetsValue];
    CGFloat width = self.view.bounds.size.width;
    CGFloat column = MIN(width - 48, 420);
    CGFloat left = (width - column) / 2;
    CGFloat y = MAX(safe.top, 0) + 40;
    _title.frame = CGRectMake(left, y, column, 34);
    y += 34 + 24;
    CGFloat side = MAX(MIN(MIN(column, 300), self.view.bounds.size.height - 380), 200);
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
    y += steps.height + MAX(safe.bottom, 20) + 8;
    _scroll.contentSize = CGSizeMake(width, y);
}

- (void)engineChanged:(NSNotification *)note {
    (void)note;
    [self update];
}

- (void)update {
    if (![self isViewLoaded])
        return;
    WAEngine *engine = [WAEngine sharedEngine];
    UIImage *code = engine.qrExpired ? nil : engine.qrImage;
    _code.image = code;
    _code.alpha = code ? 1 : 0;
    if (!code && !engine.qrExpired)
        [_spinner startAnimating];
    else
        [_spinner stopAnimating];
    _status.text = engine.qrExpired ? @"The code has expired." : (code ? @"Scan this code with WhatsApp on your phone." : @"Getting a code…");
    _reload.hidden = !engine.qrExpired;
    [self.view setNeedsLayout];
}

- (void)reloadCode {
    [[WAEngine sharedEngine] reloadQR];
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
    [super dealloc];
}
@end
