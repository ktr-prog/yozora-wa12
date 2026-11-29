#import "YZUserscriptsController.h"
#import "YZClassic.h"
#import "YZCompat.h"
#import "YZControls.h"
#import "YZCrash.h"
#import "YZDialog.h"
#import "YZMotion.h"
#import "YZPopupMenu.h"
#import "YZSheets.h"
#import "YZSettings.h"
#import "YZStrings.h"
#import "YZTheme.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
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

typedef enum { YZScriptGlyphUpload, YZScriptGlyphClipboard } YZScriptGlyphKind;

// the two glyphs of the header on the 24 point grid of the bundled masks: an arrow rising out of a tray (a file goes in) and a clipboard with an
// arrow going down into it (the copied script is taken). the bundle has neither
static UIImage *YZScriptGlyph(YZScriptGlyphKind kind, CGFloat size, UIColor *color) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
    CGFloat s = size / 24;
    [color setStroke];
    [color setFill];
    NSMutableArray *paths = [NSMutableArray array];
    UIBezierPath *path = [UIBezierPath bezierPath];
    if (kind == YZScriptGlyphUpload) {
        [path moveToPoint:CGPointMake(4.5f * s, 14 * s)];
        [path addLineToPoint:CGPointMake(4.5f * s, 18.5f * s)];
        [path addLineToPoint:CGPointMake(19.5f * s, 18.5f * s)];
        [path addLineToPoint:CGPointMake(19.5f * s, 14 * s)];
        [paths addObject:path];
        UIBezierPath *shaft = [UIBezierPath bezierPath];
        [shaft moveToPoint:CGPointMake(12 * s, 15 * s)];
        [shaft addLineToPoint:CGPointMake(12 * s, 4.5f * s)];
        [shaft moveToPoint:CGPointMake(7.5f * s, 9 * s)];
        [shaft addLineToPoint:CGPointMake(12 * s, 4.5f * s)];
        [shaft addLineToPoint:CGPointMake(16.5f * s, 9 * s)];
        [paths addObject:shaft];
    } else {
        [paths addObject:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(5 * s, 5 * s, 14 * s, 16 * s) cornerRadius:2.5f * s]];
        UIBezierPath *clip = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(9 * s, 2.8f * s, 6 * s, 4 * s) cornerRadius:1.2f * s];
        [clip fill];
        UIBezierPath *arrow = [UIBezierPath bezierPath];
        [arrow moveToPoint:CGPointMake(12 * s, 10 * s)];
        [arrow addLineToPoint:CGPointMake(12 * s, 17 * s)];
        [arrow moveToPoint:CGPointMake(8.8f * s, 14 * s)];
        [arrow addLineToPoint:CGPointMake(12 * s, 17 * s)];
        [arrow addLineToPoint:CGPointMake(15.2f * s, 14 * s)];
        [paths addObject:arrow];
    }
    for (UIBezierPath *stroke in paths) {
        stroke.lineWidth = 1.8f * s;
        stroke.lineCapStyle = kCGLineCapRound;
        stroke.lineJoinStyle = kCGLineJoinRound;
        [stroke stroke];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static const NSUInteger YZScriptFoldersMax = 32;
static const NSUInteger YZScriptFolderNameMax = 32;

// the catalogs of the scripts: names and which script is in which. kept beside the library, not in it, so the core that reads the library never
// meets it. a script is in one catalog or none, a catalog is gone from the list only when the person removes it
@interface YZScriptFolders : NSObject
+ (NSArray *)names;
+ (NSString *)folderOfScript:(NSString *)identifier;
+ (NSInteger)countIn:(NSString *)folder;
+ (NSString *)cleanName:(NSString *)text;
// nil when it worked, else what to tell the person
+ (NSString *)create:(NSString *)name;
+ (NSString *)rename:(NSString *)old to:(NSString *)name;
+ (NSString *)remove:(NSString *)name;
+ (NSString *)assignScript:(NSString *)identifier to:(NSString *)folder;
+ (void)keepOnly:(NSSet *)identifiers;
@end

@implementation YZScriptFolders

+ (NSString *)path { return [[YZSettings userscriptsDirectory] stringByAppendingString:@".folders.plist"]; }

+ (NSMutableDictionary *)readState {
    NSDictionary *stored = [NSDictionary dictionaryWithContentsOfFile:[self path]];
    NSArray *names = [stored objectForKey:@"folders"];
    NSDictionary *assign = [stored objectForKey:@"assign"];
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    [result setObject:[names isKindOfClass:[NSArray class]] ? [NSMutableArray arrayWithArray:names] : [NSMutableArray array] forKey:@"folders"];
    [result setObject:[assign isKindOfClass:[NSDictionary class]] ? [NSMutableDictionary dictionaryWithDictionary:assign] : [NSMutableDictionary dictionary] forKey:@"assign"];
    return result;
}

// a write that fails is told to the person: the catalogs would be gone at the next start
+ (NSString *)save:(NSMutableDictionary *)state {
    [state setObject:[NSNumber numberWithInt:1] forKey:@"version"];
    if (![state writeToFile:[self path] atomically:YES])
        return YZT(@"Не удалось сохранить каталоги");
    return nil;
}

+ (NSArray *)names { return [[self readState] objectForKey:@"folders"]; }

+ (NSString *)folderOfScript:(NSString *)identifier {
    NSMutableDictionary *state = [self readState];
    NSString *folder = [[state objectForKey:@"assign"] objectForKey:identifier];
    return [[state objectForKey:@"folders"] containsObject:folder] ? folder : nil;
}

+ (NSInteger)countIn:(NSString *)folder {
    NSInteger count = 0;
    NSDictionary *assign = [[self readState] objectForKey:@"assign"];
    for (NSString *key in assign)
        count += [[assign objectForKey:key] isEqualToString:folder] ? 1 : 0;
    return count;
}

+ (NSString *)cleanName:(NSString *)text {
    NSString *name = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [name length] > YZScriptFolderNameMax ? [name substringToIndex:YZScriptFolderNameMax] : name;
}

+ (BOOL)name:(NSString *)name existsIn:(NSArray *)names {
    for (NSString *other in names) {
        if ([other caseInsensitiveCompare:name] == NSOrderedSame)
            return YES;
    }
    return NO;
}

+ (NSString *)create:(NSString *)text {
    NSString *name = [self cleanName:text];
    if (![name length])
        return YZT(@"Нужно название каталога");
    NSMutableDictionary *state = [self readState];
    NSMutableArray *names = [state objectForKey:@"folders"];
    if ([self name:name existsIn:names])
        return YZT(@"Каталог с таким названием уже есть");
    if ([names count] >= YZScriptFoldersMax)
        return [NSString stringWithFormat:YZT(@"Каталогов уже %d, это предел"), (int)YZScriptFoldersMax];
    [names addObject:name];
    return [self save:state];
}

+ (NSString *)rename:(NSString *)old to:(NSString *)text {
    NSString *name = [self cleanName:text];
    if (![name length])
        return YZT(@"Нужно название каталога");
    NSMutableDictionary *state = [self readState];
    NSMutableArray *names = [state objectForKey:@"folders"];
    NSUInteger index = [names indexOfObject:old];
    if (index == NSNotFound)
        return YZT(@"Каталога уже нет");
    if ([old caseInsensitiveCompare:name] != NSOrderedSame && [self name:name existsIn:names])
        return YZT(@"Каталог с таким названием уже есть");
    [names replaceObjectAtIndex:index withObject:name];
    NSMutableDictionary *assign = [state objectForKey:@"assign"];
    for (NSString *key in [assign allKeys]) {
        if ([[assign objectForKey:key] isEqualToString:old])
            [assign setObject:name forKey:key];
    }
    return [self save:state];
}

+ (NSString *)remove:(NSString *)name {
    NSMutableDictionary *state = [self readState];
    [[state objectForKey:@"folders"] removeObject:name];
    NSMutableDictionary *assign = [state objectForKey:@"assign"];
    for (NSString *key in [assign allKeys]) {
        if ([[assign objectForKey:key] isEqualToString:name])
            [assign removeObjectForKey:key];
    }
    return [self save:state];
}

+ (NSString *)assignScript:(NSString *)identifier to:(NSString *)folder {
    NSMutableDictionary *state = [self readState];
    NSMutableDictionary *assign = [state objectForKey:@"assign"];
    if (folder) {
        if (![[state objectForKey:@"folders"] containsObject:folder])
            return YZT(@"Каталога уже нет");
        [assign setObject:folder forKey:identifier];
    } else {
        [assign removeObjectForKey:identifier];
    }
    return [self save:state];
}

// a script that was removed leaves no mark behind
+ (void)keepOnly:(NSSet *)identifiers {
    NSMutableDictionary *state = [self readState];
    NSMutableDictionary *assign = [state objectForKey:@"assign"];
    BOOL changed = NO;
    for (NSString *key in [assign allKeys]) {
        if (![identifiers containsObject:key]) {
            [assign removeObjectForKey:key];
            changed = YES;
        }
    }
    if (changed) {
        NSString *problem = [self save:state];
        if (problem)
            NSLog(@"yozora: the catalogs of the scripts could not be cleaned: %@", problem);
    }
}

@end

static const CGFloat YZScriptMargin = 20;
static const CGFloat YZScriptTile = 44;
static const CGFloat YZScriptTextLeft = 78;
static const CGFloat YZScriptBarHeight = 76;
static const CGFloat YZScriptChipsHeight = 48;
static const NSInteger YZScriptChipAll = 0;
static const NSInteger YZScriptChipNew = 10000;

// a row of the list: a tile with the first letter of the script, its name and what it is under it, the switch at the right edge
@interface YZScriptCell : UITableViewCell {
@public
    UILabel *letter;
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
    CGSize switchSize = [toggle sizeThatFits:CGSizeMake(80, 40)];
    toggle.frame = CGRectMake(width - YZScriptMargin - switchSize.width, (height - switchSize.height) / 2, switchSize.width, switchSize.height);
    CGFloat right = toggle.frame.origin.x - 12;
    self.textLabel.frame = CGRectMake(YZScriptTextLeft, height / 2 - 21, right - YZScriptTextLeft, 21);
    self.detailTextLabel.frame = CGRectMake(YZScriptTextLeft, height / 2 + 1, right - YZScriptTextLeft, 18);
    line.frame = CGRectMake(YZScriptTextLeft, height - 1, width - YZScriptTextLeft, 1);
}

- (void)dealloc {
    [letter release];
    [toggle release];
    [line release];
    [super dealloc];
}
@end

@implementation YZUserscriptsController

- (id)init {
    self = [super initWithNibName:nil bundle:nil];
    if (!self)
        return nil;
    _items = malloc(sizeof(yozora_userscript_item) * YOZORA_USERSCRIPTS_MAX);
    _rows = [[NSMutableArray alloc] init];
    return self;
}

- (void)dealloc {
    [YZCrash noteLifecycle:@"dealloc" object:self];
    _table.delegate = nil;
    _table.dataSource = nil;
    [_card release];
    [_bar release];
    [_logo release];
    [_titleLabel release];
    [_subtitleLabel release];
    [_paste release];
    [_upload release];
    [_chips release];
    [_table release];
    [_emptyLabel release];
    [_rows release];
    [_filter release];
    [_before release];
    [_fill removeFromSuperview];
    [_fill release];
    free(_items);
    [super dealloc];
}

- (const char *)directory { return [[YZSettings userscriptsDirectory] fileSystemRepresentation]; }

- (UIView *)dialogHost { return self.navigationController ? self.navigationController.view : self.view; }

- (void)loadView {
    UIView *root = [[UIView alloc] initWithFrame:[[UIScreen mainScreen] applicationFrame]];
    self.view = root;
    [root release];
    _card = [[UIView alloc] initWithFrame:CGRectZero];
    _card.layer.cornerRadius = [YZTheme sheetRadius];
    _card.clipsToBounds = YES;
    [self.view addSubview:_card];
    _bar = [[UIView alloc] initWithFrame:CGRectZero];
    [_card addSubview:_bar];
    _logo = [[UIImageView alloc] initWithImage:YZTampermonkeyLogo(48)];
    _logo.layer.shadowColor = [[UIColor blackColor] CGColor];
    _logo.layer.shadowOpacity = 0.28f;
    _logo.layer.shadowRadius = 6;
    _logo.layer.shadowOffset = CGSizeMake(0, 2);
    [_bar addSubview:_logo];
    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.backgroundColor = [UIColor clearColor];
    _titleLabel.font = [YZTheme boldSystemFontOfSize:17];
    [_bar addSubview:_titleLabel];
    _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _subtitleLabel.backgroundColor = [UIColor clearColor];
    _subtitleLabel.font = [YZTheme systemFontOfSize:12];
    [_bar addSubview:_subtitleLabel];
    _paste = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _paste.frame = CGRectMake(0, 0, 44, 44);
    _paste.layer.cornerRadius = 22;
    _paste.accessibilityLabel = YZT(@"Установить из буфера обмена");
    [_paste addTarget:self action:@selector(installFromClipboard) forControlEvents:UIControlEventTouchUpInside];
    YZMotionAttachBounce(_paste, 0.08f);
    [_bar addSubview:_paste];
    _upload = [[UIButton buttonWithType:UIButtonTypeCustom] retain];
    _upload.frame = CGRectMake(0, 0, 44, 44);
    _upload.layer.cornerRadius = 22;
    _upload.accessibilityLabel = YZT(@"Загрузить скрипт");
    [_upload addTarget:self action:@selector(uploadPressed) forControlEvents:UIControlEventTouchUpInside];
    YZMotionAttachBounce(_upload, 0.08f);
    [_bar addSubview:_upload];
    _chips = [[UIScrollView alloc] initWithFrame:CGRectZero];
    _chips.showsHorizontalScrollIndicator = NO;
    _chips.alwaysBounceHorizontal = YES;
    [_card addSubview:_chips];
    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.backgroundColor = [UIColor clearColor];
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.rowHeight = 72;
    _table.dataSource = self;
    _table.delegate = self;
    [_card addSubview:_table];
    _emptyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _emptyLabel.backgroundColor = [UIColor clearColor];
    _emptyLabel.textAlignment = YZTextAlignmentCenter;
    _emptyLabel.font = [YZTheme systemFontOfSize:14];
    _emptyLabel.numberOfLines = 0;
    _emptyLabel.userInteractionEnabled = NO;
    [_card addSubview:_emptyLabel];
}

- (void)styleButton:(UIButton *)button kind:(YZScriptGlyphKind)kind accent:(BOOL)accent {
    BOOL classic = [YZTheme isClassic];
    UIColor *fill = classic ? [YZClassic barMidColor] : (accent ? [YZTheme accentColor] : [YZTheme stateColor]);
    [YZClassic styleKey:button color:fill radius:9 modernRadius:22];
    UIImage *glyph;
    if (classic)
        glyph = [YZClassic stampedImage:YZScriptGlyph(kind, 22, [UIColor whiteColor])];
    else
        glyph = YZScriptGlyph(kind, 22, accent ? [UIColor whiteColor] : [YZTheme accentColor]);
    [button setImage:glyph forState:UIControlStateNormal];
    if (button.imageView.superview == button)
        [button bringSubviewToFront:button.imageView];
    [button setNeedsLayout];
}

- (void)restyle {
    self.view.backgroundColor = [YZTheme screenColor];
    YZPaintBehindScreens(self.navigationController);
    [YZTheme styleTransparentNavigationBar:self.navigationController.navigationBar];
    if (!_fill)
        _fill = [[YZBarFill alloc] initWithFrame:CGRectZero];
    [_fill applyTheme];
    YZInstallBarTitle(self, @"Tampermonkey", self, @selector(back));
    _card.backgroundColor = [YZTheme cardColor];
    _titleLabel.textColor = [YZTheme textColor];
    _subtitleLabel.textColor = [YZTheme subtleTextColor];
    _emptyLabel.textColor = [YZTheme subtleTextColor];
    [self styleButton:_paste kind:YZScriptGlyphClipboard accent:YES];
    [self styleButton:_upload kind:YZScriptGlyphUpload accent:NO];
    [self.view setNeedsLayout];
}

- (void)back { [self.navigationController popViewControllerAnimated:YES]; }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [YZCrash note:[NSString stringWithFormat:@"screen %@", NSStringFromClass([self class])]];
    [self restyle];
    _animateRows = YES;
    [self reload];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // the logo settles in once, with the spring of the rest of the app
    YZMotionAnimateEnter(_logo, CGAffineTransformMakeScale(0.7f, 0.7f), 0, YOZORA_MOTION_SPRING, 0);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = self.view.bounds.size.width, height = self.view.bounds.size.height;
    CGFloat top = [YZTheme barOverlap:self.navigationController.navigationBar];
    YZInstallBarTitle(self, @"Tampermonkey", self, @selector(back));
    [_fill placeInView:self.view controller:self];
    CGFloat side = 12;
    _card.frame = CGRectMake(side, top + 4, width - 2 * side, MAX((CGFloat)0, height - top - 4 - 12));
    CGFloat cw = _card.bounds.size.width, ch = _card.bounds.size.height;
    _bar.frame = CGRectMake(0, 0, cw, YZScriptBarHeight);
    _logo.frame = CGRectMake(16, (YZScriptBarHeight - 48) / 2, 48, 48);
    CGFloat right = cw - 16 - 22;
    _upload.center = CGPointMake(right, YZScriptBarHeight / 2);
    _paste.center = CGPointMake(right - 52, YZScriptBarHeight / 2);
    CGFloat textLeft = CGRectGetMaxX(_logo.frame) + 14;
    CGFloat textWidth = MAX((CGFloat)0, CGRectGetMinX(_paste.frame) - 10 - textLeft);
    _titleLabel.frame = CGRectMake(textLeft, YZScriptBarHeight / 2 - 20, textWidth, 22);
    _subtitleLabel.frame = CGRectMake(textLeft, YZScriptBarHeight / 2 + 2, textWidth, 16);
    _chips.frame = CGRectMake(0, YZScriptBarHeight, cw, YZScriptChipsHeight);
    CGFloat tableTop = YZScriptBarHeight + YZScriptChipsHeight;
    _table.frame = CGRectMake(0, tableTop, cw, MAX((CGFloat)0, ch - tableTop - 6));
    _emptyLabel.frame = CGRectMake(YZScriptMargin, tableTop + 18, cw - 2 * YZScriptMargin, MAX((CGFloat)0, [_emptyLabel sizeThatFits:CGSizeMake(MAX(cw - 2 * YZScriptMargin, (CGFloat)10), 2000)].height));
}

#pragma mark data

- (void)reload {
    int count = yozora_userscripts_list([self directory], _items, YOZORA_USERSCRIPTS_MAX);
    if (count < 0) {
        NSLog(@"yozora: the user scripts cannot be listed");
        count = 0;
    }
    _count = count;
    // by name, so a row keeps its place when a script is turned off or replaced
    qsort(_items, (size_t)_count, sizeof(yozora_userscript_item), YZUserscriptCompare);
    NSMutableSet *known = [NSMutableSet set];
    for (int i = 0; i < _count; ++i)
        [known addObject:[NSString stringWithUTF8String:_items[i].id]];
    [YZScriptFolders keepOnly:known];
    if (_filter && ![[YZScriptFolders names] containsObject:_filter]) {
        [_filter release];
        _filter = nil;
    }
    [self rebuildRows];
    [self rebuildChips];
    [self updateHeader];
    [_table reloadData];
    [self updateEmpty];
    // rows that came in with the screen or a new catalog are the only ones that move, a switch does not replay it
    [self performSelector:@selector(stopAnimatingRows) withObject:nil afterDelay:0];
}

- (void)stopAnimatingRows { _animateRows = NO; }

- (void)rebuildRows {
    [_rows removeAllObjects];
    for (int i = 0; i < _count; ++i) {
        if (_filter && ![[YZScriptFolders folderOfScript:[NSString stringWithUTF8String:_items[i].id]] isEqualToString:_filter])
            continue;
        [_rows addObject:[NSNumber numberWithInt:i]];
    }
}

- (const yozora_userscript_item *)itemAtRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)[_rows count])
        return NULL;
    return &_items[[[_rows objectAtIndex:(NSUInteger)row] intValue]];
}

- (void)updateHeader {
    int on = 0;
    for (int i = 0; i < _count; ++i)
        on += _items[i].enabled ? 1 : 0;
    _titleLabel.text = _count ? [NSString stringWithFormat:YZT(@"Включено %d из %d"), on, _count] : YZT(@"Скриптов нет");
    NSUInteger folders = [[YZScriptFolders names] count];
    _subtitleLabel.text = folders ? [NSString stringWithFormat:YZT(@"Каталогов: %lu"), (unsigned long)folders] : YZT(@"Каталогов нет");
}

- (void)updateEmpty {
    BOOL empty = [_rows count] == 0;
    if (empty) {
        _emptyLabel.text = _filter ? YZT(@"В каталоге пусто. Новые скрипты попадут сюда, а прежние можно перенести через меню скрипта")
                                   : YZT(@"Скриптов нет. Откройте ссылку на файл .user.js на странице, вставьте скрипт из буфера обмена или загрузите файл");
    }
    _emptyLabel.hidden = !empty;
    [self.view setNeedsLayout];
}

#pragma mark catalog chips

- (UIButton *)chipWithTitle:(NSString *)title glyph:(UIImage *)glyph selected:(BOOL)selected tag:(NSInteger)tag {
    UIButton *chip = [UIButton buttonWithType:UIButtonTypeCustom];
    BOOL classic = [YZTheme isClassic];
    UIColor *fill = selected ? (classic ? [YZClassic barMidColor] : [YZTheme accentColor]) : (classic ? [UIColor colorWithWhite:0.5f alpha:1] : [YZTheme stateColor]);
    [YZClassic styleKey:chip color:fill radius:9 modernRadius:16];
    chip.titleLabel.font = [YZTheme boldSystemFontOfSize:14];
    chip.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
    if (title)
        [chip setTitle:title forState:UIControlStateNormal];
    if (!classic)
        [chip setTitleColor:selected ? [UIColor whiteColor] : [YZTheme textColor] forState:UIControlStateNormal];
    if (glyph) {
        [chip setImage:glyph forState:UIControlStateNormal];
        chip.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, -6);
        chip.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 20);
    }
    chip.tag = tag;
    [chip addTarget:self action:@selector(chipTapped:) forControlEvents:UIControlEventTouchUpInside];
    YZMotionAttachBounce(chip, 0.06f);
    [chip sizeToFit];
    CGRect frame = chip.frame;
    frame.size.height = 32;
    frame.size.width = MAX(frame.size.width, (CGFloat)44);
    chip.frame = frame;
    return chip;
}

- (void)rebuildChips {
    NSArray *old = [[_chips subviews] copy];
    for (UIView *view in old)
        [view removeFromSuperview];
    [old release];
    NSArray *names = [YZScriptFolders names];
    CGFloat x = 16;
    NSMutableArray *chips = [NSMutableArray array];
    [chips addObject:[self chipWithTitle:[NSString stringWithFormat:@"%@ %d", YZT(@"Все"), _count] glyph:nil selected:_filter == nil tag:YZScriptChipAll]];
    for (NSUInteger i = 0; i < [names count]; ++i) {
        NSString *name = [names objectAtIndex:i];
        NSString *title = [NSString stringWithFormat:@"%@ %ld", name, (long)[YZScriptFolders countIn:name]];
        [chips addObject:[self chipWithTitle:title glyph:nil selected:[name isEqualToString:_filter] tag:(NSInteger)i + 1]];
    }
    UIImage *plus = [YZTheme icon:YZIconPlus size:16 color:[YZTheme isClassic] ? [UIColor whiteColor] : [YZTheme accentColor]];
    [chips addObject:[self chipWithTitle:YZT(@"Каталог") glyph:plus selected:NO tag:YZScriptChipNew]];
    for (UIButton *chip in chips) {
        CGRect frame = chip.frame;
        frame.origin = CGPointMake(x, (YZScriptChipsHeight - frame.size.height) / 2);
        chip.frame = frame;
        [_chips addSubview:chip];
        x = CGRectGetMaxX(frame) + 8;
    }
    _chips.contentSize = CGSizeMake(x + 8, YZScriptChipsHeight);
}

- (void)chipTapped:(UIButton *)chip {
    NSArray *names = [YZScriptFolders names];
    if (chip.tag == YZScriptChipNew) {
        [self askNewCatalogForScript:nil];
        return;
    }
    NSString *chosen = chip.tag == YZScriptChipAll || (NSUInteger)chip.tag > [names count] ? nil : [names objectAtIndex:(NSUInteger)chip.tag - 1];
    // a second tap on the open catalog is how its own menu is reached
    if (chosen && [chosen isEqualToString:_filter]) {
        [self showCatalogMenuFromChip:chip];
        return;
    }
    if ((chosen == nil && _filter == nil) || [chosen isEqualToString:_filter])
        return;
    [_filter release];
    _filter = [chosen copy];
    _animateRows = YES;
    [UIView transitionWithView:_card duration:0.18 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowUserInteraction animations:^{
        [self rebuildRows];
        [self rebuildChips];
        [_table reloadData];
        [_table setContentOffset:CGPointZero];
        [self updateEmpty];
    } completion:nil];
    [self performSelector:@selector(stopAnimatingRows) withObject:nil afterDelay:0];
}

#pragma mark menus and cards

- (void)showMenuTitles:(NSArray *)titles icons:(NSArray *)icons anchor:(CGPoint)anchor handler:(void (^)(NSInteger index))handler {
    YZPopupMenu *menu = [[YZPopupMenu alloc] initWithTitles:titles icons:icons handler:handler];
    [menu showInView:[self dialogHost] anchor:anchor];
    // the host holds it now and the menu goes away by itself
    [menu release];
}

- (NSNumber *)icon:(YZIcon)icon { return [NSNumber numberWithInt:(int)icon]; }

- (void)showProblem:(NSString *)problem {
    YZDialog *dialog = [YZDialog dialogWithTitle:YZT(@"Ошибка") message:problem cancelTitle:nil confirmTitle:YZT(@"Готово") destructive:NO handler:nil];
    [dialog showInView:[self dialogHost]];
}

- (void)showCatalogMenuFromChip:(UIButton *)chip {
    NSString *folder = [[_filter copy] autorelease];
    CGPoint anchor = [chip.superview convertPoint:CGPointMake(CGRectGetMidX(chip.frame), CGRectGetMaxY(chip.frame)) toView:[self dialogHost]];
    NSArray *titles = [NSArray arrayWithObjects:YZT(@"Переименовать"), YZT(@"Удалить каталог"), nil];
    NSArray *icons = [NSArray arrayWithObjects:[self icon:YZIconBrush], [self icon:YZIconDelete], nil];
    [self showMenuTitles:titles icons:icons anchor:anchor handler:^(NSInteger index) {
        if (index == 0)
            [self askRenameCatalog:folder];
        else if (index == 1)
            [self askRemoveCatalog:folder];
    }];
}

// a catalog of a name, for the new one or the renamed one. script is the id to put into a new catalog at once
- (void)askNewCatalogForScript:(NSString *)identifier {
    NSString *script = [[identifier copy] autorelease];
    YZDialog *dialog = [YZDialog dialogWithTitle:YZT(@"Новый каталог") message:YZT(@"Название каталога") cancelTitle:YZT(@"Отмена") confirmTitle:YZT(@"Создать")
                                     destructive:NO handler:^(NSInteger index, NSArray *texts) {
        if (index != 1 || ![texts count])
            return;
        NSString *name = [YZScriptFolders cleanName:[texts objectAtIndex:0]];
        NSString *problem = [YZScriptFolders create:name];
        if (!problem && script)
            problem = [YZScriptFolders assignScript:script to:name];
        [self reload];
        if (problem)
            [self showProblem:problem];
    }];
    [dialog setFieldPlaceholders:[NSArray arrayWithObject:YZT(@"Например, Для YouTube")] secureIndex:-1];
    [dialog showInView:[self dialogHost]];
}

- (void)askRenameCatalog:(NSString *)folder {
    YZDialog *dialog = [YZDialog dialogWithTitle:YZT(@"Переименовать каталог") message:YZT(@"Название каталога") cancelTitle:YZT(@"Отмена") confirmTitle:YZT(@"Готово")
                                     destructive:NO handler:^(NSInteger index, NSArray *texts) {
        if (index != 1 || ![texts count])
            return;
        NSString *name = [YZScriptFolders cleanName:[texts objectAtIndex:0]];
        NSString *problem = [YZScriptFolders rename:folder to:name];
        if (!problem && [_filter isEqualToString:folder]) {
            [_filter release];
            _filter = [name copy];
        }
        [self reload];
        if (problem)
            [self showProblem:problem];
    }];
    [dialog setFieldPlaceholders:[NSArray arrayWithObject:YZT(@"Название")] secureIndex:-1];
    [dialog setFieldTexts:[NSArray arrayWithObject:folder]];
    [dialog showInView:[self dialogHost]];
}

- (void)askRemoveCatalog:(NSString *)folder {
    YZDialog *dialog = [YZDialog dialogWithTitle:YZT(@"Удалить каталог?") message:YZT(@"Скрипты из него не удалятся, они вернутся в общий список")
                                     cancelTitle:YZT(@"Отмена") confirmTitle:YZT(@"Удалить") destructive:YES handler:^(NSInteger index, NSArray *texts) {
        (void)texts;
        if (index != 1)
            return;
        NSString *problem = [YZScriptFolders remove:folder];
        if ([_filter isEqualToString:folder]) {
            [_filter release];
            _filter = nil;
        }
        [self reload];
        if (problem)
            [self showProblem:problem];
    }];
    [dialog showInView:[self dialogHost]];
}

- (void)askMoveScript:(NSString *)identifier anchor:(CGPoint)anchor {
    NSString *script = [[identifier copy] autorelease];
    NSString *current = [YZScriptFolders folderOfScript:script];
    NSArray *names = [YZScriptFolders names];
    NSMutableArray *titles = [NSMutableArray array], *icons = [NSMutableArray array];
    for (NSString *name in names) {
        [titles addObject:name];
        [icons addObject:[self icon:[name isEqualToString:current] ? YZIconCheck : YZIconBookmarks]];
    }
    if (current) {
        [titles addObject:YZT(@"Убрать из каталога")];
        [icons addObject:[self icon:YZIconClose]];
    }
    [titles addObject:YZT(@"Новый каталог…")];
    [icons addObject:[self icon:YZIconPlus]];
    NSInteger count = (NSInteger)[names count];
    [self showMenuTitles:titles icons:icons anchor:anchor handler:^(NSInteger index) {
        if (index < 0)
            return;
        if (index < count) {
            NSString *problem = [YZScriptFolders assignScript:script to:[names objectAtIndex:(NSUInteger)index]];
            [self reload];
            if (problem)
                [self showProblem:problem];
        } else if (current && index == count) {
            NSString *problem = [YZScriptFolders assignScript:script to:nil];
            [self reload];
            if (problem)
                [self showProblem:problem];
        } else {
            [self askNewCatalogForScript:script];
        }
    }];
}

- (void)showDetailsOfItem:(const yozora_userscript_item *)item {
    NSMutableString *text = [NSMutableString string];
    if (item->description[0])
        [text appendFormat:@"%@\n\n", [NSString stringWithUTF8String:item->description]];
    [text appendFormat:YZT(@"Правил для адресов: %d"), item->rule_count];
    if (item->unsupported)
        [text appendFormat:@"\n%@ %d", YZT(@"Не будет работать (права GM_*, @require, @resource, регулярные выражения):"), item->unsupported];
    [text appendFormat:@"\n%@", item->grant_none ? YZT(@"Работает в мире страницы, без GM_*") : YZT(@"Работает в своём мире, с GM_*")];
    NSString *folder = [YZScriptFolders folderOfScript:[NSString stringWithUTF8String:item->id]];
    if (folder)
        [text appendFormat:@"\n%@ %@", YZT(@"Каталог:"), folder];
    YZDialog *dialog = [YZDialog dialogWithTitle:[NSString stringWithUTF8String:item->name] message:text cancelTitle:nil confirmTitle:YZT(@"Готово") destructive:NO handler:nil];
    [dialog showInView:[self dialogHost]];
}

- (void)copySourceOfScript:(NSString *)identifier {
    size_t length = 0;
    char *source = yozora_userscripts_read([self directory], [identifier UTF8String], &length);
    NSString *text = source ? [[[NSString alloc] initWithBytes:source length:length encoding:NSUTF8StringEncoding] autorelease] : nil;
    free(source);
    if (!text) {
        [self showProblem:YZT(@"Скрипт не удалось прочитать")];
        return;
    }
    [UIPasteboard generalPasteboard].string = text;
    YZDialog *dialog = [YZDialog dialogWithTitle:YZT(@"Код скопирован") message:YZT(@"Весь скрипт в буфере обмена") cancelTitle:nil confirmTitle:YZT(@"Готово") destructive:NO handler:nil];
    [dialog showInView:[self dialogHost]];
}

- (void)setScript:(NSString *)identifier enabled:(BOOL)enabled {
    yozora_userscript_status status = yozora_userscripts_set_enabled([self directory], [identifier UTF8String], enabled ? 1 : 0);
    if (status != YOZORA_USERSCRIPT_OK) {
        NSLog(@"yozora: the user script %@ could not be switched (%d)", identifier, (int)status);
        [self showProblem:YZUserscriptProblem(status)];
    }
    yozora_userscripts_reload();
}

- (void)removeScript:(NSString *)identifier {
    yozora_userscript_status status = yozora_userscripts_remove([self directory], [identifier UTF8String]);
    if (status != YOZORA_USERSCRIPT_OK && status != YOZORA_USERSCRIPT_MISSING) {
        NSLog(@"yozora: the user script %@ could not be removed (%d)", identifier, (int)status);
        [self showProblem:YZUserscriptProblem(status)];
    }
    yozora_userscripts_reload();
    [self reload];
}

- (void)askRemoveScript:(NSString *)identifier name:(NSString *)name {
    NSString *script = [[identifier copy] autorelease];
    YZDialog *dialog = [YZDialog dialogWithTitle:YZT(@"Удалить скрипт?") message:name cancelTitle:YZT(@"Отмена") confirmTitle:YZT(@"Удалить") destructive:YES
                                         handler:^(NSInteger index, NSArray *texts) {
        (void)texts;
        if (index == 1)
            [self removeScript:script];
    }];
    [dialog showInView:[self dialogHost]];
}

// the menu of a script opens from the row that was tapped
- (void)showMenuForRow:(NSInteger)row {
    const yozora_userscript_item *item = [self itemAtRow:row];
    if (!item)
        return;
    NSString *identifier = [NSString stringWithUTF8String:item->id];
    NSString *name = [NSString stringWithUTF8String:item->name];
    BOOL enabled = item->enabled != 0;
    NSMutableArray *titles = [NSMutableArray arrayWithObjects:enabled ? YZT(@"Выключить") : YZT(@"Включить"), YZT(@"Подробнее"), YZT(@"В каталог"), YZT(@"Копировать код"), YZT(@"Удалить"), nil];
    NSArray *icons = [NSArray arrayWithObjects:[self icon:enabled ? YZIconPause : YZIconPlay], [self icon:YZIconInfo], [self icon:YZIconBookmarks], [self icon:YZIconCopy], [self icon:YZIconDelete], nil];
    CGRect rect = [_table rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    CGPoint anchor = [_table convertPoint:CGPointMake(CGRectGetMaxX(rect) - 40, CGRectGetMidY(rect)) toView:[self dialogHost]];
    [self showMenuTitles:titles icons:icons anchor:anchor handler:^(NSInteger index) {
        switch (index) {
        case 0:
            [self setScript:identifier enabled:!enabled];
            [self reload];
            break;
        case 1: {
            for (int i = 0; i < _count; ++i) {
                if (strcmp(_items[i].id, [identifier UTF8String]) == 0) {
                    [self showDetailsOfItem:&_items[i]];
                    break;
                }
            }
            break;
        }
        case 2:
            [self askMoveScript:identifier anchor:anchor];
            break;
        case 3:
            [self copySourceOfScript:identifier];
            break;
        case 4:
            [self askRemoveScript:identifier name:name];
            break;
        default:
            break;
        }
    }];
}

#pragma mark install

// the install is asked and answered over this screen, which may be gone by then: it is kept until the answer comes
- (void)finishedInstall:(BOOL)installed problem:(NSString *)problem {
    if (problem)
        [self showProblem:problem];
    [self reload];
    // a script that arrived while a catalog is open goes into it
    if (installed && _filter && _before) {
        NSString *problemOfCatalog = nil;
        for (int i = 0; i < _count; ++i) {
            NSString *identifier = [NSString stringWithUTF8String:_items[i].id];
            if (![_before containsObject:identifier])
                problemOfCatalog = [YZScriptFolders assignScript:identifier to:_filter];
        }
        [self reload];
        if (problemOfCatalog)
            [self showProblem:problemOfCatalog];
    }
    [_before release];
    _before = nil;
    [self release];
}

- (void)rememberLibrary {
    NSMutableSet *ids = [NSMutableSet set];
    for (int i = 0; i < _count; ++i)
        [ids addObject:[NSString stringWithUTF8String:_items[i].id]];
    [_before release];
    _before = [ids retain];
}

- (void)installFromAddress:(NSString *)address {
    [self rememberLibrary];
    [self retain];
    [YZUserscriptInstaller installFromAddress:address inView:[self dialogHost] done:^(BOOL installed, NSString *name, NSString *problem) {
        (void)name;
        [self finishedInstall:installed problem:problem];
    }];
}

- (void)installSource:(NSString *)source {
    [self rememberLibrary];
    [self retain];
    [YZUserscriptInstaller installFromSource:source inView:[self dialogHost] done:^(BOOL installed, NSString *name, NSString *problem) {
        (void)name;
        [self finishedInstall:installed problem:problem];
    }];
}

// the clipboard is read when the key is pressed, not before: from ios 14 every read of it is shown to the person
- (void)installFromClipboard {
    NSString *text = [[UIPasteboard generalPasteboard] string];
    if (![text length] || [text rangeOfString:@"==UserScript=="].location == NSNotFound) {
        [self showProblem:YZT(@"В буфере обмена нет пользовательского скрипта")];
        return;
    }
    [self installSource:text];
}

- (void)uploadPressed {
    if (_picking)
        return;
    NSArray *titles = [NSArray arrayWithObjects:YZT(@"Из файла"), YZT(@"По адресу"), nil];
    NSArray *icons = [NSArray arrayWithObjects:[self icon:YZIconArrowUp], [self icon:YZIconLink], nil];
    CGPoint anchor = [_bar convertPoint:CGPointMake(CGRectGetMidX(_upload.frame), CGRectGetMaxY(_upload.frame)) toView:[self dialogHost]];
    [self showMenuTitles:titles icons:icons anchor:anchor handler:^(NSInteger index) {
        if (index == 0)
            [self addFromFile];
        else if (index == 1)
            [self addFromAddress];
    }];
}

- (void)addFromAddress {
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

// a file of the picker becomes the text of a script, anything that is not UTF-8 or is too big is told to the person
- (void)takeFileAtPath:(NSString *)path {
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    if ([[attributes objectForKey:NSFileSize] unsignedLongLongValue] > YZUserscriptDownloadLimit) {
        [self showProblem:YZUserscriptProblem(YOZORA_USERSCRIPT_TOO_LARGE)];
        return;
    }
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) {
        [self showProblem:YZT(@"Файл не удалось прочитать")];
        return;
    }
    NSString *source = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
    if (!source) {
        [self showProblem:YZT(@"Файл не в кодировке UTF-8")];
        return;
    }
    [self installSource:source];
}

// ios before 8 has no system picker: the sheet of the app lists the downloads folder (a script fetched by a page lands there), the storage of the
// device where the process may read it, and the system picker where there is one
- (void)pickFromSheet {
    NSString *accept = @".js";
    if (![YZFilePicker hasSourceForAccept:accept]) {
        [self showProblem:YZT(@"Выбирать нечего: скачайте файл .user.js в Yozora, он появится в «Загрузках», или вставьте скрипт из буфера обмена")];
        return;
    }
    _picking = YES;
    __block YZUserscriptsController *me = self;
    YZFilePicker *picker = [[[YZFilePicker alloc] initWithHost:self accept:accept multiple:NO bottomInset:0 completion:^(NSArray *paths) {
        me->_picking = NO;
        if ([paths count])
            [me takeFileAtPath:[paths objectAtIndex:0]];
    }] autorelease];
    [picker present];
}

// UIDocumentPickerViewController came with ios 8, looked up at run time, the armv7 sdk has none
- (void)addFromFile {
    if (_picking)
        return;
    Class pickerClass = NSClassFromString(@"UIDocumentPickerViewController");
    SEL initializer = NSSelectorFromString(@"initWithDocumentTypes:inMode:");
    id picker = [pickerClass alloc];
    if (!pickerClass || ![picker respondsToSelector:initializer]) {
        [picker release];
        [self pickFromSheet];
        return;
    }
    // the import mode copies the file into the app, so it can be read after the picker is gone. ios 10 throws from the initializer when the app
    // has no iCloud entitlement, the sheet of the app takes over then
    id made = nil;
    @try {
        made = ((id (*)(id, SEL, NSArray *, NSInteger))(void *)objc_msgSend)(picker, initializer, [NSArray arrayWithObject:@"public.item"], 0);
    } @catch (NSException *exception) {
        NSLog(@"yozora: the document picker refused to start: %@: %@", [exception name], [exception reason]);
        [self pickFromSheet];
        return;
    }
    picker = made;
    [picker setValue:self forKey:@"delegate"];
    _picking = YES;
    [self presentViewController:[picker autorelease] animated:YES completion:nil];
}

- (void)documentPicker:(id)picker didPickDocumentsAtURLs:(NSArray *)urls {
    (void)picker;
    _picking = NO;
    NSURL *url = [urls count] ? [urls objectAtIndex:0] : nil;
    // the picker closes itself, and a card shown while it is leaving would end up under it
    [self performSelector:@selector(takePickedPath:) withObject:[url isFileURL] ? [url path] : (id)[NSNull null] afterDelay:0.4];
}

- (void)takePickedPath:(id)path {
    if ([path isKindOfClass:[NSString class]])
        [self takeFileAtPath:path];
    else
        [self showProblem:YZT(@"Файл не удалось прочитать")];
}

// the single selection of ios 8 to 10
- (void)documentPicker:(id)picker didPickDocumentAtURL:(NSURL *)url {
    [self documentPicker:picker didPickDocumentsAtURLs:url ? [NSArray arrayWithObject:url] : nil];
}

- (void)documentPickerWasCancelled:(id)picker {
    (void)picker;
    _picking = NO;
}

#pragma mark table

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    (void)table;
    (void)section;
    return (NSInteger)[_rows count];
}

- (void)toggled:(UISwitch *)toggle {
    NSInteger row = toggle.tag;
    const yozora_userscript_item *item = [self itemAtRow:row];
    if (!item)
        return;
    NSString *identifier = [NSString stringWithUTF8String:item->id];
    yozora_userscript_status status = yozora_userscripts_set_enabled([self directory], item->id, toggle.on ? 1 : 0);
    if (status != YOZORA_USERSCRIPT_OK) {
        NSLog(@"yozora: the user script %@ could not be switched (%d)", identifier, (int)status);
        [self showProblem:YZUserscriptProblem(status)];
        [self reload];
        return;
    }
    _items[[[_rows objectAtIndex:(NSUInteger)row] intValue]].enabled = toggle.on ? 1 : 0;
    yozora_userscripts_reload();
    [self updateHeader];
    // the tile and the name follow the switch with a fade instead of a jump
    YZScriptCell *cell = (YZScriptCell *)[_table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    BOOL enabled = toggle.on;
    [UIView animateWithDuration:0.2 animations:^{
        cell->letter.alpha = enabled ? 1 : 0.4f;
        cell.textLabel.textColor = enabled ? [YZTheme textColor] : [YZTheme subtleTextColor];
    }];
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    static NSString *identifier = @"script";
    YZScriptCell *cell = (YZScriptCell *)[table dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[[YZScriptCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier] autorelease];
        [cell->toggle addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
    }
    cell.backgroundColor = [UIColor clearColor];
    cell.textLabel.backgroundColor = [UIColor clearColor];
    cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    cell.detailTextLabel.textColor = [YZTheme subtleTextColor];
    cell->line.backgroundColor = [YZTheme separatorColor];
    const yozora_userscript_item *item = [self itemAtRow:path.row];
    if (!item)
        return cell;
    NSString *name = [NSString stringWithUTF8String:item->name];
    cell->letter.text = [[name substringToIndex:MIN((NSUInteger)1, [name length])] uppercaseString];
    cell->letter.backgroundColor = [YZTheme tileColorForHost:name];
    // a script that is off is dimmed, the switch alone would be easy to miss
    BOOL enabled = item->enabled != 0;
    cell->letter.alpha = enabled ? 1 : 0.4f;
    cell.textLabel.textColor = enabled ? [YZTheme textColor] : [YZTheme subtleTextColor];
    cell.textLabel.text = item->version[0] ? [NSString stringWithFormat:@"%@  %s", name, item->version] : name;
    NSString *description = item->description[0] ? [NSString stringWithUTF8String:item->description] : [NSString stringWithFormat:YZT(@"Правил для адресов: %d"), item->rule_count];
    // the full list names the catalog of a script, a catalog's own list does not repeat it
    NSString *folder = _filter ? nil : [YZScriptFolders folderOfScript:[NSString stringWithUTF8String:item->id]];
    cell.detailTextLabel.text = folder ? [NSString stringWithFormat:@"%@ · %@", folder, description] : description;
    cell->toggle.tag = path.row;
    cell->toggle.on = enabled;
    [cell setNeedsLayout];
    return cell;
}

- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    (void)table;
    if (_animateRows)
        YZMotionAnimateEnter(cell.contentView, CGAffineTransformMakeTranslation(0, 18), 0, YOZORA_MOTION_ENTER, MIN((NSTimeInterval)path.row, 8) * 0.035);
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    [self showMenuForRow:path.row];
}

- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path {
    (void)table;
    (void)path;
    return YES;
}

- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    (void)table;
    const yozora_userscript_item *item = [self itemAtRow:path.row];
    if (style != UITableViewCellEditingStyleDelete || !item)
        return;
    [self removeScript:[NSString stringWithUTF8String:item->id]];
}

- (NSString *)tableView:(UITableView *)table titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)path {
    (void)table;
    (void)path;
    return YZT(@"Удалить");
}

@end
