#import "WAChatsController.h"
#import <QuartzCore/QuartzCore.h>
#import "WAEngine.h"
#import "WATheme.h"
#import "WAChatController.h"

static const CGFloat WAChatRowHeight = 72;
static const CGFloat WAAvatarSide = 50;

/* one row: the picture, the name and the time on the first line, the last message and the unread count under them */
@interface WAChatCell : UITableViewCell {
    UIImageView *_avatar;
    UILabel *_name;
    UILabel *_time;
    UILabel *_preview;
    UILabel *_badge;
    UILabel *_flags;
    NSString *_avatarAddress;
}
- (void)showChat:(NSDictionary *)chat;
@end

@implementation WAChatCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (!self)
        return nil;
    self.backgroundColor = [WATheme background];
    UIView *selected = [[[UIView alloc] init] autorelease];
    selected.backgroundColor = [WATheme selection];
    self.selectedBackgroundView = selected;
    _avatar = [[UIImageView alloc] init];
    _avatar.layer.cornerRadius = WAAvatarSide / 2;
    _avatar.clipsToBounds = YES;
    _avatar.contentMode = UIViewContentModeScaleAspectFill;
    [self.contentView addSubview:_avatar];
    _name = [[UILabel alloc] init];
    _name.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    _name.textColor = [WATheme primaryText];
    [self.contentView addSubview:_name];
    _time = [[UILabel alloc] init];
    _time.font = [UIFont systemFontOfSize:13];
    _time.textAlignment = NSTextAlignmentRight;
    [self.contentView addSubview:_time];
    _preview = [[UILabel alloc] init];
    _preview.font = [UIFont systemFontOfSize:15];
    _preview.textColor = [WATheme secondaryText];
    [self.contentView addSubview:_preview];
    _badge = [[UILabel alloc] init];
    _badge.font = [UIFont boldSystemFontOfSize:13];
    _badge.textColor = [WATheme background];
    _badge.textAlignment = NSTextAlignmentCenter;
    _badge.layer.cornerRadius = 10;
    _badge.clipsToBounds = YES;
    [self.contentView addSubview:_badge];
    _flags = [[UILabel alloc] init];
    _flags.font = [UIFont systemFontOfSize:13];
    _flags.textColor = [WATheme secondaryText];
    _flags.textAlignment = NSTextAlignmentRight;
    [self.contentView addSubview:_flags];
    return self;
}

- (void)showChat:(NSDictionary *)chat {
    NSString *name = [chat objectForKey:@"name"];
    NSInteger unread = [[chat objectForKey:@"unread"] integerValue];
    BOOL muted = [[chat objectForKey:@"muted"] boolValue];
    _name.text = name;
    _time.text = [chat objectForKey:@"time"];
    _time.textColor = unread > 0 && !muted ? [WATheme accent] : [WATheme secondaryText];
    _preview.text = [chat objectForKey:@"preview"];
    _badge.hidden = unread <= 0;
    _badge.text = unread > 0 ? [NSString stringWithFormat:@"%ld", (long)unread] : nil;
    _badge.backgroundColor = muted ? [WATheme secondaryText] : [WATheme accent];
    NSMutableString *flags = [NSMutableString string];
    if (muted)
        [flags appendString:@"\U0001F507"];
    if ([[chat objectForKey:@"pinned"] boolValue])
        [flags appendString:@"\U0001F4CC"];
    _flags.text = flags;
    // the name the cell shows now: a reused cell drops a picture that comes for the chat before
    [name retain];
    [_avatarAddress release];
    _avatarAddress = name;
    _avatar.image = [WATheme placeholderForName:name side:WAAvatarSide];
    [self retain];
    [[WAEngine sharedEngine] avatarOfChat:chat completion:^(UIImage *image) {
        if (image && [_avatarAddress isEqualToString:name])
            _avatar.image = image;
        [self release];
    }];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat height = self.contentView.bounds.size.height;
    _avatar.frame = CGRectMake(14, (height - WAAvatarSide) / 2, WAAvatarSide, WAAvatarSide);
    CGFloat left = 14 + WAAvatarSide + 12;
    CGFloat right = width - 14;
    CGSize time = [_time sizeThatFits:CGSizeMake(120, 20)];
    _time.frame = CGRectMake(right - time.width, 14, time.width, 20);
    _name.frame = CGRectMake(left, 12, right - time.width - 8 - left, 24);
    CGFloat badge = 0;
    if (!_badge.hidden) {
        CGSize size = [_badge sizeThatFits:CGSizeMake(60, 20)];
        badge = MAX(20, size.width + 12);
        _badge.frame = CGRectMake(right - badge, 40, badge, 20);
        badge += 6;
    }
    CGSize flags = [_flags sizeThatFits:CGSizeMake(60, 20)];
    _flags.frame = CGRectMake(right - badge - flags.width, 40, flags.width, 20);
    _preview.frame = CGRectMake(left, 38, right - badge - flags.width - 4 - left, 22);
}

- (void)dealloc {
    [_avatar release];
    [_name release];
    [_time release];
    [_preview release];
    [_badge release];
    [_flags release];
    [_avatarAddress release];
    [super dealloc];
}
@end

@implementation WAChatsController

- (id)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (!self)
        return nil;
    self.title = @"WhatsApp";
    _shown = [[NSArray alloc] init];
    return self;
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = WAChatRowHeight;
    self.tableView.backgroundColor = [WATheme background];
    self.tableView.separatorColor = [WATheme separator];
    self.tableView.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    // no lines under the last row
    self.tableView.tableFooterView = [[[UIView alloc] init] autorelease];
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 14 + WAAvatarSide + 12, 0, 0);
    [self.tableView registerClass:[WAChatCell class] forCellReuseIdentifier:@"chat"];
    _search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)];
    _search.placeholder = @"Search chats";
    _search.delegate = self;
    _search.searchBarStyle = UISearchBarStyleMinimal;
    _search.barStyle = UIBarStyleBlack;
    _search.keyboardAppearance = UIKeyboardAppearanceDark;
    _search.tintColor = [WATheme accent];
    UIView *header = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44)] autorelease];
    header.backgroundColor = [WATheme background];
    _search.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:_search];
    self.tableView.tableHeaderView = header;
    UIRefreshControl *refresh = [[[UIRefreshControl alloc] init] autorelease];
    refresh.tintColor = [WATheme secondaryText];
    [refresh addTarget:self action:@selector(pulled:) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = refresh;
    self.navigationItem.rightBarButtonItem = [[[UIBarButtonItem alloc] initWithTitle:@"•••" style:UIBarButtonItemStylePlain
                                                                              target:self action:@selector(showMenu:)] autorelease];
    self.navigationItem.backBarButtonItem = [[[UIBarButtonItem alloc] initWithTitle:@"Chats" style:UIBarButtonItemStylePlain target:nil action:NULL] autorelease];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(engineChanged:) name:WAEngineDidChangeNotification object:nil];
    [self reloadChats];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[WAEngine sharedEngine] leaveChat];
    [self reloadChats];
}

- (void)engineChanged:(NSNotification *)note {
    NSString *what = [[note userInfo] objectForKey:@"what"];
    if ([what isEqualToString:WAChangeChats] || [what isEqualToString:WAChangePhase])
        [self reloadChats];
}

- (void)reloadChats {
    WAEngine *engine = [WAEngine sharedEngine];
    NSArray *all = engine.chats;
    NSArray *shown = all;
    if ([_filter length]) {
        NSMutableArray *matching = [NSMutableArray array];
        for (NSDictionary *chat in all) {
            NSString *name = [chat objectForKey:@"name"];
            NSString *preview = [chat objectForKey:@"preview"];
            NSStringCompareOptions loose = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
            if ([name rangeOfString:_filter options:loose].location != NSNotFound
                || [preview rangeOfString:_filter options:loose].location != NSNotFound)
                [matching addObject:chat];
        }
        shown = matching;
    }
    if (![shown isEqual:_shown]) {
        [shown retain];
        [_shown release];
        _shown = shown;
        [self.tableView reloadData];
    }
    NSString *status = nil;
    if (engine.phase == WAPhaseLoading || engine.phase == WAPhaseStarting || engine.phase == WAPhaseQR)
        status = @"Connecting…";
    else if (engine.phase == WAPhaseSyncing)
        status = @"Loading chats…";
    else if (engine.phase == WAPhaseFailed)
        status = @"Offline, trying again…";
    else if (engine.phase == WAPhaseReady && ![all count])
        status = @"Waiting for your chats…";
    self.title = status ? status : @"WhatsApp";
    if (!status)
        [self.refreshControl endRefreshing];
}

- (void)pulled:(UIRefreshControl *)control {
    [[WAEngine sharedEngine] refreshNow];
    [control performSelector:@selector(endRefreshing) withObject:nil afterDelay:1.0];
}

#pragma mark table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return (NSInteger)[_shown count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    WAChatCell *cell = [tableView dequeueReusableCellWithIdentifier:@"chat" forIndexPath:indexPath];
    [cell showChat:[_shown objectAtIndex:(NSUInteger)indexPath.row]];
    return cell;
}

// near the end of the rows the page has, the side bar is scrolled for the next ones
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)cell;
    if ([_filter length] || (NSUInteger)indexPath.row + 3 < [_shown count])
        return;
    if (CACurrentMediaTime() - _lastMore < 2.5)
        return;
    _lastMore = CACurrentMediaTime();
    [[WAEngine sharedEngine] loadMoreChats];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [_search resignFirstResponder];
    NSDictionary *chat = [_shown objectAtIndex:(NSUInteger)indexPath.row];
    WAChatController *controller = [[[WAChatController alloc] initWithChat:chat] autorelease];
    [self.navigationController pushViewController:controller animated:YES];
}

#pragma mark search

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    (void)searchBar;
    [_filter release];
    _filter = [[searchText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] copy];
    [self reloadChats];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    (void)scrollView;
    [_search resignFirstResponder];
}

#pragma mark menu

- (void)showMenu:(UIBarButtonItem *)item {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"Copy diagnostics" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        [[WAEngine sharedEngine] diagnose:^(NSString *report) {
            [UIPasteboard generalPasteboard].string = report;
            UIAlertController *copied = [UIAlertController alertControllerWithTitle:@"Copied"
                                                                            message:@"The shape of the page, without names or messages, is on the clipboard. Open a chat first to include it."
                                                                     preferredStyle:UIAlertControllerStyleAlert];
            [copied addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:copied animated:YES completion:nil];
        }];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Reload" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        [[WAEngine sharedEngine] reloadPage];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Log out" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        (void)action;
        [self confirmLogOut];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.barButtonItem = item;
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)confirmLogOut {
    UIAlertController *ask = [UIAlertController alertControllerWithTitle:@"Log out?"
                                                                 message:@"This iPhone is removed from the linked devices of your phone. You can link it again with a new code."
                                                          preferredStyle:UIAlertControllerStyleAlert];
    [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [ask addAction:[UIAlertAction actionWithTitle:@"Log out" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        (void)action;
        [[WAEngine sharedEngine] logOut:^(BOOL done) {
            if (done)
                return;
            UIAlertController *restart = [UIAlertController alertControllerWithTitle:@"Almost logged out"
                                                                             message:@"The page did not finish logging out. Close the app and open it again to link a new device; remove this one under Linked devices on your phone."
                                                                      preferredStyle:UIAlertControllerStyleAlert];
            [restart addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:restart animated:YES completion:nil];
        }];
    }]];
    [self presentViewController:ask animated:YES completion:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_shown release];
    [_filter release];
    [_search release];
    [super dealloc];
}
@end
