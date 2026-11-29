#import "YZSavedPagesController.h"
#import "YZCrash.h"
#import "YZSettings.h"
#import "YZStrings.h"
#import "YZTheme.h"

@implementation YZSavedPagesController
@synthesize savedDelegate = _savedDelegate;

- (id)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (!self)
        return nil;
    self.title = YZT(@"Сохранённые страницы");
    _pages = malloc(sizeof(yozora_saved_page) * YOZORA_PAGESAVE_PAGES_MAX);
    return self;
}

- (void)dealloc {
    free(_pages);
    [super dealloc];
}

- (const char *)directory { return [[YZSettings savedPagesDirectory] fileSystemRepresentation]; }

- (void)updateEmptyNote {
    if (_count) {
        self.tableView.tableFooterView = nil;
        return;
    }
    CGFloat width = self.tableView.bounds.size.width;
    UILabel *note = [[[UILabel alloc] initWithFrame:CGRectMake(24, 12, width - 48, 80)] autorelease];
    note.backgroundColor = [UIColor clearColor];
    note.textColor = [YZTheme subtleTextColor];
    note.font = [YZTheme systemFontOfSize:14];
    note.numberOfLines = 0;
    note.text = YZT(@"Сохранённых страниц нет. Откройте страницу и выберите в меню «Сохранить страницу»");
    UIView *holder = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 100)] autorelease];
    [holder addSubview:note];
    self.tableView.tableFooterView = holder;
}

- (void)reload {
    int count = yozora_pagesave_list([self directory], _pages, YOZORA_PAGESAVE_PAGES_MAX);
    if (count < 0) {
        NSLog(@"yozora: the saved pages cannot be listed");
        count = 0;
    }
    _count = count;
    [self.tableView reloadData];
    [self updateEmptyNote];
}

- (void)finish { [_savedDelegate savedPagesControllerDidFinish:self]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.titleView = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    self.navigationItem.rightBarButtonItem = [YZTheme barButtonItemWithTitle:YZT(@"Готово") bold:YES target:self action:@selector(finish)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [YZCrash note:[NSString stringWithFormat:@"screen %@", NSStringFromClass([self class])]];
    self.tableView.backgroundColor = [YZTheme screenColor];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 68;
    self.tableView.tableHeaderView = [YZTheme isClassic] ? nil : [YZTheme titleHeaderWithText:self.title width:self.tableView.bounds.size.width];
    [YZTheme styleNavigationBar:self.navigationController.navigationBar];
    [self reload];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    (void)table;
    (void)section;
    return _count;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    static NSString *identifier = @"saved";
    static NSDateFormatter *formatter;
    if (!formatter) {
        formatter = [[NSDateFormatter alloc] init];
        [formatter setDateStyle:NSDateFormatterMediumStyle];
        [formatter setTimeStyle:NSDateFormatterShortStyle];
    }
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier] autorelease];
        cell.textLabel.font = [YZTheme systemFontOfSize:16];
        cell.detailTextLabel.font = [YZTheme systemFontOfSize:13];
    }
    cell.backgroundColor = [YZTheme surfaceColor];
    [YZTheme styleSelectionOfCell:cell];
    cell.textLabel.textColor = [YZTheme textColor];
    cell.textLabel.backgroundColor = [UIColor clearColor];
    cell.detailTextLabel.textColor = [YZTheme subtleTextColor];
    cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    const yozora_saved_page *page = &_pages[path.row];
    NSString *title = [NSString stringWithUTF8String:page->title];
    NSString *address = [NSString stringWithUTF8String:page->url];
    cell.textLabel.text = [title length] ? title : address;
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)page->saved_at];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  ·  %.1f MB", [formatter stringFromDate:date], (double)page->bytes / (1024.0 * 1024.0)];
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.row < 0 || path.row >= _count)
        return;
    const yozora_saved_page *page = &_pages[path.row];
    [_savedDelegate savedPagesController:self openPage:[NSString stringWithUTF8String:page->id] address:[NSString stringWithUTF8String:page->url]
                                   saved:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)page->saved_at]];
}

- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path {
    (void)table;
    (void)path;
    return YES;
}

- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    (void)table;
    if (style != UITableViewCellEditingStyleDelete || path.row < 0 || path.row >= _count)
        return;
    yozora_pagesave_status status = yozora_pagesave_remove([self directory], _pages[path.row].id);
    if (status != YOZORA_PAGESAVE_OK && status != YOZORA_PAGESAVE_MISSING)
        NSLog(@"yozora: the saved page %s could not be removed (%d)", _pages[path.row].id, (int)status);
    [self reload];
}

- (NSString *)tableView:(UITableView *)table titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)path {
    (void)table;
    (void)path;
    return YZT(@"Удалить");
}

@end
