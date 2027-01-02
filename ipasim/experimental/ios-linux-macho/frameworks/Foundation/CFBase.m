// CoreFoundation's functions on objects of any type, allocators, numbers, data, errors, UUIDs, notifications and
// preferences. Every CF object here is an Objective-C object. APX_NO_ARC
#import "Foundation_Private.h"

static void __attribute__((noreturn, cold)) null_argument(const char *function) {
  char line[128];
  snprintf(line, sizeof line, "*** %s called with NULL ***", function);
  apx_log(line);
  __builtin_trap();  // as on iOS
}
CFTypeRef CFRetain(CFTypeRef o) {
  if (!o) null_argument("CFRetain()");
  return objc_retain((id)o);
}
void CFRelease(CFTypeRef o) {
  if (!o) null_argument("CFRelease()");
  objc_release((id)o);
}
CFTypeRef CFAutorelease(CFTypeRef o) {
  if (!o) null_argument("CFAutorelease()");
  return objc_autorelease((id)o);
}
CFIndex CFGetRetainCount(CFTypeRef o) {
  if (!o) null_argument("CFGetRetainCount()");
  return (CFIndex)[(id)o retainCount];
}
Boolean CFEqual(CFTypeRef a, CFTypeRef b) {
  if (!a) null_argument("CFEqual() [first argument]");
  if (!b) null_argument("CFEqual() [second argument]");
  return a == b || [(id)a isEqual:(id)b];
}
CFHashCode CFHash(CFTypeRef o) {
  if (!o) null_argument("CFHash()");
  return [(id)o hash];
}
CFStringRef CFCopyDescription(CFTypeRef o) { return o ? (CFStringRef)[[(id)o description] copy] : NULL; }
void CFShow(CFTypeRef o) { fprintf(stderr, "%s\n", o ? [[(id)o description] UTF8String] : "(null)"); }

// ---- Type numbers ----
// A framework's own types answer with something else, such as the address of their class.
enum {
  TypeAllocator = 2,
  TypeString = 7,
  TypeNull = 16,
  TypeSet,
  TypeDictionary,
  TypeArray,
  TypeData,
  TypeBoolean,
  TypeNumber,
  TypeError = 27,
  TypeURL = 29,
  TypeLocale,
  TypeRunLoop = 32,
  TypeUUID = 39,
  TypeDate = 42,
  TypeTimeZone,
  TypeCharacterSet = 45,
  TypeAttributedString = 62
};
static const struct { const char *cls; CFTypeID type; const char *name;
} types[] = {{"NSString", TypeString, "CFString"},
             {"NSDictionary", TypeDictionary, "CFDictionary"},
             {"NSArray", TypeArray, "CFArray"},
             {"__NSCFBoolean", TypeBoolean, "CFBoolean"},
             {"NSNumber", TypeNumber, "CFNumber"},
             {"NSData", TypeData, "CFData"},
             {"NSDate", TypeDate, "CFDate"},
             {"NSURL", TypeURL, "CFURL"},
             {"NSSet", TypeSet, "CFSet"},
             {"NSNull", TypeNull, "CFNull"},
             {"NSError", TypeError, "CFError"},
             {"NSLocale", TypeLocale, "CFLocale"},
             {"NSTimeZone", TypeTimeZone, "CFTimeZone"},
             {"NSAttributedString", TypeAttributedString, "CFAttributedString"},
             {"NSCharacterSet", TypeCharacterSet, "CFCharacterSet"},
             {"__APXAllocator", TypeAllocator, "CFAllocator"},
             {"__APXUUID", TypeUUID, "CFUUID"}};
enum { TYPES = sizeof types / sizeof *types };
@implementation NSObject (CFType)
- (CFTypeID)_cfTypeID {
  static Class classes[TYPES];
  for (int i = 0; i < TYPES; i++) {
    if (!classes[i]) classes[i] = objc_lookUpClass(types[i].cls);
    if (classes[i] && [self isKindOfClass:classes[i]]) return types[i].type;
  }
  return 1;
}
@end
@interface NSObject (CFTypeUse)
- (CFTypeID)_cfTypeID;
@end
CFTypeID CFGetTypeID(CFTypeRef o) {
  if (!o) null_argument("CFGetTypeID()");
  return [(id)o _cfTypeID];
}
CFStringRef CFCopyTypeIDDescription(CFTypeID type) {
  for (int i = 0; i < TYPES; i++)
    if (types[i].type == type) return (CFStringRef)[[NSString alloc] initWithUTF8String:types[i].name];
  return (CFStringRef)(type > 4096 ? [NSStringFromClass((Class)type) copy] : @"CFType");
}
CFTypeID CFStringGetTypeID(void) { return TypeString; }
CFTypeID CFArrayGetTypeID(void) { return TypeArray; }
CFTypeID CFDictionaryGetTypeID(void) { return TypeDictionary; }
CFTypeID CFSetGetTypeID(void) { return TypeSet; }
CFTypeID CFDataGetTypeID(void) { return TypeData; }
CFTypeID CFNumberGetTypeID(void) { return TypeNumber; }
CFTypeID CFBooleanGetTypeID(void) { return TypeBoolean; }
CFTypeID CFNullGetTypeID(void) { return TypeNull; }
CFTypeID CFErrorGetTypeID(void) { return TypeError; }
CFTypeID CFUUIDGetTypeID(void) { return TypeUUID; }
CFTypeID CFAllocatorGetTypeID(void) { return TypeAllocator; }
CFTypeID CFDateGetTypeID(void) { return TypeDate; }
CFTypeID CFCharacterSetGetTypeID(void) { return TypeCharacterSet; }
CFTypeID CFURLGetTypeID(void) { return TypeURL; }

// ---- Allocators: malloc, the one that does nothing, and those of the app ----
@interface __APXAllocator : NSObject
@end
@implementation __APXAllocator
+ (void)load { apx_class_set_immortal(self); }
@end
extern const char allocator_class[] __asm__("_OBJC_CLASS_$___APXAllocator");
static struct {
  const void *isa;
} standard = {allocator_class}, by_malloc = {allocator_class}, none = {allocator_class};
const CFAllocatorRef kCFAllocatorDefault = NULL, kCFAllocatorSystemDefault = (CFAllocatorRef)&standard,
                     kCFAllocatorMalloc = (CFAllocatorRef)&by_malloc,
                     kCFAllocatorMallocZone = (CFAllocatorRef)&by_malloc, kCFAllocatorNull = (CFAllocatorRef)&none,
                     kCFAllocatorUseContext = (CFAllocatorRef)0x3ab;
CFAllocatorRef CFAllocatorGetDefault(void) { return kCFAllocatorSystemDefault; }
CFAllocatorRef CFGetAllocator(CFTypeRef o) { return kCFAllocatorSystemDefault; }
// One of the app's own, which mostly says how memory that it gives away ("no copy") is to be freed. What the Create functions make themselves always
// comes from malloc, whatever allocator they are given.
@interface __APXOwnAllocator : NSObject {  // not of the class above, whose objects are never freed
@package
  CFAllocatorContext _context;
}
@end
@implementation __APXOwnAllocator
- (CFTypeID)_cfTypeID { return TypeAllocator; }
- (void)dealloc {
  if (_context.release && _context.info) _context.release(_context.info);
  [super dealloc];
}
- (NSString *)description {
  CFStringRef own = _context.copyDescription ? _context.copyDescription(_context.info) : NULL;
  return own ? [(NSString *)own autorelease] : [super description];
}
@end
static CFAllocatorContext *context_of(CFAllocatorRef a) {
  return a && object_getClass((id)a) == [__APXOwnAllocator class] ? &((__APXOwnAllocator *)a)->_context : NULL;
}
CFAllocatorRef CFAllocatorCreate(CFAllocatorRef a, CFAllocatorContext *context) {
  __APXOwnAllocator *own = [__APXOwnAllocator new];
  own->_context = *context;
  if (context->retain && context->info) own->_context.info = (void *)context->retain(context->info);
  return (CFAllocatorRef)own;
}
void CFAllocatorGetContext(CFAllocatorRef a, CFAllocatorContext *context) {
  CFAllocatorContext *own = context_of(a);
  if (context->version == 0) *context = own ? *own : (CFAllocatorContext){0};
}
CFIndex CFAllocatorGetPreferredSizeForSize(CFAllocatorRef a, CFIndex size, CFOptionFlags hint) {
  CFAllocatorContext *own = context_of(a);
  CFIndex n = own && own->preferredSize && size > 0 ? own->preferredSize(size, hint, own->info) : size;
  return n > size ? n : size;
}
void *CFAllocatorAllocate(CFAllocatorRef a, CFIndex size, CFOptionFlags hint) {
  CFAllocatorContext *own = context_of(a);
  if (own) return own->allocate && size > 0 ? own->allocate(size, hint, own->info) : NULL;
  return a == kCFAllocatorNull || size <= 0 ? NULL : malloc((size_t)size);
}
void *CFAllocatorReallocate(CFAllocatorRef a, void *p, CFIndex size, CFOptionFlags hint) {
  CFAllocatorContext *own = context_of(a);
  if (a == kCFAllocatorNull) return NULL;
  if (own && !p) return CFAllocatorAllocate(a, size, hint);
  if (own && size > 0) return own->reallocate ? own->reallocate(p, size, hint, own->info) : NULL;
  if (own) return CFAllocatorDeallocate(a, p), NULL;
  if (size > 0) return realloc(p, (size_t)size);
  free(p);
  return NULL;
}
void CFAllocatorDeallocate(CFAllocatorRef a, void *p) {
  CFAllocatorContext *own = context_of(a);
  if (!own) { if (a != kCFAllocatorNull) free(p); }
  else if (own->deallocate && p) own->deallocate(p, own->info);
}

// ---- Numbers ----
extern const char number_class[] __asm__("_OBJC_CLASS_$_NSConstantDoubleNumber");
struct constant_double { const void *isa; double v; };
static const struct constant_double plus_infinity = {number_class, INFINITY},
                                    minus_infinity = {number_class, -INFINITY}, not_a_number = {number_class, NAN};
const CFNumberRef kCFNumberPositiveInfinity = (CFNumberRef)&plus_infinity,
                  kCFNumberNegativeInfinity = (CFNumberRef)&minus_infinity, kCFNumberNaN = (CFNumberRef)&not_a_number;
Boolean CFBooleanGetValue(CFBooleanRef b) { return b == kCFBooleanTrue; }
CFNumberRef CFNumberCreate(CFAllocatorRef a, CFNumberType type, const void *p) {
  NSNumber *n = nil;
  switch (type) {
    case kCFNumberSInt8Type: case kCFNumberCharType: n = [NSNumber numberWithChar:*(const char *)p]; break;
    case kCFNumberSInt16Type: case kCFNumberShortType: n = [NSNumber numberWithShort:*(const short *)p]; break;
    case kCFNumberSInt32Type: case kCFNumberIntType: n = [NSNumber numberWithInt:*(const int *)p]; break;
    case kCFNumberSInt64Type: case kCFNumberLongType: case kCFNumberLongLongType: case kCFNumberCFIndexType:
    case kCFNumberNSIntegerType: n = [NSNumber numberWithLongLong:*(const long long *)p]; break;
    case kCFNumberFloat32Type: case kCFNumberFloatType: n = [NSNumber numberWithFloat:*(const float *)p]; break;
    case kCFNumberFloat64Type:
    case kCFNumberDoubleType:
    case kCFNumberCGFloatType:
      n = [NSNumber numberWithDouble:*(const double *)p];
      break;
  }
  return (CFNumberRef)[n retain];
}
CFNumberType CFNumberGetType(CFNumberRef n) {
  switch (*[(NSNumber *)n objCType]) {
    case 'c': case 'B': return kCFNumberSInt8Type;
    case 'C': case 's': return kCFNumberSInt16Type;
    case 'S': case 'i': return kCFNumberSInt32Type;
    case 'f': return kCFNumberFloat32Type;
    case 'd': return kCFNumberFloat64Type;
    default: return kCFNumberSInt64Type;
  }
}
static CFIndex size_of(CFNumberType t) {
  static const char sizes[] = {0, 1, 2, 4, 8, 4, 8, 1, 2, 4, 8, 8, 4, 8, 8, 8, 8};
  return t > 0 && t < (CFIndex)sizeof sizes ? sizes[t] : 0;
}
CFIndex CFNumberGetByteSize(CFNumberRef n) { return size_of(CFNumberGetType(n)); }
Boolean CFNumberIsFloatType(CFNumberRef n) { return APXNumberValue((NSNumber *)n, NULL, NULL, NULL) == 'd'; }
Boolean CFNumberGetValue(CFNumberRef n, CFNumberType type, void *p) {  // false when the value does not fit exactly
  long long i = 0;
  unsigned long long u = 0;
  double d = 0;
  int kind = APXNumberValue((NSNumber *)n, &i, &u, &d);
  switch (type) {
    case kCFNumberFloat32Type:
    case kCFNumberFloatType:
    case kCFNumberFloat64Type:
    case kCFNumberDoubleType:
    case kCFNumberCGFloatType: {
      double v = kind == 'd' ? d : kind == 'Q' ? (double)u : (double)i;
      BOOL exact = kind == 'd' || (kind == 'q' && v < 0x1p63 && (long long)v == i);
      if (size_of(type) == 8) { *(double *)p = v; return exact; }
      *(float *)p = (float)v;
      return exact && ((double)(float)v == v || v != v);
    }
  }
  BOOL exact = kind == 'q';
  if (kind == 'Q') i = (long long)u;
  if (kind == 'd') {
    i = d != d ? 0 : d >= 0x1p63 ? LLONG_MAX : d < -0x1p63 ? LLONG_MIN : (long long)d;
    exact = (double)i == d && d < 0x1p63;
  }
  switch (size_of(type)) {
    case 1: *(int8_t *)p = (int8_t)i; return exact && (int8_t)i == i;
    case 2: *(int16_t *)p = (int16_t)i; return exact && (int16_t)i == i;
    case 4: *(int32_t *)p = (int32_t)i; return exact && (int32_t)i == i;
    default: *(int64_t *)p = i; return exact;
  }
}
CFComparisonResult CFNumberCompare(CFNumberRef a, CFNumberRef b, void *context) {
  return (CFComparisonResult)[(NSNumber *)a compare:(NSNumber *)b];
}

// ---- Data ----
CFDataRef CFDataCreate(CFAllocatorRef a, const UInt8 *bytes, CFIndex n) {
  return (CFDataRef)[[NSData alloc] initWithBytes:bytes length:(NSUInteger)n];
}
CFDataRef CFDataCreateWithBytesNoCopy(CFAllocatorRef a, const UInt8 *bytes, CFIndex n, CFAllocatorRef deallocator) {
  if (context_of(deallocator)) {
    id kept = (id)deallocator;  // which the block retains
    return (CFDataRef)[[NSData alloc] initWithBytesNoCopy:(void *)bytes length:(NSUInteger)n deallocator:^(void *p, NSUInteger length) { CFAllocatorDeallocate((CFAllocatorRef)kept, p); }];
  }
  return (CFDataRef)[[NSData alloc] initWithBytesNoCopy:(void *)bytes length:(NSUInteger)n
                                           freeWhenDone:deallocator != kCFAllocatorNull];
}
CFDataRef CFDataCreateCopy(CFAllocatorRef a, CFDataRef d) { return (CFDataRef)[(NSData *)d copy]; }
CFMutableDataRef CFDataCreateMutable(CFAllocatorRef a, CFIndex capacity) {
  return (CFMutableDataRef)[[NSMutableData alloc] init];
}
CFMutableDataRef CFDataCreateMutableCopy(CFAllocatorRef a, CFIndex capacity, CFDataRef d) {
  return (CFMutableDataRef)[(NSData *)d mutableCopy];
}
CFIndex CFDataGetLength(CFDataRef d) { return (CFIndex)[(NSData *)d length]; }
const UInt8 *CFDataGetBytePtr(CFDataRef d) { return [(NSData *)d bytes]; }
UInt8 *CFDataGetMutableBytePtr(CFMutableDataRef d) { return [(NSMutableData *)d mutableBytes]; }
static NSRange ns(CFRange r) { return NSMakeRange((NSUInteger)r.location, (NSUInteger)r.length); }
void CFDataGetBytes(CFDataRef d, CFRange r, UInt8 *out) { [(NSData *)d getBytes:out range:ns(r)]; }
void CFDataSetLength(CFMutableDataRef d, CFIndex n) { [(NSMutableData *)d setLength:(NSUInteger)n]; }
void CFDataIncreaseLength(CFMutableDataRef d, CFIndex n) { [(NSMutableData *)d increaseLengthBy:(NSUInteger)n]; }
void CFDataAppendBytes(CFMutableDataRef d, const UInt8 *b, CFIndex n) {
  [(NSMutableData *)d appendBytes:b length:(NSUInteger)n];
}
void CFDataReplaceBytes(CFMutableDataRef d, CFRange r, const UInt8 *b, CFIndex n) {
  [(NSMutableData *)d replaceBytesInRange:ns(r) withBytes:b length:(NSUInteger)n];
}
void CFDataDeleteBytes(CFMutableDataRef d, CFRange r) { CFDataReplaceBytes(d, r, NULL, 0); }

// ---- Errors ----
const CFErrorDomain kCFErrorDomainPOSIX = (CFStringRef) @"NSPOSIXErrorDomain",
                    kCFErrorDomainOSStatus = (CFStringRef) @"NSOSStatusErrorDomain",
                    kCFErrorDomainMach = (CFStringRef) @"NSMachErrorDomain",
                    kCFErrorDomainCocoa = (CFStringRef) @"NSCocoaErrorDomain";
const CFStringRef kCFErrorLocalizedDescriptionKey = (CFStringRef) @"NSLocalizedDescription",
                  kCFErrorLocalizedFailureReasonKey = (CFStringRef) @"NSLocalizedFailureReason",
                  kCFErrorLocalizedRecoverySuggestionKey = (CFStringRef) @"NSLocalizedRecoverySuggestion",
                  kCFErrorDescriptionKey = (CFStringRef) @"NSDescription",
                  kCFErrorUnderlyingErrorKey = (CFStringRef) @"NSUnderlyingError",
                  kCFErrorURLKey = (CFStringRef) @"NSURL", kCFErrorFilePathKey = (CFStringRef) @"NSFilePath";
CFErrorRef CFErrorCreate(CFAllocatorRef a, CFErrorDomain domain, CFIndex code, CFDictionaryRef info) {
  return (CFErrorRef)[[NSError alloc] initWithDomain:(NSString *)domain code:code userInfo:(NSDictionary *)info];
}
CFErrorDomain CFErrorGetDomain(CFErrorRef e) { return (CFStringRef)[(NSError *)e domain]; }
CFIndex CFErrorGetCode(CFErrorRef e) { return [(NSError *)e code]; }
CFDictionaryRef CFErrorCopyUserInfo(CFErrorRef e) { return (CFDictionaryRef)[[(NSError *)e userInfo] ?: @{} retain]; }
CFStringRef CFErrorCopyDescription(CFErrorRef e) { return (CFStringRef)[[(NSError *)e localizedDescription] copy]; }
CFStringRef CFErrorCopyFailureReason(CFErrorRef e) { return (CFStringRef)[[(NSError *)e localizedFailureReason] copy]; }
CFStringRef CFErrorCopyRecoverySuggestion(CFErrorRef e) {
  return (CFStringRef)[[(NSError *)e localizedRecoverySuggestion] copy];
}

// ---- UUIDs: not NSUUID, on iOS neither ----
@interface __APXUUID : NSObject {
  @package
  CFUUIDBytes _b;
}
@end
@implementation __APXUUID
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[__APXUUID class]] && !memcmp(&((__APXUUID *)o)->_b, &_b, 16); }
- (NSUInteger)hash { NSUInteger h[2]; memcpy(h, &_b, 16); return h[0] ^ h[1]; }
- (NSString *)description {
  return
      [NSString stringWithFormat:@"<CFUUID %p> %@", self, [(id)CFUUIDCreateString(NULL, (CFUUIDRef)self) autorelease]];
}
@end
CFUUIDRef CFUUIDCreateFromUUIDBytes(CFAllocatorRef a, CFUUIDBytes b) {
  __APXUUID *u = [[__APXUUID alloc] init];
  u->_b = b;
  return (CFUUIDRef)u;
}
CFUUIDRef CFUUIDCreate(CFAllocatorRef a) {
  CFUUIDBytes b;
  arc4random_buf(&b, sizeof b);
  b.byte6 = (b.byte6 & 0x0f) | 0x40;
  b.byte8 = (b.byte8 & 0x3f) | 0x80;
  return CFUUIDCreateFromUUIDBytes(a, b);
}
CFUUIDRef CFUUIDCreateFromString(CFAllocatorRef a, CFStringRef s) {
  if (!s) return NULL;
  CFUUIDBytes b = {0};
  uint8_t *p = (uint8_t *)&b;
  int digits = 0;
  for (const char *c = [(NSString *)s UTF8String]; *c && digits < 32; c++) {
    if (*c == '-') continue;
    int v = *c >= '0' && *c <= '9' ? *c - '0' : (*c | 32) >= 'a' && (*c | 32) <= 'f' ? (*c | 32) - 'a' + 10 : -1;
    if (v < 0) return NULL;
    p[digits / 2] = (uint8_t)(p[digits / 2] << 4 | v);
    digits++;
  }
  return digits == 32 ? CFUUIDCreateFromUUIDBytes(a, b) : NULL;
}
CFStringRef CFUUIDCreateString(CFAllocatorRef a, CFUUIDRef u) {
  const uint8_t *p = (const uint8_t *)&((__APXUUID *)u)->_b;
  char text[37], *t = text;
  for (int i = 0; i < 16; i++) {
    if (i == 4 || i == 6 || i == 8 || i == 10) *t++ = '-';
    *t++ = "0123456789ABCDEF"[p[i] >> 4];
    *t++ = "0123456789ABCDEF"[p[i] & 15];
  }
  return (CFStringRef)[APXStringASCII(text, 36) retain];
}
CFUUIDBytes CFUUIDGetUUIDBytes(CFUUIDRef u) { return ((__APXUUID *)u)->_b; }

// ---- Notifications ----
// The Darwin center reaches other processes on iOS. There are none here, so it is a second center of this one.
@interface _APXCFObservation : NSObject {
  @package
  CFNotificationCenterRef _center;
  const void *_observer, *_object;
  CFNotificationCallback _call;
  NSString *_name;
}
@end
@implementation _APXCFObservation
- (void)dealloc { [_name release]; [super dealloc]; }
- (void)got:(NSNotification *)n {
  _call(_center, (void *)_observer, (CFStringRef)[n name], (const void *)[n object], (CFDictionaryRef)[n userInfo]);
}
@end
static NSMutableArray *observations;
CFNotificationCenterRef CFNotificationCenterGetLocalCenter(void) {
  return (CFNotificationCenterRef)[NSNotificationCenter defaultCenter];
}
CFNotificationCenterRef CFNotificationCenterGetDarwinNotifyCenter(void) {
  static NSNotificationCenter *darwin;
  @synchronized([_APXCFObservation class]) { if (!darwin) darwin = [[NSNotificationCenter alloc] init]; }
  return (CFNotificationCenterRef)darwin;
}
static BOOL is_darwin(CFNotificationCenterRef c) { return c != CFNotificationCenterGetLocalCenter(); }
void CFNotificationCenterAddObserver(CFNotificationCenterRef center, const void *observer, CFNotificationCallback call,
                                     CFStringRef name, const void *object, CFNotificationSuspensionBehavior behavior) {
  if (!center || !call) return;
  _APXCFObservation *o = [[_APXCFObservation alloc] init];
  o->_center = center;
  o->_observer = observer;
  o->_object = is_darwin(center) ? NULL : object;
  o->_call = call;
  o->_name = [(NSString *)name copy];
  @synchronized([_APXCFObservation class]) {
    if (!observations) observations = [[NSMutableArray alloc] init];
    [observations addObject:o];
  }
  [(NSNotificationCenter *)center addObserver:o selector:@selector(got:) name:o->_name object:(id)o->_object];
  [o release];
}
static void remove_observations(CFNotificationCenterRef center, const void *observer, NSString *name,
                                const void *object) {
  @synchronized([_APXCFObservation class]) {
    for (NSUInteger i = [observations count]; i--;) {
      _APXCFObservation *o = [observations objectAtIndex:i];
      if (o->_center != center || o->_observer != observer || (object && o->_object != object) ||
          (name && ![name isEqualToString:o->_name])) continue;
      [(NSNotificationCenter *)center removeObserver:o];
      [observations removeObjectAtIndex:i];
    }
  }
}
void CFNotificationCenterRemoveObserver(CFNotificationCenterRef center, const void *observer, CFNotificationName name,
                                        const void *object) {
  if (center) remove_observations(center, observer, (NSString *)name, is_darwin(center) ? NULL : object);
}
void CFNotificationCenterRemoveEveryObserver(CFNotificationCenterRef center, const void *observer) {
  if (center) remove_observations(center, observer, nil, NULL);
}
void CFNotificationCenterPostNotification(CFNotificationCenterRef center, CFNotificationName name, const void *object,
                                          CFDictionaryRef info, Boolean now) {
  if (!center) return;
  BOOL plain = is_darwin(center);  // that one carries only a name
  [(NSNotificationCenter *)center postNotificationName:(NSString *)name object:plain ? nil : (id)object
                                              userInfo:plain ? nil : (NSDictionary *)info];
}

// ---- Preferences ----
const CFStringRef kCFPreferencesCurrentApplication = (CFStringRef)@"kCFPreferencesCurrentApplication",
                  kCFPreferencesAnyApplication = (CFStringRef)@"kCFPreferencesAnyApplication",
                  kCFPreferencesCurrentUser = (CFStringRef)@"kCFPreferencesCurrentUser",
                  kCFPreferencesAnyUser = (CFStringRef)@"kCFPreferencesAnyUser",
                  kCFPreferencesCurrentHost = (CFStringRef)@"kCFPreferencesCurrentHost",
                  kCFPreferencesAnyHost = (CFStringRef)@"kCFPreferencesAnyHost";
static NSUserDefaults *defaults_of(CFStringRef app) {
  NSString *name = (NSString *)app;
  if ([name isEqualToString:(NSString *)kCFPreferencesCurrentApplication] ||
      [name isEqualToString:[[NSBundle mainBundle] bundleIdentifier]])
    return [NSUserDefaults standardUserDefaults];
  if ([name isEqualToString:(NSString *)kCFPreferencesAnyApplication]) name = NSGlobalDomain;
  return [[[NSUserDefaults alloc] initWithSuiteName:name] autorelease];
}
CFPropertyListRef CFPreferencesCopyAppValue(CFStringRef key, CFStringRef app) {
  return [[defaults_of(app) objectForKey:(NSString *)key] retain];
}
void CFPreferencesSetAppValue(CFStringRef key, CFPropertyListRef value, CFStringRef app) {
  if (value) [defaults_of(app) setObject:(id)value forKey:(NSString *)key];
  else [defaults_of(app) removeObjectForKey:(NSString *)key];
}
CFArrayRef CFPreferencesCopyKeyList(CFStringRef app, CFStringRef user, CFStringRef host) {
  NSString *name = [(NSString *)app isEqualToString:(NSString *)kCFPreferencesCurrentApplication]
                       ? [[NSBundle mainBundle] bundleIdentifier]
                       : (NSString *)app;
  NSArray *keys = [[[NSUserDefaults standardUserDefaults] persistentDomainForName:name ?: @""] allKeys];
  return [keys count] ? (CFArrayRef)[keys retain] : NULL;
}
Boolean CFPreferencesAppSynchronize(CFStringRef app) { return [defaults_of(app) synchronize]; }
static id valid(CFStringRef key, CFStringRef app, Boolean *ok) {
  id v = [defaults_of(app) objectForKey:(NSString *)key];
  if (![v isKindOfClass:[NSNumber class]] && ![v isKindOfClass:[NSString class]]) v = nil;
  if (ok) *ok = v != nil;
  return v;
}
Boolean CFPreferencesGetAppBooleanValue(CFStringRef key, CFStringRef app, Boolean *ok) {
  return [(NSNumber *)valid(key, app, ok) boolValue];
}
CFIndex CFPreferencesGetAppIntegerValue(CFStringRef key, CFStringRef app, Boolean *ok) {
  return [(NSNumber *)valid(key, app, ok) integerValue];
}

// ---- Property lists ----
CFPropertyListRef CFPropertyListCreateDeepCopy(CFAllocatorRef a, CFPropertyListRef plist, CFOptionFlags options) {
  return plist ? APXPlistCopy((id)plist, options != kCFPropertyListImmutable,
                              options & kCFPropertyListMutableContainersAndLeaves)
               : NULL;
}
Boolean CFPropertyListIsValid(CFPropertyListRef plist, CFPropertyListFormat format) {
  id copy = plist ? APXPlistCopy((id)plist, NO, NO) : nil;
  [copy release];
  return copy != nil;
}
