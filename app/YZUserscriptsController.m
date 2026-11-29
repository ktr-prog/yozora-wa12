#import "YZUserscriptsController.h"
#import "YZCompat.h"
#import "YZCrash.h"
#import "YZDialog.h"
#import "YZSettings.h"
#import "YZStrings.h"
#import "YZTheme.h"
#import <QuartzCore/QuartzCore.h>
#include <strings.h>
#include "yozora_core.h"

static const NSUInteger YZUserscriptDownloadLimit = YOZORA_USERSCRIPT_SOURCE_MAX;

static BOOL YZUserscriptBusy;

// what the core refused, in the words of the card
static NSString *YZUserscriptProblem(yozora_userscript_status status) {
    switch (status) {
    case YOZORA_USERSCRIPT_NO_BLOCK: return YZT(@"В файле нет блока // ==UserScript==, это не пользовательский скрипт");
    case YOZORA_USERSCRIPT_NO_NAME: return YZT(@"У скрипта нет @name");
    case YOZORA_USERSCRIPT_TOO_LARGE: return YZT(@"Скрипт или его описание слишком большие");
    case YOZORA_USERSCRIPT_TOO_MANY: return YZT(@"В описании скрипта слишком много правил или прав");
    case YOZORA_USERSCRIPT_FULL: return [NSString stringWithFormat:YZT(@"В библиотеке уже %d скриптов, это предел"), YOZORA_USERSCRIPTS_MAX];
    default: return YZT(@"Скрипт не удалось сохранить");
    }
}

@interface YZUserscriptInstaller ()
+ (void)askWithSource:(NSString *)source meta:(const yozora_userscript *)meta inView:(UIView *)host done:(void (^)(BOOL, NSString *, NSString *))done;
@end

@implementation YZUserscriptInstaller

+ (BOOL)busy { return YZUserscriptBusy; }

+ (void)finishWith:(BOOL)installed name:(NSString *)name problem:(NSString *)problem done:(void (^)(BOOL, NSString *, NSString *))done {
    YZUserscriptBusy = NO;
    if (done)
        done(installed, name, problem);
}

+ (void)installFromAddress:(NSString *)address inView:(UIView *)host done:(void (^)(BOOL, NSString *, NSString *))done {
    if (YZUserscriptBusy) {
        if (done)
            done(NO, nil, YZT(@"Другой скрипт ещё устанавливается"));
        return;
    }
    NSURL *url = [NSURL URLWithString:address];
    NSString *scheme = [[url scheme] lowercaseString];
    if (!url || !([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"])) {
        if (done)
            done(NO, nil, YZT(@"Нужен адрес http или https"));
        return;
    }
    YZUserscriptBusy = YES;
    void (^doneCopy)(BOOL, NSString *, NSString *) = [done copy];
    UIView *hostView = host;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
    [request setValue:[NSString stringWithUTF8String:yozora_user_agent()] forHTTPHeaderField:@"User-Agent"];
    [NSURLConnection sendAsynchronousRequest:request queue:[NSOperationQueue mainQueue] completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        if (error || !data || status < 200 || status >= 300) {
            NSString *reason = error ? [error localizedDescription] : [NSString stringWithFormat:@"HTTP %ld", (long)status];
            [self finishWith:NO name:nil problem:[NSString stringWithFormat:@"%@: %@", YZT(@"Не удалось загрузить скрипт"), reason] done:doneCopy];
            [doneCopy release];
            return;
        }
        if ([data length] > YZUserscriptDownloadLimit) {
            [self finishWith:NO name:nil problem:YZUserscriptProblem(YOZORA_USERSCRIPT_TOO_LARGE) done:doneCopy];
            [doneCopy release];
            return;
        }
        NSString *source = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
        if (!source) {
            [self finishWith:NO name:nil problem:YZT(@"Файл не в кодировке UTF-8") done:doneCopy];
            [doneCopy release];
            return;
        }
        YZUserscriptBusy = NO;
        [self installFromSource:source inView:hostView done:doneCopy];
        [doneCopy release];
    }];
}

+ (void)installFromSource:(NSString *)source inView:(UIView *)host done:(void (^)(BOOL, NSString *, NSString *))done {
    if (YZUserscriptBusy) {
        if (done)
            done(NO, nil, YZT(@"Другой скрипт ещё устанавливается"));
        return;
    }
    YZUserscriptBusy = YES;
    const char *text = [source UTF8String];
    yozora_userscript *meta = malloc(sizeof *meta);
    if (!meta || !text) {
        free(meta);
        [self finishWith:NO name:nil problem:YZUserscriptProblem(YOZORA_USERSCRIPT_BAD_ARGUMENT) done:done];
        return;
    }
    yozora_userscript_status status = yozora_userscript_parse(text, strlen(text), meta);
    if (status != YOZORA_USERSCRIPT_OK) {
        free(meta);
        [self finishWith:NO name:nil problem:YZUserscriptProblem(status) done:done];
        return;
    }
    [self askWithSource:source meta:meta inView:host done:done];
    free(meta);
}

// what the person is told before a script goes in: who it is, where it runs, what of it will not work, and that a script reads the pages it runs on
+ (NSString *)descriptionOf:(const yozora_userscript *)meta {
    NSMutableString *text = [NSMutableString string];
    [text appendString:[NSString stringWithUTF8String:meta->name]];
    if (meta->version[0])
        [text appendFormat:@" %@", [NSString stringWithUTF8String:meta->version]];
    if (meta->description[0])
        [text appendFormat:@"\n%@", [NSString stringWithUTF8String:meta->description]];
    int rules = meta->match_count + meta->include_count;
    [text appendFormat:@"\n\n%@", rules ? [NSString stringWithFormat:YZT(@"Правил для адресов: %d"), rules] : YZT(@"Без правил для адресов: скрипт нигде не запустится")];
    NSMutableArray *missing = [NSMutableArray array];
    if (meta->unsupported_grants)
        [missing addObject:[NSString stringWithFormat:YZT(@"права GM_* (%d)"), meta->unsupported_grants]];
    if (meta->require_count)
        [missing addObject:@"@require"];
    if (meta->resource_count)
        [missing addObject:@"@resource"];
    if (meta->regex_rules)
        [missing addObject:YZT(@"правила регулярными выражениями")];
    if ([missing count])
        [text appendFormat:@"\n%@ %@", YZT(@"Не будет работать:"), [missing componentsJoinedByString:@", "]];
    [text appendFormat:@"\n\n%@", YZT(@"Скрипт читает и меняет страницы, на которых запускается. Ставьте только то, чему доверяете")];
    return text;
}

+ (void)askWithSource:(NSString *)source meta:(const yozora_userscript *)meta inView:(UIView *)host done:(void (^)(BOOL, NSString *, NSString *))done {
    NSString *name = [NSString stringWithUTF8String:meta->name];
    NSString *message = [self descriptionOf:meta];
    void (^doneCopy)(BOOL, NSString *, NSString *) = [done copy];
    NSString *sourceCopy = [source copy];
    YZDialog *dialog = [YZDialog dialogWithTitle:YZT(@"Установить скрипт?") message:message cancelTitle:YZT(@"Отмена") confirmTitle:YZT(@"Установить") destructive:NO
                                         handler:^(NSInteger index, NSArray *texts) {
        (void)texts;
        if (index != 1) {
            [self finishWith:NO name:name problem:nil done:doneCopy];
        } else {
            const char *text = [sourceCopy UTF8String];
            char identifier[YOZORA_USERSCRIPT_ID_LENGTH + 1];
            yozora_userscript_status status = yozora_userscripts_install([[YZSettings userscriptsDirectory] fileSystemRepresentation], text, strlen(text),
                                                                         identifier, sizeof identifier);
            if (status == YOZORA_USERSCRIPT_OK) {
                yozora_userscripts_reload();
                [self finishWith:YES name:name problem:nil done:doneCopy];
            } else {
                NSLog(@"yozora: the user script %@ was refused with status %d", name, (int)status);
                [self finishWith:NO name:name problem:YZUserscriptProblem(status) done:doneCopy];
            }
        }
        [doneCopy release];
        [sourceCopy release];
    }];
    [dialog showInView:host];
}

@end

static int YZUserscriptCompare(const void *a, const void *b) {
    const yozora_userscript_item *x = a, *y = b;
    int order = strcasecmp(x->name, y->name);
    return order ? order : strcmp(x->id, y->id);
}

// the logo of Tampermonkey drawn in vectors: a dark rounded square with two white circles in its lower half
static UIImage *YZTampermonkeyLogo(CGFloat size) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size, size) cornerRadius:size * 0.21f] addClip];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat colors[8] = { 0.20f, 0.20f, 0.20f, 1, 0.11f, 0.11f, 0.11f, 1 };
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, colors, NULL, 2);
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, 0), CGPointMake(0, size), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
    CGContextRestoreGState(context);
    [[UIColor whiteColor] setFill];
    CGFloat diameter = size * 0.39f, top = size * 0.55f;
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(size * 0.085f, top, diameter, diameter)] fill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(size * 0.525f, top, diameter, diameter)] fill];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static const CGFloat YZScriptMargin = 20;
static const CGFloat YZScriptTile = 44;
static const CGFloat YZScriptTextLeft = 78;

// a row of the list: a tile with the first letter of the script, its name and what it is under it, the switch at the right edge. the first row,
// which installs from the clipboard, has a glyph in the tile and no switch
@interface YZScriptCell : UITableViewCell {
@public
    UILabel *letter;
    UIImageView *glyph;
    UISwitch *toggle;
    UIView *line;
}
@end

@implementation YZScriptCell
- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (!self)
        return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    letter = [[UILabel alloc] initWithFrame:CGRectZero];
    letter.textAlignment = YZTextAlignmentCenter;
    letter.font = [YZTheme boldSystemFontOfSize:20];
    letter.textColor = [UIColor whiteColor];
    letter.layer.cornerRadius = [YZTheme isClassic] ? 8 : 13;
    letter.userInteractionEnabled = NO;
    [self.contentView addSubview:letter];
    glyph = [[UIImageView alloc] initWithFrame:CGRectZero];
    glyph.contentMode = UIViewContentModeCenter;
    glyph.userInteractionEnabled = NO;
    [self.contentView addSubview:glyph];
    toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
    [self.contentView addSubview:toggle];
    line = [[UIView alloc] initWithFrame:CGRectZero];
    line.userInteractionEnabled = NO;
    [self.contentView addSubview:line];
    self.textLabel.font = [YZTheme boldSystemFontOfSize:16];
    self.detailTextLabel.font = [YZTheme systemFontOfSize:13];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width, height = self.contentView.bounds.size.height;
    letter.frame = CGRectMake(YZScriptMargin, (height - YZScriptTile) / 2, YZScriptTile, YZScriptTile);
    glyph.frame = letter.frame;
    CGSize switchSize = toggle.hidden ? CGSizeZero : [toggle sizeThatFits:CGSizeMake(80, 40)];
    toggle.frame = CGRectMake(width - YZScriptMargin - switchSize.width, (height - switchSize.height) / 2, switchSize.width, switchSize.height);
    CGFloat right = toggle.hidden ? width - YZScriptMargin : toggle.frame.origin.x - 12;
    self.textLabel.frame = CGRectMake(YZScriptTextLeft, height / 2 - 21, right - YZScriptTextLeft, 21);
    self.detailTextLabel.frame = CGRectMake(YZScriptTextLeft, height / 2 + 1, right - YZScriptTextLeft, 18);
    line.frame = CGRectMake(YZScriptTextLeft, height - 1, width - YZScriptTextLeft, 1);
}

- (void)dealloc {
    [letter release];
    [glyph release];
    [toggle release];
    [line release];
    [super dealloc];
}
@end

@implementation YZUserscriptsController

- (id)init {
    self = [super initWithStyle:UITableViewStylePlain];
    if (!self)
        return nil;
    self.title = @"Tampermonkey";
    _items = malloc(sizeof(yozora_userscript_item) * YOZORA_USERSCRIPTS_MAX);
    return self;
}

- (void)dealloc {
    free(_items);
    [super dealloc];
}

- (const char *)directory { return [[YZSettings userscriptsDirectory] fileSystemRepresentation]; }

- (UIView *)dialogHost { return self.navigationController ? self.navigationController.view : self.view; }

// the logo over a line that says how many scripts are on
- (UIView *)headerForWidth:(CGFloat)width {
    UIView *header = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 148)] autorelease];
    UIImageView *logo = [[[UIImageView alloc] initWithImage:YZTampermonkeyLogo(72)] autorelease];
    logo.frame = CGRectMake((width - 72) / 2, 22, 72, 72);
    logo.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    logo.layer.shadowColor = [[UIColor blackColor] CGColor];
    logo.layer.shadowOpacity = 0.25f;
    logo.layer.shadowRadius = 8;
    logo.layer.shadowOffset = CGSizeMake(0, 3);
    [header addSubview:logo];
    int on = 0;
    for (int i = 0; i < _count; ++i)
        on += _items[i].enabled ? 1 : 0;
    UILabel *summary = [[[UILabel alloc] initWithFrame:CGRectMake(YZScriptMargin, 106, width - 2 * YZScriptMargin, 20)] autorelease];
    summary.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    summary.backgroundColor = [UIColor clearColor];
    summary.textAlignment = YZTextAlignmentCenter;
    summary.textColor = [YZTheme subtleTextColor];
    summary.font = [YZTheme systemFontOfSize:14];
    summary.text = _count ? [NSString stringWithFormat:YZT(@"Включено %d из %d"), on, _count] : YZT(@"Пользовательские скрипты");
    [header addSubview:summary];
    return header;
}

- (void)reload {
    int count = yozora_userscripts_list([self directory], _items, YOZORA_USERSCRIPTS_MAX);
    if (count < 0) {
        NSLog(@"yozora: the user scripts cannot be listed");
        count = 0;
    }
    _count = count;
    // by name, so a row keeps its place when a script is turned off or replaced
    qsort(_items, (size_t)_count, sizeof(yozora_userscript_item), YZUserscriptCompare);
    self.tableView.tableHeaderView = [self headerForWidth:self.tableView.bounds.size.width];
    [self.tableView reloadData];
    [self updateEmptyNote];
}

// a list with nothing in it says where scripts come from
- (void)updateEmptyNote {
    if (_count) {
        self.tableView.tableFooterView = nil;
        return;
    }
    CGFloat width = self.tableView.bounds.size.width;
    UILabel *note = [[[UILabel alloc] initWithFrame:CGRectMake(YZScriptMargin, 14, width - 2 * YZScriptMargin, 64)] autorelease];
    note.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    note.backgroundColor = [UIColor clearColor];
    note.textColor = [YZTheme subtleTextColor];
    note.textAlignment = YZTextAlignmentCenter;
    note.font = [YZTheme systemFontOfSize:14];
    note.numberOfLines = 0;
    note.text = YZT(@"Скриптов нет. Откройте ссылку на файл .user.js на странице или нажмите «плюс»");
    UIView *holder = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 90)] autorelease];
    [holder addSubview:note];
    self.tableView.tableFooterView = holder;
}

- (void)backPressed { [self.navigationController popViewControllerAnimated:YES]; }

- (UIBarButtonItem *)iconItem:(YZIcon)icon label:(NSString *)label action:(SEL)action {
    UIBarButtonItem *item = [[[UIBarButtonItem alloc] initWithImage:[YZTheme icon:icon size:24 color:[YZTheme barInkColor]] style:UIBarButtonItemStylePlain
                                                              target:self action:action] autorelease];
    item.accessibilityLabel = label;
    return item;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    // the title of the bar is the name of the screen, an arrow goes back and a plus adds, the large title of the other lists is not used here
    self.navigationItem.title = @"Tampermonkey";
    self.navigationItem.hidesBackButton = YES;
    self.navigationItem.leftBarButtonItem = [self iconItem:YZIconBack label:YZT(@"Назад") action:@selector(backPressed)];
    self.navigationItem.rightBarButtonItem = [self iconItem:YZIconPlus label:YZT(@"Добавить") action:@selector(addPressed)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [YZCrash note:[NSString stringWithFormat:@"screen %@", NSStringFromClass([self class])]];
    self.tableView.backgroundColor = [YZTheme screenColor];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 72;
    [YZTheme styleNavigationBar:self.navigationController.navigationBar];
    [self reload];
}

#pragma mark add and install

- (void)showProblem:(NSString *)problem {
    YZDialog *dialog = [YZDialog dialogWithTitle:YZT(@"Ошибка") message:problem cancelTitle:nil confirmTitle:YZT(@"Готово") destructive:NO handler:nil];
    [dialog showInView:[self dialogHost]];
}

// the install is asked and answered over this screen, which may be gone by then: it is kept until the answer comes
- (void)finishedInstall:(BOOL)installed problem:(NSString *)problem {
    if (problem)
        [self showProblem:problem];
    [self reload];
    (void)installed;
    [self release];
}

- (void)installFromAddress:(NSString *)address {
    [self retain];
    [YZUserscriptInstaller installFromAddress:address inView:[self dialogHost] done:^(BOOL installed, NSString *name, NSString *problem) {
        (void)name;
        [self finishedInstall:installed problem:problem];
    }];
}

- (void)addPressed {
    YZUserscriptsController *me = self;
    YZDialog *dialog = [YZDialog dialogWithTitle:YZT(@"Добавить скрипт") message:YZT(@"Адрес файла .user.js")
                                     cancelTitle:YZT(@"Отмена") confirmTitle:YZT(@"Загрузить") destructive:NO handler:^(NSInteger index, NSArray *texts) {
        if (index != 1)
            return;
        NSString *address = [texts count] ? [[texts objectAtIndex:0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
        if (![address length])
            return;
        [me installFromAddress:address];
    }];
    [dialog setFieldPlaceholders:[NSArray arrayWithObject:@"https://…/script.user.js"] secureIndex:-1];
    [dialog showInView:[self dialogHost]];
}

// the clipboard is read when the row is tapped, not before: from ios 14 every read of it is shown to the person
- (void)installFromClipboard {
    NSString *text = [[UIPasteboard generalPasteboard] string];
    if (![text length] || [text rangeOfString:@"==UserScript=="].location == NSNotFound) {
        [self showProblem:YZT(@"В буфере обмена нет пользовательского скрипта")];
        return;
    }
    [self retain];
    [YZUserscriptInstaller installFromSource:text inView:[self dialogHost] done:^(BOOL installed, NSString *name, NSString *problem) {
        (void)name;
        [self finishedInstall:installed problem:problem];
    }];
}

#pragma mark table

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    (void)table;
    (void)section;
    return 1 + _count;
}

- (void)toggled:(UISwitch *)toggle {
    NSInteger index = toggle.tag;
    if (index < 0 || index >= _count)
        return;
    yozora_userscript_status status = yozora_userscripts_set_enabled([self directory], _items[index].id, toggle.on ? 1 : 0);
    if (status != YOZORA_USERSCRIPT_OK) {
        NSLog(@"yozora: the user script %s could not be switched (%d)", _items[index].id, (int)status);
        [self showProblem:YZUserscriptProblem(status)];
        [self reload];
        return;
    }
    _items[index].enabled = toggle.on ? 1 : 0;
    yozora_userscripts_reload();
    // the line over the list and the look of the row follow the switch
    self.tableView.tableHeaderView = [self headerForWidth:self.tableView.bounds.size.width];
    [self.tableView reloadRowsAtIndexPaths:[NSArray arrayWithObject:[NSIndexPath indexPathForRow:index + 1 inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    static NSString *identifier = @"script";
    YZScriptCell *cell = (YZScriptCell *)[table dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[[YZScriptCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier] autorelease];
        [cell->toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
    }
    cell.backgroundColor = [YZTheme surfaceColor];
    cell.textLabel.backgroundColor = [UIColor clearColor];
    cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    cell.detailTextLabel.textColor = [YZTheme subtleTextColor];
    cell->line.backgroundColor = [YZTheme separatorColor];
    if (path.row == 0) {
        cell.selectionStyle = UITableViewCellSelectionStyleBlue;
        [YZTheme styleSelectionOfCell:cell];
        cell->letter.text = nil;
        cell->letter.backgroundColor = [YZTheme accentColor];
        cell->letter.alpha = 1;
        cell->glyph.image = [YZTheme icon:YZIconDownload size:24 color:[UIColor whiteColor]];
        cell->glyph.hidden = NO;
        cell->toggle.hidden = YES;
        cell.textLabel.text = YZT(@"Установить из буфера обмена");
        cell.textLabel.textColor = [YZTheme accentColor];
        cell.detailTextLabel.text = YZT(@"Скрипт, скопированный целиком");
        [cell setNeedsLayout];
        return cell;
    }
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    const yozora_userscript_item *item = &_items[path.row - 1];
    NSString *name = [NSString stringWithUTF8String:item->name];
    cell->glyph.hidden = YES;
    cell->letter.text = [[name substringToIndex:MIN((NSUInteger)1, [name length])] uppercaseString];
    cell->letter.backgroundColor = [YZTheme tileColorForHost:name];
    // a script that is off is dimmed, the switch alone would be easy to miss
    BOOL enabled = item->enabled != 0;
    cell->letter.alpha = enabled ? 1 : 0.4f;
    cell.textLabel.textColor = enabled ? [YZTheme textColor] : [YZTheme subtleTextColor];
    cell.textLabel.text = item->version[0] ? [NSString stringWithFormat:@"%@  %s", name, item->version] : name;
    NSString *description = item->description[0] ? [NSString stringWithUTF8String:item->description] : @"";
    cell.detailTextLabel.text = description.length ? description : [NSString stringWithFormat:YZT(@"Правил для адресов: %d"), item->rule_count];
    cell->toggle.hidden = NO;
    cell->toggle.tag = path.row - 1;
    cell->toggle.on = enabled;
    [cell setNeedsLayout];
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.row == 0) {
        [self installFromClipboard];
        return;
    }
    const yozora_userscript_item *item = &_items[path.row - 1];
    NSMutableString *text = [NSMutableString string];
    if (item->description[0])
        [text appendFormat:@"%@\n\n", [NSString stringWithUTF8String:item->description]];
    [text appendFormat:YZT(@"Правил для адресов: %d"), item->rule_count];
    if (item->unsupported)
        [text appendFormat:@"\n%@ %d", YZT(@"Не будет работать (права GM_*, @require, @resource, регулярные выражения):"), item->unsupported];
    [text appendFormat:@"\n%@", item->grant_none ? YZT(@"Работает в мире страницы, без GM_*") : YZT(@"Работает в своём мире, с GM_*")];
    YZDialog *dialog = [YZDialog dialogWithTitle:[NSString stringWithUTF8String:item->name] message:text cancelTitle:nil confirmTitle:YZT(@"Готово") destructive:NO handler:nil];
    [dialog showInView:[self dialogHost]];
}

- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path {
    (void)table;
    return path.row > 0;
}

- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    (void)table;
    if (style != UITableViewCellEditingStyleDelete || path.row < 1 || path.row > _count)
        return;
    yozora_userscript_status status = yozora_userscripts_remove([self directory], _items[path.row - 1].id);
    if (status != YOZORA_USERSCRIPT_OK && status != YOZORA_USERSCRIPT_MISSING) {
        NSLog(@"yozora: the user script %s could not be removed (%d)", _items[path.row - 1].id, (int)status);
        [self showProblem:YZUserscriptProblem(status)];
    }
    yozora_userscripts_reload();
    [self reload];
}

- (NSString *)tableView:(UITableView *)table titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)path {
    (void)table;
    (void)path;
    return YZT(@"Удалить");
}

@end
