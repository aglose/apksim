// The Objective-C half of what swift-foundation asks for (private/*.h), over this Foundation's public classes.
#import "ForSwiftFoundation.h"
#import "CoreFoundation_Private.h"
#include "DarwinPrivate.h"
#include <fcntl.h>
#include <limits.h>
#include <sys/stat.h>

// ---- URLs ----
@implementation _NSURLBridge
- (instancetype)initWithApxString:(NSString *)string base:(NSURL *)base {
  return [super initWithString:string relativeToURL:base] ?: [super initWithString:@"" relativeToURL:nil];
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
- (NSURL *)_URLByAppendingPathComponent:(NSString *)c isDirectory:(BOOL)dir encodingSlashes:(BOOL)e { return [super URLByAppendingPathComponent:c isDirectory:dir]; }
- (NSURL *)_URLByAppendingPathExtension:(NSString *)e { return [super URLByAppendingPathExtension:e]; }
- (NSURL *)URLByAppendingPathComponent:(NSString *)c isDirectory:(BOOL)dir {
  return c ? [self _URLByAppendingPathComponent:c isDirectory:dir encodingSlashes:NO] : [super URLByAppendingPathComponent:c isDirectory:dir];
}
- (NSURL *)URLByAppendingPathExtension:(NSString *)e { return e ? [self _URLByAppendingPathExtension:e] : [super URLByAppendingPathExtension:e]; }
@end
@implementation NSURL (ApxForSwift)
- (NSURL *)_trueSelf { return self; }
- (NSString *)_lastPathComponent { return self.lastPathComponent; }
- (CFURLRef)_cfurl { return (__bridge CFURLRef)self; }
- (NSString *)_parameterString { return nil; }
@end
BOOL __NSURLSupportDeprecatedParameterComponent(void) { return NO; }

static NSURLComponents *parts(CFURLRef url) { return [NSURLComponents componentsWithURL:(__bridge NSURL *)url resolvingAgainstBaseURL:NO]; }
static CFStringRef part(NSString *s, Boolean unescape) { return (CFStringRef)CFBridgingRetain(unescape ? s.stringByRemovingPercentEncoding ?: s : s); }
CFStringRef _CFURLCopyUserName(CFURLRef u, Boolean unescape) { return part(parts(u).percentEncodedUser, unescape); }
CFStringRef _CFURLCopyPassword(CFURLRef u, Boolean unescape) { return part(parts(u).percentEncodedPassword, unescape); }
CFStringRef _CFURLCopyHostName(CFURLRef u, Boolean unescape) { return part(parts(u).percentEncodedHost, unescape); }
CFStringRef _CFURLCopyPath(CFURLRef u, Boolean unescape) { return part(parts(u).percentEncodedPath, unescape); }
CFStringRef _CFURLCopyQueryString(CFURLRef u, Boolean unescape) { return part(parts(u).percentEncodedQuery, unescape); }
CFStringRef _CFURLCopyFragment(CFURLRef u, Boolean unescape) { return part(parts(u).percentEncodedFragment, unescape); }
CFURLRef _CFURLCreateCopyAppendingPathComponent(CFURLRef u, CFStringRef component, Boolean dir) {
  return CFURLCreateCopyAppendingPathComponent(NULL, u, component, dir);
}

@implementation _NSURLComponentsBridge
- (instancetype)init { return [super init]; }
- (instancetype)initWithString:(NSString *)s { return [super initWithString:s]; }
- (instancetype)initWithURL:(NSURL *)u resolvingAgainstBaseURL:(BOOL)r { return [super initWithURL:u resolvingAgainstBaseURL:r]; }
// The public accessor of what may be refused raises, as documented; the Swift subclass overrides what is behind it.
#define ACCESSOR(type, get, set, inner, setInner) \
  -(type)get { return self.inner; } \
  -(void)set : (type)v { \
    if (![self setInner:v]) [NSException raise:NSInvalidArgumentException format:@"*** -[NSURLComponents %s]: invalid value: %@", #set ":", v]; \
  } \
  -(type)inner { return super.get; } \
  -(BOOL)setInner : (type)v { return super.get = v, YES; }
ACCESSOR(NSString *, scheme, setScheme, _scheme, _setScheme)
ACCESSOR(NSNumber *, port, setPort, _port, _setPort)
ACCESSOR(NSString *, percentEncodedUser, setPercentEncodedUser, _percentEncodedUser, _setPercentEncodedUser)
ACCESSOR(NSString *, percentEncodedPassword, setPercentEncodedPassword, _percentEncodedPassword, _setPercentEncodedPassword)
ACCESSOR(NSString *, percentEncodedHost, setPercentEncodedHost, _percentEncodedHost, _setPercentEncodedHost)
ACCESSOR(NSString *, encodedHost, setEncodedHost, _encodedHost, _setEncodedHost)
ACCESSOR(NSString *, percentEncodedPath, setPercentEncodedPath, _percentEncodedPath, _setPercentEncodedPath)
ACCESSOR(NSString *, percentEncodedQuery, setPercentEncodedQuery, _percentEncodedQuery, _setPercentEncodedQuery)
ACCESSOR(NSString *, percentEncodedFragment, setPercentEncodedFragment, _percentEncodedFragment, _setPercentEncodedFragment)
ACCESSOR(NSArray<NSURLQueryItem *> *, percentEncodedQueryItems, setPercentEncodedQueryItems, _percentEncodedQueryItems, _setPercentEncodedQueryItems)
@end
@implementation _NSURLQueryItemBridge
- (instancetype)initWithName:(NSString *)name value:(NSString *)value { return [super initWithName:name value:value]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
@end

// ---- Locales ----
NSLocaleKey const NSLocaleCalendarIdentifier = @"kCFLocaleCalendarIdentifierKey", NSLocaleTemperatureUnit = @"kCFLocaleTemperatureUnitKey";
NSString *const NSLocaleMeasurementSystemMetric = @"Metric", *const NSLocaleMeasurementSystemUS = @"U.S.", *const NSLocaleMeasurementSystemUK = @"U.K.",
                *const NSLocaleTemperatureUnitCelsius = @"Celsius", *const NSLocaleTemperatureUnitFahrenheit = @"Fahrenheit";
@implementation _NSLocaleBridge
- (NSString *)languageIdentifier { return self.languageCode; }
- (NSString *)collatorIdentifier { return self.localeIdentifier; }
- (NSCharacterSet *)exemplarCharacterSet { return [super objectForKey:NSLocaleExemplarCharacterSet]; }
- (NSString *)localizedStringForVariantCode:(NSString *)code { return [super displayNameForKey:NSLocaleVariantCode value:code]; }
- (NSString *)localizedStringForCollationIdentifier:(NSString *)i { return [super displayNameForKey:NSLocaleCollationIdentifier value:i]; }
- (NSString *)localizedStringForCollatorIdentifier:(NSString *)i { return [super displayNameForKey:NSLocaleCollatorIdentifier value:i]; }
- (NSString *)localizedStringForCurrencySymbol:(NSString *)s { return [super displayNameForKey:NSLocaleCurrencySymbol value:s]; }
- (id)_prefForKey:(NSString *)key { return nil; }
- (NSString *)_numberingSystem { return @"latn"; }
- (NSString *)_identifierCapturingPreferences { return self.localeIdentifier; }
@end
@implementation NSAutoLocale
- (instancetype)initWithCoder:(NSCoder *)coder { return (id)NSLocale.autoupdatingCurrentLocale; }
@end
@implementation NSLocale (ApxForSwift)
+ (NSArray<NSString *> *)systemLanguages { return NSLocale.availableLocaleIdentifiers; }
@end
BOOL _generouslyInterpretedInfoDictionaryBoolean(id value) { return [value respondsToSelector:@selector(boolValue)] && [value boolValue]; }
@implementation NSBundle (ApxForSwift)
- (id)_objectForUnlocalizedInfoDictionaryKey:(NSString *)key { return self.infoDictionary[key]; }
@end
const CFNotificationName kCFLocaleCurrentLocaleDidChangeNotification = CFSTR("kCFLocaleCurrentLocaleDidChangeNotification"),
                         kCFTimeZoneSystemTimeZoneDidChangeNotification = CFSTR("kCFTimeZoneSystemTimeZoneDidChangeNotification");
CFLocaleIdentifier CFLocaleCreateCanonicalLocaleIdentifierFromString(CFAllocatorRef a, CFStringRef s) {
  return s ? (CFStringRef)CFBridgingRetain([NSLocale canonicalLocaleIdentifierFromString:(__bridge NSString *)s]) : NULL;
}
CFLocaleIdentifier CFLocaleCreateCanonicalLanguageIdentifierFromString(CFAllocatorRef a, CFStringRef s) {
  return s ? (CFStringRef)CFBridgingRetain([NSLocale canonicalLanguageIdentifierFromString:(__bridge NSString *)s]) : NULL;
}
CFPropertyListRef CFPreferencesCopyValue(CFStringRef key, CFStringRef app, CFStringRef user, CFStringRef host) {
  return CFPreferencesCopyAppValue(key, kCFPreferencesCurrentApplication);
}

// The device's settings: this Foundation's locale and languages, and what the app's defaults say instead.
static NSString *const settings[] = {@"AppleICUForce24HourTime", @"AppleICUForce12HourTime", @"AppleMetricUnits", @"AppleMeasurementUnits",
                                     @"AppleTemperatureUnit", @"AppleCollationOrder", @"Country", @"AppleICUDateTimeSymbols", @"AppleICUDateFormatStrings",
                                     @"AppleICUTimeFormatStrings", @"AppleICUNumberFormatStrings", @"AppleICUNumberSymbols", @"AppleFirstWeekday"};
CFDictionaryRef __CFXPreferencesCopyCurrentApplicationStateWithDeadlockAvoidance(Boolean *wouldDeadlock) {
  *wouldDeadlock = false;
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[@"AppleLocale"] = NSLocale.currentLocale.localeIdentifier;
  d[@"AppleLanguages"] = NSLocale.preferredLanguages;
  for (size_t i = 0; i < sizeof settings / sizeof *settings; i++) d[settings[i]] = [NSUserDefaults.standardUserDefaults objectForKey:settings[i]];
  return CFBridgingRetain(d);
}
static id setting(CFDictionaryRef prefs, NSString *key, Class kind) {
  id v = ((__bridge NSDictionary *)prefs)[key];
  return [v isKindOfClass:kind] ? v : nil;
}
#define COPY(type, kind, name, key) \
  type __CFLocalePrefs##name(CFDictionaryRef p) { return CFBridgingRetain(setting(p, key, [kind class])); }
COPY(CFArrayRef, NSArray, CopyAppleLanguages, @"AppleLanguages")
COPY(CFStringRef, NSString, CopyAppleLocale, @"AppleLocale")
COPY(CFStringRef, NSString, CopyAppleCollationOrder, @"AppleCollationOrder")
COPY(CFStringRef, NSString, CopyCountry, @"Country")
COPY(CFDictionaryRef, NSDictionary, CopyAppleICUDateTimeSymbols, @"AppleICUDateTimeSymbols")
COPY(CFDictionaryRef, NSDictionary, CopyAppleICUDateFormatStrings, @"AppleICUDateFormatStrings")
COPY(CFDictionaryRef, NSDictionary, CopyAppleICUTimeFormatStrings, @"AppleICUTimeFormatStrings")
COPY(CFDictionaryRef, NSDictionary, CopyAppleICUNumberFormatStrings, @"AppleICUNumberFormatStrings")
COPY(CFDictionaryRef, NSDictionary, CopyAppleICUNumberSymbols, @"AppleICUNumberSymbols")
COPY(CFDictionaryRef, NSDictionary, CopyAppleFirstWeekday, @"AppleFirstWeekday")
COPY(CFDictionaryRef, NSDictionary, CopyAppleMinDaysInFirstWeek, @"AppleMinDaysInFirstWeek")
static Boolean truth(CFDictionaryRef p, NSString *key, NSString *yes, Boolean *exists) {
  id v = ((__bridge NSDictionary *)p)[key];
  *exists = v != nil;
  return yes ? [v isEqual:yes] : [v respondsToSelector:@selector(boolValue)] && [v boolValue];
}
Boolean __CFLocalePrefsAppleMetricUnitsIsMetric(CFDictionaryRef p, Boolean *e) { return truth(p, @"AppleMetricUnits", nil, e); }
Boolean __CFLocalePrefsAppleMeasurementUnitsIsCm(CFDictionaryRef p, Boolean *e) { return truth(p, @"AppleMeasurementUnits", @"Centimeters", e); }
Boolean __CFLocalePrefsAppleTemperatureUnitIsC(CFDictionaryRef p, Boolean *e) { return truth(p, @"AppleTemperatureUnit", @"Celsius", e); }
Boolean __CFLocalePrefsAppleForce24HourTime(CFDictionaryRef p, Boolean *e) { return truth(p, @"AppleICUForce24HourTime", nil, e); }
Boolean __CFLocalePrefsAppleForce12HourTime(CFDictionaryRef p, Boolean *e) { return truth(p, @"AppleICUForce12HourTime", nil, e); }

// ---- Time zones and calendars ----
@implementation _NSTimeZoneBridge
- (instancetype)initWithApxName:(NSString *)name { return [super initWithName:name] ?: [super initWithName:@"GMT"]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
@end
NSTimeZone *__NSLocalTimeZone(void) { return NSTimeZone.localTimeZone; }

NSCalendarIdentifier const NSCalendarIdentifierBangla = @"bangla", NSCalendarIdentifierGujarati = @"gujarati", NSCalendarIdentifierKannada = @"kannada",
                           NSCalendarIdentifierMalayalam = @"malayalam", NSCalendarIdentifierMarathi = @"marathi", NSCalendarIdentifierOdia = @"odia",
                           NSCalendarIdentifierTamil = @"tamil", NSCalendarIdentifierTelugu = @"telugu", NSCalendarIdentifierVikram = @"vikram",
                           NSCalendarIdentifierDangi = @"dangi", NSCalendarIdentifierVietnamese = @"vietnamese";
@implementation _NSCalendarBridge
@dynamic timeZone;
// The superclass calculates as Gregorian only; the Swift subclass answers for the identifier itself.
- (instancetype)initWithCheckedCalendarIdentifier:(NSCalendarIdentifier)i { return [super initWithCalendarIdentifier:NSCalendarIdentifierGregorian]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCalendarIdentifier:NSCalendarIdentifierGregorian]; }
- (NSDate *)_dateFromComponents:(NSDateComponents *)c { return [super dateFromComponents:c]; }
- (NSDateComponents *)_components:(NSCalendarUnit)u fromDate:(NSDate *)d { return [super components:u fromDate:d]; }
- (NSDateComponents *)_componentsInTimeZone:(NSTimeZone *)z fromDate:(NSDate *)d { return [super componentsInTimeZone:z fromDate:d]; }
- (void)_enumerateDatesStartingAfterDate:(NSDate *)start
                      matchingComponents:(NSDateComponents *)components
                                 options:(NSCalendarOptions)options
                              usingBlock:(void(NS_NOESCAPE ^)(NSDate *, BOOL, BOOL *))block {
  [super enumerateDatesStartingAfterDate:start matchingComponents:components options:options usingBlock:block];
}
- (NSDate *)dateFromComponents:(NSDateComponents *)c { return c ? [self _dateFromComponents:c] : nil; }
- (NSDateComponents *)components:(NSCalendarUnit)u fromDate:(NSDate *)d { return d ? [self _components:u fromDate:d] : nil; }
- (NSDateComponents *)componentsInTimeZone:(NSTimeZone *)z fromDate:(NSDate *)d { return d ? [self _componentsInTimeZone:z ?: self.timeZone fromDate:d] : nil; }
- (void)enumerateDatesStartingAfterDate:(NSDate *)start
                     matchingComponents:(NSDateComponents *)components
                                options:(NSCalendarOptions)options
                             usingBlock:(void(NS_NOESCAPE ^)(NSDate *, BOOL, BOOL *))block {
  [self _enumerateDatesStartingAfterDate:start matchingComponents:components options:options usingBlock:block];
}
@end
@implementation _NSAutoCalendar
- (instancetype)initWithCoder:(NSCoder *)coder { return (id)NSCalendar.autoupdatingCurrentCalendar; }
@end
// This Foundation's week is its weekOfYear.
void __NSDateComponentsSetWeek(NSObject *o, NSInteger week) {
  NSDateComponents *c = (id)o;
  if (c.weekOfYear == NSDateComponentUndefined) c.weekOfYear = week;
}
NSInteger __NSDateComponentsWeek(NSObject *o) { return NSDateComponentUndefined; }
@interface NSDateComponents ()
- (BOOL)_apxLeapMonthIsSet;
@end
BOOL __NSDateComponentsIsLeapMonthSet(NSObject *o) { return ((NSDateComponents *)o)._apxLeapMonthIsSet; }
BOOL __NSDateComponentsIsRepeatedDaySet(NSObject *o) { return ((NSDateComponents *)o).isRepeatedDay; }

// ---- Attributes ----
NSAttributedStringKey const _apxReferentConcept = @"NSReferentConcept", _apxAgreeWithConcept = @"NSAgreeWithConcept",
                            _apxAgreeWithArgument = @"NSAgreeWithArgument", _apxAssumedFallbackInflection = @"NSAssumedFallbackInflection",
                            _apxLocalizedNumberFormat = @"NSLocalizedNumberFormat", _apxListItemDelimiter = @"NSListItemDelimiter";

// ---- Functions ----
os_log_t _NSOSLog(void) {
  static os_log_t log;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ log = os_log_create("com.apple.foundation", "general"); });
  return log;
}
id _NSIndexPathCreateFromIndexes(NSUInteger first, NSUInteger second) {
  return [[NSIndexPath alloc] initWithIndexes:(NSUInteger[]){first, second} length:2];
}
NSString *const NSFileAttributeStringEncoding = @"com.apple.TextEncoding", *const NSUserStringVariantErrorKey = @"NSUserStringVariant";
@implementation NSError (ApxForSwift)
+ (NSError *)_cocoaErrorWithCode:(NSInteger)code
                            path:(NSString *)path
                             URL:(NSURL *)url
                      underlying:(NSError *)underlying
                         variant:(NSString *)variant
                          source:(NSString *)source
                     destination:(NSString *)destination {
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  info[NSFilePathErrorKey] = path;
  info[NSURLErrorKey] = url;
  info[NSUnderlyingErrorKey] = underlying;
  info[NSUserStringVariantErrorKey] = variant ? @[variant] : nil;
  info[@"NSSourceFilePathErrorKey"] = source;
  info[@"NSDestinationFilePath"] = destination;
  return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
}
@end
@implementation NSString (ApxForSwift)
- (const unichar *)_fastCharacterContents { return CFStringGetCharactersPtr((__bridge CFStringRef)self); }
- (const char *)_fastCStringContents:(BOOL)z { return CFStringGetCStringPtr((__bridge CFStringRef)self, kCFStringEncodingASCII); }
@end

// Of one character. Decomposed by NSString, whose tables are this Foundation's.
static CFIndex decomposed(NSString *(^how)(NSString *), UTF32Char c, UTF32Char *out, CFIndex max) {
  NSString *s = [[NSString alloc] initWithBytes:&c length:4 encoding:NSUTF32LittleEndianStringEncoding], *d = s ? how(s) : nil;
  NSData *data = [d dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
  CFIndex n = data.length / 4;
  if (!n || n > max) return 0;
  memcpy(out, data.bytes, n * 4);
  return n;
}
Boolean CFUniCharCompatibilityDecompose(UTF32Char *characters, CFIndex length, CFIndex max) {
  return decomposed(^(NSString *s) { return s.decomposedStringWithCompatibilityMapping; }, *characters, characters, max) != 0;
}
CFIndex CFUniCharDecomposeCharacter(UTF32Char character, UTF32Char *out, CFIndex max) {
  return decomposed(^(NSString *s) { return s.decomposedStringWithCanonicalMapping; }, character, out, max);
}

// ---- getattrlist(2), of the attributes in sys/attr.h ----
static int attributes(const struct stat *st, const char *path, const struct attrlist *want, char *out, size_t size) {
  struct { u_int32_t length, fields[6]; } head;
  u_int32_t n = 0;
  size_t length = strlen(path) + 1, at = 0;
  if (want->commonattr & ATTR_CMN_OBJTYPE) head.fields[n++] = S_ISREG(st->st_mode) ? VREG : S_ISDIR(st->st_mode) ? VDIR : S_ISLNK(st->st_mode) ? VLNK : VNON;
  if (want->commonattr & ATTR_CMN_ACCESSMASK) head.fields[n++] = st->st_mode & 07777;
  if (want->commonattr & ATTR_CMN_FULLPATH) at = n, n += 2;
  if (want->fileattr & ATTR_FILE_LINKCOUNT && !S_ISDIR(st->st_mode)) head.fields[n++] = st->st_nlink;
  if (4 + n * 4 + length > size) return errno = ERANGE, -1;
  if (want->commonattr & ATTR_CMN_FULLPATH) head.fields[at] = (n - (u_int32_t)at) * 4, head.fields[at + 1] = (u_int32_t)length;
  head.length = (u_int32_t)(4 + n * 4 + length);
  memcpy(out, &head, 4 + n * 4);
  memcpy(out + 4 + n * 4, path, length);
  return 0;
}
int getattrlist(const char *path, void *list, void *buffer, size_t size, u_int32_t options) {
  struct stat st;
  char full[PATH_MAX + 1];
  BOOL link = options & FSOPT_NOFOLLOW;
  if (link ? lstat(path, &st) : stat(path, &st)) return -1;
  if (link && S_ISLNK(st.st_mode)) {  // of a link that is not to be followed: its directory's path and its name
    NSString *p = [NSFileManager.defaultManager stringWithFileSystemRepresentation:path length:strlen(path)];
    char dir[PATH_MAX + 1];
    if (!realpath(p.stringByDeletingLastPathComponent.length ? p.stringByDeletingLastPathComponent.fileSystemRepresentation : ".", dir)) return -1;
    snprintf(full, sizeof full, "%s/%s", strcmp(dir, "/") ? dir : "", p.lastPathComponent.fileSystemRepresentation);
  } else if (!realpath(path, full)) {
    return -1;
  }
  return attributes(&st, full, list, buffer, size);
}
int fgetattrlist(int fd, void *list, void *buffer, size_t size, u_int32_t options) {
  struct stat st;
  char full[PATH_MAX + 1];
  if (fstat(fd, &st) || fcntl(fd, F_GETPATH, full)) return -1;
  return attributes(&st, full, list, buffer, size);
}

@implementation NSExpression (ApxForSwift)
+ (NSExpression *)expressionForSymbolicString:(NSString *)string { return [NSExpression expressionForConstantValue:string]; }  // as the parser of formats does
+ (NSExpression *)_apxKeyPath:(NSString *)path of:(NSExpression *)operand {
  NSExpression *key = [NSExpression expressionForKeyPath:path];
  if (operand.expressionType == NSEvaluatedObjectExpressionType) return key;
  if (operand.expressionType == NSKeyPathExpressionType)
    return [NSExpression expressionForKeyPath:[NSString stringWithFormat:@"%@.%@", operand.keyPath, path]];
  return [NSExpression expressionForFunction:operand selectorName:@"valueForKeyPath:" arguments:@[[NSExpression expressionForConstantValue:path]]];
}
@end

@implementation NSBundle (ApxForSwiftStrings)
- (id)_apxLocalizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table { return [self localizedStringForKey:key value:value table:table]; }
@end
@implementation NSString (ApxForSwiftFormats)
+ (NSString *)_apxStringWithFormat:(id)format locale:(NSLocale *)locale arguments:(va_list)arguments {
  return [[NSString alloc] initWithFormat:format locale:locale arguments:arguments];
}
+ (BOOL)_apxIsPlural:(id)format { return [NSStringFromClass([format class]) isEqualToString:@"__NSLocalizedString"]; }
@end

// ---- For Reflection.swift ----
typedef struct { const void *metadata; size_t state; } MetadataResponse;
extern __attribute__((swiftcall)) MetadataResponse swift_getGenericMetadata(size_t request, const void *arguments, const void *descriptor);
__attribute__((swiftcall)) MetadataResponse _apx_genericMetadata(size_t request, const void *arguments, const void *descriptor) {
  return swift_getGenericMetadata(request, arguments, descriptor);
}

// ---- For CharacterSet ----
#define SET(part) CFCharacterSetRef _CFURLComponentsGetURL##part##AllowedCharacterSet(void) { \
  static CFCharacterSetRef set; \
  static dispatch_once_t once; \
  dispatch_once(&once, ^{ set = CFBridgingRetain(NSCharacterSet.URL##part##AllowedCharacterSet); }); \
  return set; \
}
SET(User) SET(Password) SET(Host) SET(Path) SET(Query) SET(Fragment)
