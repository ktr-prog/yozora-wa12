#import "WAChatController.h"
#import <QuartzCore/QuartzCore.h>
#import "WAEngine.h"
#import "WATheme.h"
#import "WAStore.h"

static const CGFloat WABubblePadding = 8;
static const CGFloat WAMetaHeight = 15;
static const CGFloat WAPictureWidth = 230;

static UIFont *WATextFont(void) {
    return [UIFont systemFontOfSize:16];
}

static UIFont *WASmallFont(void) {
    return [UIFont systemFontOfSize:12];
}

static UIFont *WASenderFont(void) {
    return [UIFont boldSystemFontOfSize:13];
}

static CGSize WAMeasure(NSString *text, UIFont *font, CGFloat width) {
    if (![text length])
        return CGSizeZero;
    CGRect box = [text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                    options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                 attributes:[NSDictionary dictionaryWithObject:font forKey:NSFontAttributeName] context:nil];
    return CGSizeMake(ceil(box.size.width), ceil(box.size.height));
}

// what stands in the bubble for what the native screens do not play: the page shows the real thing
static NSString *WAKindText(NSString *kind) {
    if ([kind isEqualToString:@"voice"])
        return @"\U0001F3A4 Voice message";
    if ([kind isEqualToString:@"video"])
        return @"\U0001F3A5 Video";
    if ([kind isEqualToString:@"document"])
        return @"\U0001F4C4 Document";
    if ([kind isEqualToString:@"location"])
        return @"\U0001F4CD Location";
    if ([kind isEqualToString:@"deleted"])
        return @"\U0001F6AB This message was deleted";
    if ([kind isEqualToString:@"other"])
        return @"Message not shown here, open the web page from the menu";
    return nil;
}

static NSString *WAStatusText(NSString *status) {
    if ([status isEqualToString:@"pending"])
        return @" \U0001F552";
    if ([status isEqualToString:@"sent"])
        return @" ✓";
    if ([status isEqualToString:@"delivered"] || [status isEqualToString:@"read"])
        return @" ✓✓";
    return @"";
}

/* where the parts of one bubble go for a width of the table */
typedef struct {
    CGRect bubble;
    CGRect sender;
    CGRect quote;
    CGRect picture;
    CGRect text;
    CGRect meta;
    CGFloat height;
} WABubbleLayout;

static WABubbleLayout WALayoutItem(NSDictionary *item, CGFloat width, BOOL showSender, CGSize picture) {
    WABubbleLayout layout;
    memset(&layout, 0, sizeof layout);
    if ([[item objectForKey:@"type"] isEqualToString:@"note"]) {
        CGSize size = WAMeasure([item objectForKey:@"text"], WASmallFont(), width - 80);
        layout.bubble = CGRectMake((width - size.width - 20) / 2, 6, size.width + 20, size.height + 10);
        layout.text = CGRectMake(10, 5, size.width, size.height);
        layout.height = size.height + 22;
        return layout;
    }
    BOOL mine = [[item objectForKey:@"mine"] boolValue];
    CGFloat limit = floor(width * 0.78) - WABubblePadding * 2;
    NSString *kind = [item objectForKey:@"kind"];
    NSString *body = [item objectForKey:@"text"];
    NSString *caption = [item objectForKey:@"caption"];
    NSString *shown = [body length] ? body : (WAKindText(kind) ? WAKindText(kind) : caption);
    if ([kind isEqualToString:@"image"])
        shown = caption;
    CGFloat inner = 0;
    CGFloat y = WABubblePadding - 2;
    NSString *sender = showSender ? [item objectForKey:@"sender"] : nil;
    if ([sender length]) {
        CGSize size = WAMeasure(sender, WASenderFont(), limit);
        layout.sender = CGRectMake(WABubblePadding, y, MIN(size.width, limit), 17);
        inner = MAX(inner, layout.sender.size.width);
        y += 19;
    }
    NSString *quote = [item objectForKey:@"quote"];
    if ([quote length]) {
        CGSize size = WAMeasure(quote, WASmallFont(), limit - 16);
        CGFloat height = MIN(size.height, 48) + 10;
        layout.quote = CGRectMake(WABubblePadding, y, MAX(size.width + 16, 120), height);
        inner = MAX(inner, layout.quote.size.width);
        y += height + 4;
    }
    if ([kind isEqualToString:@"image"]) {
        CGFloat side = MIN(WAPictureWidth, limit);
        CGFloat height = picture.width > 0 ? floor(side * MIN(picture.height / picture.width, 1.4)) : side * 0.75;
        layout.picture = CGRectMake(WABubblePadding - 4, y, side + 8, height);
        inner = MAX(inner, side);
        y += height + 4;
    }
    NSString *meta = [NSString stringWithFormat:@"%@%@", [item objectForKey:@"time"] ? [item objectForKey:@"time"] : @"",
                      mine ? WAStatusText([item objectForKey:@"status"]) : @""];
    CGSize metaSize = WAMeasure(meta, WASmallFont(), limit);
    if ([shown length]) {
        CGSize size = WAMeasure(shown, WATextFont(), limit);
        layout.text = CGRectMake(WABubblePadding, y, size.width, size.height);
        inner = MAX(inner, size.width);
        y += size.height;
    }
    inner = MAX(inner, metaSize.width);
    layout.meta = CGRectMake(WABubblePadding + inner - metaSize.width, y + 1, metaSize.width, WAMetaHeight);
    y += WAMetaHeight + WABubblePadding - 4;
    CGFloat bubbleWidth = inner + WABubblePadding * 2;
    CGFloat x = mine ? width - bubbleWidth - 10 : 10;
    layout.bubble = CGRectMake(x, 2, bubbleWidth, y);
    layout.height = y + 4;
    return layout;
}

/* one message or one note of the chat */
@interface WAMessageCell : UITableViewCell {
@public
    UIView *_bubble;
    UILabel *_sender;
    UIView *_quoteBox;
    UILabel *_quote;
    UIImageView *_picture;
    UITextView *_text;
    UILabel *_meta;
    UILabel *_note;
}
- (void)showItem:(NSDictionary *)item layout:(WABubbleLayout)layout picture:(UIImage *)picture;
@end

@implementation WAMessageCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (!self)
        return nil;
    self.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _bubble = [[UIView alloc] init];
    _bubble.layer.cornerRadius = 9;
    _bubble.layer.shadowColor = [UIColor blackColor].CGColor;
    _bubble.layer.shadowOpacity = 0.25f;
    _bubble.layer.shadowOpacity = 0.08f;
    _bubble.layer.shadowOffset = CGSizeMake(0, 1);
    _bubble.layer.shadowRadius = 0.5f;
    [self.contentView addSubview:_bubble];
    _sender = [[UILabel alloc] init];
    _sender.font = WASenderFont();
    [_bubble addSubview:_sender];
    _quoteBox = [[UIView alloc] init];
    _quoteBox.backgroundColor = [UIColor colorWithWhite:0 alpha:0.22f];
    _quoteBox.layer.cornerRadius = 6;
    _quoteBox.layer.borderColor = [WATheme accent].CGColor;
    [_bubble addSubview:_quoteBox];
    _quote = [[UILabel alloc] init];
    _quote.font = WASmallFont();
    _quote.textColor = [WATheme secondaryText];
    _quote.numberOfLines = 3;
    [_quoteBox addSubview:_quote];
    _picture = [[UIImageView alloc] init];
    _picture.contentMode = UIViewContentModeScaleAspectFill;
    _picture.clipsToBounds = YES;
    _picture.layer.cornerRadius = 6;
    _picture.backgroundColor = [WATheme field];
    [_bubble addSubview:_picture];
    _text = [[UITextView alloc] init];
    _text.editable = NO;
    _text.scrollEnabled = NO;
    _text.backgroundColor = [UIColor clearColor];
    _text.textContainerInset = UIEdgeInsetsZero;
    _text.textContainer.lineFragmentPadding = 0;
    _text.dataDetectorTypes = UIDataDetectorTypeLink | UIDataDetectorTypePhoneNumber;
    _text.font = WATextFont();
    _text.linkTextAttributes = [NSDictionary dictionaryWithObject:[WATheme readTicks] forKey:NSForegroundColorAttributeName];
    [_bubble addSubview:_text];
    _meta = [[UILabel alloc] init];
    _meta.font = WASmallFont();
    _meta.textColor = [WATheme secondaryText];
    _meta.textAlignment = NSTextAlignmentRight;
    [_bubble addSubview:_meta];
    _note = [[UILabel alloc] init];
    _note.font = WASmallFont();
    _note.numberOfLines = 0;
    _note.textAlignment = NSTextAlignmentCenter;
    _note.textColor = [WATheme secondaryText];
    [_bubble addSubview:_note];
    return self;
}

- (void)showItem:(NSDictionary *)item layout:(WABubbleLayout)layout picture:(UIImage *)picture {
    BOOL note = [[item objectForKey:@"type"] isEqualToString:@"note"];
    BOOL mine = [[item objectForKey:@"mine"] boolValue];
    _bubble.frame = layout.bubble;
    _bubble.backgroundColor = note ? [WATheme noteBubble] : (mine ? [WATheme ownBubble] : [WATheme otherBubble]);
    _note.hidden = !note;
    _sender.hidden = note || CGRectIsEmpty(layout.sender);
    _quoteBox.hidden = note || CGRectIsEmpty(layout.quote);
    _picture.hidden = note || CGRectIsEmpty(layout.picture);
    _text.hidden = note || CGRectIsEmpty(layout.text);
    _meta.hidden = note;
    if (note) {
        _note.text = [item objectForKey:@"text"];
        _note.frame = layout.text;
        return;
    }
    NSString *sender = [item objectForKey:@"sender"];
    _sender.text = sender;
    _sender.textColor = [UIColor colorWithHue:(CGFloat)([sender hash] % 360) / 360.0f saturation:0.55f brightness:0.95f alpha:1];
    _sender.frame = layout.sender;
    _quoteBox.frame = layout.quote;
    _quote.text = [item objectForKey:@"quote"];
    _quote.frame = CGRectInset(_quoteBox.bounds, 8, 5);
    _picture.frame = layout.picture;
    _picture.image = picture;
    NSString *kind = [item objectForKey:@"kind"];
    NSString *body = [item objectForKey:@"text"];
    NSString *shown = [body length] ? body : (WAKindText(kind) ? WAKindText(kind) : [item objectForKey:@"caption"]);
    if ([kind isEqualToString:@"image"])
        shown = [item objectForKey:@"caption"];
    _text.text = shown;
    _text.font = WATextFont();
    _text.textColor = [kind isEqualToString:@"deleted"] || (![body length] && WAKindText(kind)) ? [WATheme secondaryText] : [WATheme primaryText];
    _text.frame = layout.text;
    NSString *status = [item objectForKey:@"status"];
    NSString *time = [item objectForKey:@"time"] ? [item objectForKey:@"time"] : @"";
    NSString *ticks = mine ? WAStatusText(status) : @"";
    NSMutableAttributedString *meta = [[[NSMutableAttributedString alloc] initWithString:[time stringByAppendingString:ticks]] autorelease];
    if ([status isEqualToString:@"read"] && [ticks length])
        [meta addAttribute:NSForegroundColorAttributeName value:[WATheme readTicks] range:NSMakeRange([time length], [ticks length])];
    _meta.attributedText = meta;
    _meta.frame = layout.meta;
}

- (void)dealloc {
    [_bubble release];
    [_sender release];
    [_quoteBox release];
    [_quote release];
    [_picture release];
    [_text release];
    [_meta release];
    [_note release];
    [super dealloc];
}
@end

@implementation WAChatController

- (id)initWithChat:(NSDictionary *)chat {
    self = [super initWithNibName:nil bundle:nil];
    if (!self)
        return nil;
    _chatInfo = [chat retain];
    _name = [[chat objectForKey:@"name"] copy];
    _items = [[NSArray alloc] init];
    _pending = [[NSMutableArray alloc] init];
    _pictures = [[NSMutableDictionary alloc] init];
    _asked = [[NSMutableSet alloc] init];
    self.hidesBottomBarWhenPushed = YES;
    return self;
}

- (void)loadView {
    UIView *view = [[[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
    view.backgroundColor = [WATheme chatBackground];
    self.view = view;
    _table = [[UITableView alloc] initWithFrame:view.bounds style:UITableViewStylePlain];
    _table.dataSource = self;
    _table.delegate = self;
    _table.backgroundColor = [WATheme chatBackground];
    _table.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    _table.allowsSelection = NO;
    [_table registerClass:[WAMessageCell class] forCellReuseIdentifier:@"message"];
    [view addSubview:_table];

    _composer = [[UIView alloc] init];
    _composer.backgroundColor = [WATheme bar];
    UIView *line = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, view.bounds.size.width, 0.5f)] autorelease];
    line.backgroundColor = [WATheme separator];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_composer addSubview:line];
    _field = [[UITextView alloc] init];
    _field.font = [UIFont systemFontOfSize:17];
    _field.layer.cornerRadius = 18;
    _field.layer.borderWidth = 0;
    _field.backgroundColor = [WATheme field];
    _field.textColor = [WATheme primaryText];
    _field.keyboardAppearance = UIKeyboardAppearanceDark;
    _field.tintColor = [WATheme accent];
    _field.textContainerInset = UIEdgeInsetsMake(8, 10, 8, 10);
    _field.delegate = self;
    _field.scrollsToTop = NO;
    [_composer addSubview:_field];
    _placeholder = [[UILabel alloc] init];
    _placeholder.text = @"Message";
    _placeholder.font = _field.font;
    _placeholder.textColor = [WATheme secondaryText];
    [_field addSubview:_placeholder];
    _send = [[UIButton buttonWithType:UIButtonTypeSystem] retain];
    [_send setTitle:@"Send" forState:UIControlStateNormal];
    [_send setTitleColor:[WATheme accent] forState:UIControlStateNormal];
    [_send setTitleColor:[WATheme secondaryText] forState:UIControlStateDisabled];
    _send.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    [_send addTarget:self action:@selector(sendTapped) forControlEvents:UIControlEventTouchUpInside];
    _send.enabled = NO;
    [_composer addSubview:_send];
    [view addSubview:_composer];

    _opening = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    _opening.hidesWhenStopped = YES;
    [view addSubview:_opening];

    UIView *titleView = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, 220, 40)] autorelease];
    _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 2, 220, 20)];
    _titleLabel.font = [UIFont boldSystemFontOfSize:16];
    _titleLabel.textColor = [WATheme primaryText];
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.text = _name;
    _titleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [titleView addSubview:_titleLabel];
    _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 22, 220, 16)];
    _subtitleLabel.font = [UIFont systemFontOfSize:12];
    _subtitleLabel.textColor = [WATheme secondaryText];
    _subtitleLabel.textAlignment = NSTextAlignmentCenter;
    _subtitleLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [titleView addSubview:_subtitleLabel];
    self.navigationItem.titleView = titleView;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(engineChanged:) name:WAEngineDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [center addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
    [center addObserver:self selector:@selector(phaseChanged:) name:WAEngineDidChangeNotification object:nil];
    // the messages of the last time at once, the page brings the new ones when it has the chat open
    NSDictionary *saved = [[WAStore sharedStore] chatNamed:_name];
    if (saved)
        [self takeChat:saved live:NO];
    else
        [_opening startAnimating];
    [self openLive];
}

// the chat opened in the page, once the page is up: offline the saved messages stay on the screen
- (void)openLive {
    WAEngine *engine = [WAEngine sharedEngine];
    if (_openingNow || _opened)
        return;
    if (engine.phase != WAPhaseReady) {
        _subtitleLabel.text = @"waiting for network…";
        return;
    }
    _openingNow = YES;
    _subtitleLabel.text = @"connecting…";
    [self retain];
    [engine openChat:_chatInfo completion:^(BOOL opened) {
        _openingNow = NO;
        _opened = opened;
        if (!opened) {
            [_opening stopAnimating];
            _subtitleLabel.text = [_items count] ? @"saved messages, could not reach the chat" : @"could not open this chat";
        }
        [self release];
    }];
}

- (void)phaseChanged:(NSNotification *)note {
    if ([[[note userInfo] objectForKey:@"what"] isEqualToString:WAChangePhase] && self.navigationController.topViewController == self)
        [self openLive];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // back from the page: the engine reads this chat again
    WAEngine *engine = [WAEngine sharedEngine];
    if (_opened && !engine.wantedChat)
        [engine openChat:_chatInfo completion:nil];
    else if (engine.chat)
        [self takeEngineChat];
    else
        [self openLive];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_field resignFirstResponder];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutComposerAnimated:NO];
}

- (void)layoutComposerAnimated:(BOOL)animated {
    CGRect bounds = self.view.bounds;
    UIEdgeInsets safe = [WATheme safeInsetsOfView:self.view];
    CGFloat bottom = MAX(_keyboard, safe.bottom);
    CGFloat sendWidth = 60;
    CGFloat fieldWidth = bounds.size.width - safe.left - safe.right - 16 - sendWidth;
    CGSize fits = [_field sizeThatFits:CGSizeMake(fieldWidth, CGFLOAT_MAX)];
    CGFloat fieldHeight = MIN(MAX(fits.height, 36), 120);
    _field.scrollEnabled = fits.height > 120;
    CGFloat height = fieldHeight + 12;
    CGRect composer = CGRectMake(0, bounds.size.height - bottom - height, bounds.size.width, height + bottom);
    void (^place)(void) = ^{
        _composer.frame = composer;
        _field.frame = CGRectMake(safe.left + 8, 6, fieldWidth, fieldHeight);
        _placeholder.frame = CGRectMake(15, 8, fieldWidth - 30, 20);
        _send.frame = CGRectMake(safe.left + 8 + fieldWidth, 6 + fieldHeight - 36, sendWidth, 36);
        CGFloat top = _table.contentInset.top;
        _table.frame = CGRectMake(0, 0, bounds.size.width, composer.origin.y);
        _table.contentInset = UIEdgeInsetsMake(top, 0, 4, 0);
        _opening.center = CGPointMake(bounds.size.width / 2, composer.origin.y / 2);
    };
    if (animated)
        [UIView animateWithDuration:0.25 animations:place];
    else
        place();
}

#pragma mark the keyboard

- (void)keyboardWillChange:(NSNotification *)note {
    CGRect frame = [[[note userInfo] objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = [self.view convertRect:frame fromView:nil];
    CGFloat covered = MAX(0, self.view.bounds.size.height - local.origin.y);
    BOOL atBottom = [self nearBottom];
    _keyboard = covered;
    [self layoutComposerAnimated:YES];
    if (atBottom)
        [self scrollToBottomAnimated:YES];
}

- (void)keyboardWillHide:(NSNotification *)note {
    (void)note;
    _keyboard = 0;
    [self layoutComposerAnimated:YES];
}

#pragma mark the messages

- (void)engineChanged:(NSNotification *)note {
    if (![[[note userInfo] objectForKey:@"what"] isEqualToString:WAChangeChat])
        return;
    [self takeEngineChat];
}

- (void)takeEngineChat {
    // the engine keeps the chat of this screen only, under the name its header has
    NSDictionary *chat = [WAEngine sharedEngine].chat;
    if (!chat || self.navigationController.topViewController != self)
        return;
    _opened = YES;
    [self takeChat:chat live:YES];
}

- (void)takeChat:(NSDictionary *)chat live:(BOOL)live {
    // a chat the page is still filling has no rows yet: the saved ones stay until it has
    if (live && ![[chat objectForKey:@"items"] count] && [_items count])
        return;
    [_opening stopAnimating];
    // online, typing, last seen: only what the page says now, a saved one is old
    NSString *status = [chat objectForKey:@"status"];
    if (live)
        _subtitleLabel.text = [status length] && ![status isEqualToString:_name] ? status : @"";
    NSArray *items = [chat objectForKey:@"items"];
    if (![items isKindOfClass:[NSArray class]])
        return;
    // a group shows who wrote: there the names of the senders differ from the name of the chat
    BOOL group = NO;
    for (NSDictionary *item in items) {
        NSString *sender = [item objectForKey:@"sender"];
        if (![[item objectForKey:@"mine"] boolValue] && [sender length] && ![sender isEqualToString:_name]) {
            group = YES;
            break;
        }
    }
    _group = group;
    [self showItems:items];
}

- (void)showItems:(NSArray *)items {
    BOOL atBottom = [self nearBottom] || ![_items count];
    NSString *firstBefore = [_items count] ? [[_items objectAtIndex:0] objectForKey:@"id"] : nil;
    CGFloat heightBefore = _table.contentSize.height;
    CGFloat offsetBefore = _table.contentOffset.y;
    [items retain];
    [_items release];
    _items = items;
    [_table reloadData];
    [_table layoutIfNeeded];
    BOOL prepended = NO;
    if (firstBefore && [_items count]) {
        NSString *firstNow = [[_items objectAtIndex:0] objectForKey:@"id"];
        prepended = ![firstNow isEqual:firstBefore];
    }
    if (prepended && _loadingOlder) {
        // older messages came above: what the person was reading stays where it was
        _table.contentOffset = CGPointMake(0, offsetBefore + _table.contentSize.height - heightBefore);
        _loadingOlder = NO;
    } else if (atBottom)
        [self scrollToBottomAnimated:NO];
}

- (BOOL)nearBottom {
    CGFloat visible = _table.bounds.size.height - _table.contentInset.bottom;
    return _table.contentOffset.y + visible >= _table.contentSize.height - 80;
}

- (void)scrollToBottomAnimated:(BOOL)animated {
    NSInteger rows = [_table numberOfRowsInSection:0];
    if (rows > 0)
        [_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:rows - 1 inSection:0] atScrollPosition:UITableViewScrollPositionBottom animated:animated];
}

- (CGSize)pictureSizeFor:(NSDictionary *)item {
    UIImage *picture = [_pictures objectForKey:[item objectForKey:@"id"]];
    return picture ? picture.size : CGSizeZero;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return (NSInteger)([_items count] + [_pending count]);
}

- (NSDictionary *)itemAt:(NSIndexPath *)indexPath {
    NSUInteger row = (NSUInteger)indexPath.row;
    return row < [_items count] ? [_items objectAtIndex:row] : [_pending objectAtIndex:row - [_items count]];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *item = [self itemAt:indexPath];
    return WALayoutItem(item, tableView.bounds.size.width, _group, [self pictureSizeFor:item]).height;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    WAMessageCell *cell = [tableView dequeueReusableCellWithIdentifier:@"message" forIndexPath:indexPath];
    NSDictionary *item = [self itemAt:indexPath];
    NSString *identifier = [item objectForKey:@"id"];
    UIImage *picture = [_pictures objectForKey:identifier];
    [cell showItem:item layout:WALayoutItem(item, tableView.bounds.size.width, _group, picture ? picture.size : CGSizeZero) picture:picture];
    if ([[item objectForKey:@"kind"] isEqualToString:@"image"] && !picture && ![_asked containsObject:identifier])
        [self askPictureOf:identifier];
    return cell;
}

- (void)askPictureOf:(NSString *)identifier {
    [_asked addObject:identifier];
    [self retain];
    [[WAEngine sharedEngine] imageForMessage:identifier completion:^(UIImage *image) {
        if (image) {
            [_pictures setObject:image forKey:identifier];
            [self reloadRowOf:identifier];
        } else {
            // the page has not decoded it yet, another look in a few seconds
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [_asked removeObject:identifier];
            });
        }
        [self release];
    }];
}

- (void)reloadRowOf:(NSString *)identifier {
    for (NSUInteger i = 0; i < [_items count]; ++i) {
        if (![[[_items objectAtIndex:i] objectForKey:@"id"] isEqual:identifier])
            continue;
        BOOL atBottom = [self nearBottom];
        [_table reloadRowsAtIndexPaths:[NSArray arrayWithObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
        if (atBottom)
            [self scrollToBottomAnimated:NO];
        return;
    }
}

// pulled past the top: the page loads the messages before the first one it has
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    (void)decelerate;
    if (scrollView.contentOffset.y > -40 || ![_items count] || CACurrentMediaTime() - _lastOlder < 2)
        return;
    _lastOlder = CACurrentMediaTime();
    _loadingOlder = YES;
    [[WAEngine sharedEngine] loadOlderMessages];
}

#pragma mark typing and sending

- (void)textViewDidChange:(UITextView *)textView {
    BOOL empty = ![[textView.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length];
    _placeholder.hidden = [textView.text length] > 0;
    _send.enabled = !empty;
    [self layoutComposerAnimated:NO];
}

- (void)sendTapped {
    if ([WAEngine sharedEngine].phase != WAPhaseReady || !_opened) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Not connected"
                                                                       message:@"The message stays in the field. Send it once the chat is connected."
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    NSString *text = [[_field.text copy] autorelease];
    if (![[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length])
        return;
    _field.text = @"";
    [self textViewDidChange:_field];
    // the bubble stands with a clock until the page has the message
    NSDateFormatter *clock = [[[NSDateFormatter alloc] init] autorelease];
    [clock setDateStyle:NSDateFormatterNoStyle];
    [clock setTimeStyle:NSDateFormatterShortStyle];
    NSDictionary *pending = [NSDictionary dictionaryWithObjectsAndKeys:@"message", @"type",
                             [NSString stringWithFormat:@"pending:%f", CACurrentMediaTime()], @"id",
                             [NSNumber numberWithBool:YES], @"mine", text, @"text", @"text", @"kind",
                             [clock stringFromDate:[NSDate date]], @"time", @"pending", @"status", nil];
    [_pending addObject:pending];
    [_table reloadData];
    [self scrollToBottomAnimated:YES];
    [self retain];
    [[WAEngine sharedEngine] sendText:text completion:^(BOOL sent) {
        [_pending removeObject:pending];
        [_table reloadData];
        if (!sent) {
            if (![_field.text length]) {
                _field.text = text;
                [self textViewDidChange:_field];
            }
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Not sent"
                                                                           message:@"The page did not take the message. Try again, or send it from the web page."
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            if (self.view.window)
                [self presentViewController:alert animated:YES completion:nil];
        }
        [self release];
    }];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _table.dataSource = nil;
    _table.delegate = nil;
    _field.delegate = nil;
    [_chatInfo release];
    [_name release];
    [_table release];
    [_composer release];
    [_field release];
    [_placeholder release];
    [_send release];
    [_titleLabel release];
    [_subtitleLabel release];
    [_opening release];
    [_items release];
    [_pending release];
    [_pictures release];
    [_asked release];
    [super dealloc];
}
@end
