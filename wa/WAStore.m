#import "WAStore.h"
#include <CommonCrypto/CommonDigest.h>

// a file name for a chat name or a message id: the names hold any character, the digest does not
static NSString *WAKey(NSString *text) {
    NSData *bytes = [text dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1([bytes bytes], (CC_LONG)[bytes length], digest);
    NSMutableString *key = [NSMutableString stringWithCapacity:CC_SHA1_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; ++i)
        [key appendFormat:@"%02x", digest[i]];
    return key;
}

static id WARead(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
}

@implementation WAStore
@synthesize chats = _chats;

+ (WAStore *)sharedStore {
    static WAStore *store;
    if (!store)
        store = [[WAStore alloc] init];
    return store;
}

- (id)init {
    self = [super init];
    if (!self)
        return nil;
    // Documents/Chats, in the Files app with the profile and the downloads. the store of an older version moves there once
    NSArray *roots = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    _root = [[[roots objectAtIndex:0] stringByAppendingPathComponent:@"Chats"] retain];
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *support = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) objectAtIndex:0];
    NSString *old = [support stringByAppendingPathComponent:@"WhatsApp"];
    if ([files fileExistsAtPath:old] && ![files fileExistsAtPath:_root])
        [files moveItemAtPath:old toPath:_root error:NULL];
    NSDictionary *owner = [NSDictionary dictionaryWithObject:[NSNumber numberWithUnsignedLong:0700] forKey:NSFilePosixPermissions];
    for (NSString *part in [NSArray arrayWithObjects:@"chats", @"pictures", @"avatars", nil])
        [files createDirectoryAtPath:[_root stringByAppendingPathComponent:part] withIntermediateDirectories:YES attributes:owner error:NULL];
    // the messages are the account: not in the backups of the phone
    [[NSURL fileURLWithPath:_root] setResourceValue:[NSNumber numberWithBool:YES] forKey:NSURLIsExcludedFromBackupKey error:NULL];
    _queue = dispatch_queue_create("whatsapp.store", DISPATCH_QUEUE_SERIAL);
    _chatsByName = [[NSMutableDictionary alloc] init];
    NSDictionary *state = WARead([_root stringByAppendingPathComponent:@"state.json"]);
    _linked = [[state objectForKey:@"linked"] boolValue];
    NSArray *chats = [state objectForKey:@"chats"];
    _chats = [([chats isKindOfClass:[NSArray class]] ? chats : [NSArray array]) retain];
    return self;
}

- (BOOL)linked {
    return _linked;
}

- (void)setLinked:(BOOL)linked {
    if (linked == _linked)
        return;
    _linked = linked;
    [self writeState];
}

- (void)saveChats:(NSArray *)chats {
    if ([chats isEqual:_chats])
        return;
    [chats retain];
    [_chats release];
    _chats = chats;
    [self writeState];
}

- (void)writeState {
    NSDictionary *state = [NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithBool:_linked], @"linked", _chats, @"chats", nil];
    [self write:state to:[_root stringByAppendingPathComponent:@"state.json"]];
}

- (void)write:(id)object to:(NSString *)path {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
    if (!data)
        return;
    dispatch_async(_queue, ^{
        [data writeToFile:path options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication error:NULL];
    });
}

- (NSString *)chatPath:(NSString *)name {
    return [[_root stringByAppendingPathComponent:@"chats"] stringByAppendingPathComponent:[WAKey(name) stringByAppendingPathExtension:@"json"]];
}

- (NSDictionary *)chatNamed:(NSString *)name {
    if (![name length])
        return nil;
    NSDictionary *chat = [_chatsByName objectForKey:name];
    if (chat)
        return chat;
    chat = WARead([self chatPath:name]);
    if (![chat isKindOfClass:[NSDictionary class]])
        return nil;
    [_chatsByName setObject:chat forKey:name];
    return chat;
}

- (void)saveChat:(NSDictionary *)chat {
    NSString *name = [chat objectForKey:@"name"];
    if (![name length] || [chat isEqual:[_chatsByName objectForKey:name]])
        return;
    [_chatsByName setObject:chat forKey:name];
    [self write:chat to:[self chatPath:name]];
}

- (NSString *)picturePath:(NSString *)folder key:(NSString *)key {
    return [[_root stringByAppendingPathComponent:folder] stringByAppendingPathComponent:[WAKey(key) stringByAppendingPathExtension:@"jpg"]];
}

- (UIImage *)pictureOfMessage:(NSString *)identifier {
    return [identifier length] ? [UIImage imageWithContentsOfFile:[self picturePath:@"pictures" key:identifier]] : nil;
}

- (void)savePicture:(UIImage *)picture ofMessage:(NSString *)identifier {
    NSData *data = UIImageJPEGRepresentation(picture, 0.8f);
    NSString *path = [self picturePath:@"pictures" key:identifier];
    if (data)
        dispatch_async(_queue, ^{ [data writeToFile:path atomically:YES]; });
}

- (UIImage *)avatarOfChat:(NSString *)name {
    return [name length] ? [UIImage imageWithContentsOfFile:[self picturePath:@"avatars" key:name]] : nil;
}

- (void)saveAvatar:(UIImage *)avatar ofChat:(NSString *)name {
    NSData *data = UIImageJPEGRepresentation(avatar, 0.85f);
    NSString *path = [self picturePath:@"avatars" key:name];
    if (data)
        dispatch_async(_queue, ^{ [data writeToFile:path atomically:YES]; });
}

- (void)forgetEverything {
    _linked = NO;
    [_chats release];
    _chats = [[NSArray alloc] init];
    [_chatsByName removeAllObjects];
    NSString *root = _root;
    dispatch_async(_queue, ^{
        NSFileManager *files = [NSFileManager defaultManager];
        for (NSString *part in [NSArray arrayWithObjects:@"chats", @"pictures", @"avatars", nil]) {
            NSString *folder = [root stringByAppendingPathComponent:part];
            for (NSString *file in [files contentsOfDirectoryAtPath:folder error:NULL])
                [files removeItemAtPath:[folder stringByAppendingPathComponent:file] error:NULL];
        }
    });
    [self writeState];
}

- (void)dealloc {
    [_root release];
    dispatch_release(_queue);
    [_chatsByName release];
    [_chats release];
    [super dealloc];
}
@end
