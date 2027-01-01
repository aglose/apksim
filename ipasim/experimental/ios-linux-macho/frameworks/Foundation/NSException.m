// NSException, NSAssertionHandler, NSError. APX_NO_ARC
#import "Foundation_Private.h"
#include <errno.h>
#ifndef EROFS
#define EROFS 30
#endif
#ifndef ENAMETOOLONG
#define ENAMETOOLONG 63
#endif
#ifndef EDQUOT
#define EDQUOT 69
#endif

NSExceptionName const NSGenericException = @"NSGenericException", NSRangeException = @"NSRangeException",
    NSInvalidArgumentException = @"NSInvalidArgumentException",
    NSInternalInconsistencyException = @"NSInternalInconsistencyException", NSMallocException = @"NSMallocException",
    NSObjectInaccessibleException = @"NSObjectInaccessibleException",
    NSObjectNotAvailableException = @"NSObjectNotAvailableException",
    NSDestinationInvalidException = @"NSDestinationInvalidException",
    NSPortTimeoutException = @"NSPortTimeoutException", NSInvalidSendPortException = @"NSInvalidSendPortException",
    NSInvalidReceivePortException = @"NSInvalidReceivePortException", NSPortSendException = @"NSPortSendException",
    NSPortReceiveException = @"NSPortReceiveException", NSOldStyleException = @"NSOldStyleException",
    NSInconsistentArchiveException = @"NSInconsistentArchiveException";
NSString *const NSAssertionHandlerKey = @"NSAssertionHandler";

static NSUncaughtExceptionHandler *app_handler;
static void uncaught(id thrown) {  // the runtime logs it and ends the process afterwards
  if (app_handler && [thrown isKindOfClass:[NSException class]]) app_handler(thrown);
}
NSUncaughtExceptionHandler *NSGetUncaughtExceptionHandler(void) { return app_handler; }
void NSSetUncaughtExceptionHandler(NSUncaughtExceptionHandler *h) { app_handler = h; }

@implementation NSException {
  NSString *_name, *_reason;
  NSDictionary *_userInfo;
  NSArray *_stack;  // where it was thrown
}
@synthesize name = _name, reason = _reason, userInfo = _userInfo;
static id about_to_throw(id thrown) {
  if ([thrown isKindOfClass:[NSException class]] && !((NSException *)thrown)->_stack)
    ((NSException *)thrown)->_stack = [[NSThread callStackReturnAddresses] retain];
  return thrown;
}
static void mutated(id collection) {
  APXRaise(NSGenericException, @"*** Collection <%s: %p> was mutated while being enumerated.",
           object_getClassName(collection), collection);
}
+ (void)load {
  objc_setUncaughtExceptionHandler(uncaught);
  objc_setExceptionPreprocessor(about_to_throw);
  objc_setEnumerationMutationHandler(mutated);
}
- (id)initWithName:(NSExceptionName)name reason:(NSString *)reason userInfo:(NSDictionary *)userInfo {
  if ((self = [super init])) {
    _name = [name copy];
    _reason = [reason copy];
    _userInfo = [userInfo copy];
  }
  return self;
}
- (id)init { return [self initWithName:@"" reason:nil userInfo:nil]; }
- (void)dealloc {
  [_name release];
  [_reason release];
  [_userInfo release];
  [_stack release];
  [super dealloc];
}
+ (NSException *)exceptionWithName:(NSExceptionName)name reason:(NSString *)reason userInfo:(NSDictionary *)info {
  return [[[self alloc] initWithName:name reason:reason userInfo:info] autorelease];
}
- (void)raise { objc_exception_throw(self); }
+ (void)raise:(NSExceptionName)name format:(NSString *)format, ... {
  va_list args;
  va_start(args, format);
  [self raise:name format:format arguments:args];
  va_end(args);
}
+ (void)raise:(NSExceptionName)name format:(NSString *)format arguments:(va_list)args {
  NSString *reason = [[[NSString alloc] initWithFormat:format arguments:args] autorelease];
  [[self exceptionWithName:name reason:reason userInfo:nil] raise];
}
- (NSArray *)callStackReturnAddresses { return _stack ?: [NSArray array]; }
- (NSArray *)callStackSymbols { return APXCallSymbols(_stack); }
- (NSString *)description { return _reason ?: _name; }
- (BOOL)isEqual:(id)other {
  if (self == other) return YES;
  if (![other isKindOfClass:[NSException class]]) return NO;
  NSException *e = other;
#define SAME(a, b) ((a) == (b) || [(a) isEqual:(b)])
  return SAME(_name, e->_name) && SAME(_reason, e->_reason) && SAME(_userInfo, e->_userInfo);
}
- (NSUInteger)hash { return [_name hash]; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_name forKey:@"NS.name"];
  [c encodeObject:_reason forKey:@"NS.reason"];
  [c encodeObject:_userInfo forKey:@"NS.userinfo"];
}
- (id)initWithCoder:(NSCoder *)c {
  return [self initWithName:[c decodeObjectForKey:@"NS.name"] reason:[c decodeObjectForKey:@"NS.reason"]
                   userInfo:[c decodeObjectForKey:@"NS.userinfo"]];
}
@end

@implementation NSAssertionHandler
+ (NSAssertionHandler *)currentHandler {
  NSMutableDictionary *d = [[NSThread currentThread] threadDictionary];
  NSAssertionHandler *h = [d objectForKey:NSAssertionHandlerKey];
  if (!h) {
    h = [[[self alloc] init] autorelease];
    [d setObject:h forKey:NSAssertionHandlerKey];
  }
  return h;
}
- (void)handleFailureInMethod:(SEL)sel object:(id)object file:(NSString *)file lineNumber:(NSInteger)line
                  description:(NSString *)format, ... {
  va_list args;
  va_start(args, format);
  NSString *text = format ? [[[NSString alloc] initWithFormat:format arguments:args] autorelease] : nil;
  va_end(args);
  NSLog(@"*** Assertion failure in %@, %@:%ld", APXMethodName(object, sel), [file lastPathComponent], (long)line);
  [NSException raise:NSInternalInconsistencyException format:@"%@", text];
}
- (void)handleFailureInFunction:(NSString *)function file:(NSString *)file lineNumber:(NSInteger)line
                    description:(NSString *)format, ... {
  va_list args;
  va_start(args, format);
  NSString *text = format ? [[[NSString alloc] initWithFormat:format arguments:args] autorelease] : nil;
  va_end(args);
  NSLog(@"*** Assertion failure in %@, %@:%ld", function, [file lastPathComponent], (long)line);
  [NSException raise:NSInternalInconsistencyException format:@"%@", text];
}
@end

// ---- NSError ----
NSErrorDomain const NSCocoaErrorDomain = @"NSCocoaErrorDomain", NSPOSIXErrorDomain = @"NSPOSIXErrorDomain",
    NSOSStatusErrorDomain = @"NSOSStatusErrorDomain", NSMachErrorDomain = @"NSMachErrorDomain";
NSErrorUserInfoKey const NSUnderlyingErrorKey = @"NSUnderlyingError",
    NSMultipleUnderlyingErrorsKey = @"NSMultipleUnderlyingErrorsKey",
    NSLocalizedDescriptionKey = @"NSLocalizedDescription",
    NSLocalizedFailureReasonErrorKey = @"NSLocalizedFailureReason",
    NSLocalizedRecoverySuggestionErrorKey = @"NSLocalizedRecoverySuggestion",
    NSLocalizedRecoveryOptionsErrorKey = @"NSLocalizedRecoveryOptions",
    NSRecoveryAttempterErrorKey = @"NSRecoveryAttempter", NSHelpAnchorErrorKey = @"NSHelpAnchor",
    NSDebugDescriptionErrorKey = @"NSDebugDescription", NSLocalizedFailureErrorKey = @"NSLocalizedFailure",
    NSStringEncodingErrorKey = @"NSStringEncoding", NSURLErrorKey = @"NSURL", NSFilePathErrorKey = @"NSFilePath";

static NSMutableDictionary *providers;
static NSString *cocoa_reason(NSInteger code) {
  switch (code) {
    case NSFileNoSuchFileError: case NSFileReadNoSuchFileError: return @"The file doesn’t exist.";
    case NSFileReadNoPermissionError: case NSFileWriteNoPermissionError:
      return @"You don’t have permission.";
    case NSFileReadCorruptFileError: case NSPropertyListReadCorruptError:
      return @"The data isn’t in the correct format.";
    case NSFileReadInapplicableStringEncodingError: return @"The text encoding isn’t applicable.";
    case NSFileReadUnknownStringEncodingError: return @"The text encoding of its contents can’t be determined.";
    case NSFileWriteFileExistsError: return @"An item with the same name already exists.";
    case NSFileWriteOutOfSpaceError: return @"There isn’t enough space.";
    case NSFileWriteVolumeReadOnlyError: return @"The volume is read only.";
    default: return nil;
  }
}
// The sentence iOS makes for its own file errors, which apps show in alerts.
static NSString *cocoa_description(NSInteger code, NSDictionary *info) {
  NSString *path = [info objectForKey:NSFilePathErrorKey] ?: [[info objectForKey:NSURLErrorKey] path];
  NSString *name = [path lastPathComponent], *folder = [[path stringByDeletingLastPathComponent] lastPathComponent];
  switch (code) {
    case NSFileNoSuchFileError:
      return name ? [NSString stringWithFormat:@"“%@” couldn’t be removed.", name] : @"The file doesn’t exist.";
    case NSFileReadNoSuchFileError:
      return name ? [NSString stringWithFormat:@"The file “%@” couldn’t be opened because there is no such file.", name]
                  : @"The file couldn’t be opened because there is no such file.";
    case NSFileReadNoPermissionError:
      return name ? [NSString stringWithFormat:@"The file “%@” couldn’t be opened because you don’t have permission to "
                                                "view it.", name]
                  : @"The file couldn’t be opened because you don’t have permission to view it.";
    case NSFileReadCorruptFileError: case NSPropertyListReadCorruptError:
      return name ? [NSString
                        stringWithFormat:@"The file “%@” couldn’t be opened because it isn’t in the correct format.",
                                         name]
                  : @"The data couldn’t be read because it isn’t in the correct format.";
    case NSFileReadUnknownError:
      return name ? [NSString stringWithFormat:@"The file “%@” couldn’t be opened.", name]
                  : @"The file couldn’t be opened.";
    case NSFileReadInapplicableStringEncodingError:
      return name ? [NSString
                        stringWithFormat:@"The file “%@” couldn’t be opened using the specified text encoding.", name]
                  : @"The file couldn’t be opened using the specified text encoding.";
    case NSFileWriteNoPermissionError:
      return name ? [NSString stringWithFormat:@"You don’t have permission to save the file “%@” in the folder “%@”.",
                                               name, folder]
                  : @"You don’t have permission to save the file.";
    case NSFileWriteFileExistsError:
      return name ? [NSString
                        stringWithFormat:@"The file “%@” couldn’t be saved in the folder “%@” because a file with the "
                                          "same name already exists.",
                                         name, folder]
                  : @"The file couldn’t be saved because a file with the same name already exists.";
    case NSFileWriteUnknownError: case NSFileWriteOutOfSpaceError: case NSFileWriteVolumeReadOnlyError:
      return name ? [NSString stringWithFormat:@"The file “%@” couldn’t be saved in the folder “%@”.", name, folder]
                  : @"The file couldn’t be saved.";
    case NSPropertyListWriteInvalidError:
      return @"The data couldn’t be written because it isn’t in the correct format.";
    case NSCoderReadCorruptError: return @"The data couldn’t be read because it isn’t in the correct format.";
    case NSCoderValueNotFoundError: return @"The data couldn’t be read because it is missing.";
    case NSUserCancelledError: return @"The operation was cancelled.";
    default: return nil;
  }
}

// An error of Swift's is an object of a subclass whose memory Swift lays out itself, in this order (ErrorObject.h in its runtime).
@implementation NSError {
  void *_reserved;
  NSInteger _code;
  NSErrorDomain _domain;
  NSDictionary *_userInfo;
}
@synthesize domain = _domain, code = _code;
- (id)initWithDomain:(NSErrorDomain)domain code:(NSInteger)code userInfo:(NSDictionary *)info {
  if ((self = [super init])) {
    _domain = [domain copy];
    _code = code;
    _userInfo = [info copy];
  }
  return self;
}
- (id)init { return [self initWithDomain:@"" code:0 userInfo:nil]; }
- (void)dealloc {
  [_domain release];
  [_userInfo release];
  [super dealloc];
}
+ (id)errorWithDomain:(NSErrorDomain)domain code:(NSInteger)code userInfo:(NSDictionary *)info {
  return [[[self alloc] initWithDomain:domain code:code userInfo:info] autorelease];
}
- (NSDictionary *)userInfo { return _userInfo ?: [NSDictionary dictionary]; }
- (id)_apxValueNamed:(NSString *)key {
  id v = [_userInfo objectForKey:key];
  if (v || !providers || !_domain) return v;
  id (^provider)(NSError *, NSString *) = [NSError userInfoValueProviderForDomain:_domain];
  return provider ? provider(self, key) : nil;
}
- (NSString *)localizedDescription {
  NSString *s = [self _apxValueNamed:NSLocalizedDescriptionKey];
  if (s) return s;
  NSString *reason = [self localizedFailureReason], *failure = [self _apxValueNamed:NSLocalizedFailureErrorKey];
  if (failure) return reason ? [NSString stringWithFormat:@"%@ %@", failure, reason] : failure;
  if ([_domain isEqualToString:NSCocoaErrorDomain] && ![self _apxValueNamed:NSLocalizedFailureReasonErrorKey] &&
      (s = cocoa_description(_code, _userInfo)))
    return s;
  if (reason) return [NSString stringWithFormat:@"The operation couldn’t be completed. %@", reason];
  return [NSString stringWithFormat:@"The operation couldn’t be completed. (%@ error %ld.)", _domain, (long)_code];
}
- (NSString *)localizedFailureReason {
  NSString *s = [self _apxValueNamed:NSLocalizedFailureReasonErrorKey];
  if (s) return s;
  if ([_domain isEqualToString:NSCocoaErrorDomain]) return cocoa_reason(_code);
  if ([_domain isEqualToString:NSPOSIXErrorDomain]) return [NSString stringWithUTF8String:strerror((int)_code)];
  return nil;
}
- (NSString *)localizedRecoverySuggestion { return [self _apxValueNamed:NSLocalizedRecoverySuggestionErrorKey]; }
- (NSArray *)localizedRecoveryOptions { return [self _apxValueNamed:NSLocalizedRecoveryOptionsErrorKey]; }
- (id)recoveryAttempter { return [self _apxValueNamed:NSRecoveryAttempterErrorKey]; }
- (NSString *)helpAnchor { return [self _apxValueNamed:NSHelpAnchorErrorKey]; }
- (NSArray *)underlyingErrors {
  NSMutableArray *all = [NSMutableArray array];
  id one = [_userInfo objectForKey:NSUnderlyingErrorKey];
  if (one) [all addObject:one];
  [all addObjectsFromArray:[_userInfo objectForKey:NSMultipleUnderlyingErrorsKey] ?: [NSArray array]];
  return all;
}
+ (void)setUserInfoValueProviderForDomain:(NSErrorDomain)domain
                                 provider:(id (^)(NSError *, NSErrorUserInfoKey))provider {
  @synchronized([NSError class]) {
    if (!providers) providers = [[NSMutableDictionary alloc] init];
    if (provider) [providers setObject:[[provider copy] autorelease] forKey:domain];
    else [providers removeObjectForKey:domain];
  }
}
+ (id (^)(NSError *, NSErrorUserInfoKey))userInfoValueProviderForDomain:(NSErrorDomain)domain {
  @synchronized([NSError class]) { return [[[providers objectForKey:domain] retain] autorelease]; }
}
- (NSString *)description {
  APXBuf b = {0};
  APXBufStr(&b, [NSString stringWithFormat:@"Error Domain=%@ Code=%ld", _domain, (long)_code]);
  NSString *text = [self _apxValueNamed:NSLocalizedDescriptionKey];
  NSMutableDictionary *rest = [[_userInfo mutableCopy] autorelease];
  [rest removeObjectForKey:NSLocalizedDescriptionKey];
  if (text) APXBufStr(&b, [NSString stringWithFormat:@" \"%@\"", text]);
  else if (!_userInfo) APXBufStr(&b, [NSString stringWithFormat:@" \"%@\"", @"(null)"]);
  else APXBufStr(&b, [NSString stringWithFormat:@" \"%@\"", [self localizedDescription]]);
  if ([_userInfo count]) {
    APXBufAscii(&b, " UserInfo={", 11);
    NSUInteger i = 0;
    for (NSString *key in _userInfo) {
      if (i++) APXBufAscii(&b, ", ", 2);
      APXBufStr(&b, [NSString stringWithFormat:@"%@=%@", key, [_userInfo objectForKey:key]]);
    }
    APXBufAscii(&b, "}", 1);
  }
  return APXBufString(&b);
}
- (BOOL)isEqual:(id)other {
  if (self == other) return YES;
  if (![other isKindOfClass:[NSError class]]) return NO;
  NSError *e = other;
  return _code == e->_code && SAME(_domain, e->_domain) && [[self userInfo] isEqual:[e userInfo]];
}
- (NSUInteger)hash { return [_domain hash] ^ (NSUInteger)_code; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_domain forKey:@"NSDomain"];
  [c encodeInteger:_code forKey:@"NSCode"];
  [c encodeObject:_userInfo forKey:@"NSUserInfo"];
}
- (id)initWithCoder:(NSCoder *)c {
  NSMutableSet *kinds = [NSMutableSet setWithObjects:[NSDictionary class], [NSArray class], [NSString class], [NSNumber class], [NSData class], [NSDate class], [NSURL class], [NSError class], nil];
  if ([c allowedClasses]) [kinds unionSet:[c allowedClasses]];
  return [self initWithDomain:[c decodeObjectOfClass:[NSString class] forKey:@"NSDomain"] code:[c decodeIntegerForKey:@"NSCode"]
                     userInfo:[c decodeObjectOfClasses:kinds forKey:@"NSUserInfo"]];
}
@end

NSError *APXCocoaError(NSInteger code, NSString *text) {
  NSDictionary *info = text ? [NSDictionary dictionaryWithObject:text forKey:NSDebugDescriptionErrorKey] : nil;
  return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
}
NSError *APXPosixError(int err, NSString *path, BOOL writing) {
  NSInteger code;
  switch (err) {
    case ENOENT: code = writing ? NSFileNoSuchFileError : NSFileReadNoSuchFileError; break;
    case EACCES: case EPERM: code = writing ? NSFileWriteNoPermissionError : NSFileReadNoPermissionError; break;
    case ENAMETOOLONG:
      code = writing ? NSFileWriteInvalidFileNameError : NSFileReadInvalidFileNameError;
      break;
    case EEXIST: code = NSFileWriteFileExistsError; break;
    case ENOSPC: case EDQUOT: code = NSFileWriteOutOfSpaceError; break;
    case EROFS: code = NSFileWriteVolumeReadOnlyError; break;
    default: code = writing ? NSFileWriteUnknownError : NSFileReadUnknownError;
  }
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  [info setObject:[NSError errorWithDomain:NSPOSIXErrorDomain code:err userInfo:nil] forKey:NSUnderlyingErrorKey];
  if (path) [info setObject:path forKey:NSFilePathErrorKey];
  return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
}
