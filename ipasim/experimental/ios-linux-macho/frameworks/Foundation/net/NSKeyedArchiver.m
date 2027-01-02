// Archives in Apple's layout: $objects lists every object once, "$null" first, and CF$UID values refer to it; an object is a
// dictionary of its keys with $class, whose entry holds $classname and $classes. NSString, NSNumber and NSData are written
// as they are. The collections' own coding (NSArray.m and others) hands over whole arrays under NS.objects and NS.keys, and
// raw values under NS.string and NS.data: those go in place rather than as objects.
#import "Net_Private.h"
#include <objc/runtime.h>

NSExceptionName const NSInvalidArchiveOperationException = @"NSInvalidArchiveOperationException";
NSExceptionName const NSInvalidUnarchiveOperationException = @"NSInvalidUnarchiveOperationException";
NSString *const NSKeyedArchiveRootObjectKey = @"root";

static NSMutableDictionary<NSString *, NSString *> *globalNames;  // class -> name in archives
static NSMutableDictionary<NSString *, Class> *globalClasses;     // name in archives -> class

@implementation NSObject (NSKeyedArchiverObjectSubstitution)
- (Class)classForKeyedArchiver { return self.classForCoder; }
- (id)replacementObjectForKeyedArchiver:(NSKeyedArchiver *)a { return [self replacementObjectForCoder:a]; }
+ (NSArray<NSString *> *)classFallbacksForKeyedArchiver { return @[]; }
@end
@implementation NSObject (NSKeyedUnarchiverObjectSubstitution)
+ (Class)classForKeyedUnarchiver { return self; }
@end

static NSString *escaped(NSString *key) { return [key hasPrefix:@"$"] ? [@"$" stringByAppendingString:key] : key; }
static BOOL isCollection(id o) {
  return [o isKindOfClass:[NSArray class]] || [o isKindOfClass:[NSDictionary class]] || [o isKindOfClass:[NSSet class]] ||
         [o isKindOfClass:[NSOrderedSet class]];
}
static BOOL isSecure(Class c) {
  return [c conformsToProtocol:@protocol(NSSecureCoding)] && [c respondsToSelector:@selector(supportsSecureCoding)] && [c supportsSecureCoding];
}
// NSValue's structures of doubles: how each is marked and named in an archive. How iOS marks the last three is
// written down nowhere: those marks are our own.
typedef struct { int special, count; const char *type; NSString *__unsafe_unretained key; } Special;
static const Special specials[] = {
  {1, 2, "{CGPoint=dd}", @"NS.pointval"}, {2, 2, "{CGSize=dd}", @"NS.sizeval"},
  {3, 4, "{CGRect={CGPoint=dd}{CGSize=dd}}", @"NS.rectval"}, {12, 4, "{UIEdgeInsets=dddd}", @"NS.edgeval"},
  {101, 6, "{CGAffineTransform=dddddd}", @"NS.atval"}, {102, 2, "{UIOffset=dd}", @"NS.offsetval"},
};
static NSString *const edges[] = {@"NS.edgeval.top", @"NS.edgeval.left", @"NS.edgeval.bottom", @"NS.edgeval.right"};
static const Special *specialOf(const char *type, int special) {
  for (size_t i = 0; i < sizeof specials / sizeof *specials; i++) {
    const Special *s = &specials[i];
    if (type ? !strncmp(type, s->type, strcspn(s->type, "=") + 1) : special == s->special) return s;
  }
  return NULL;
}
static NSString *doublesText(const double *v, int count) {
  char t[6][40];
  for (int i = 0; i < count; i++) APXFormatDouble(t[i], v[i]);
  if (count == 2) return [NSString stringWithFormat:@"{%s, %s}", t[0], t[1]];
  if (count == 6) return [NSString stringWithFormat:@"[%s, %s, %s, %s, %s, %s]", t[0], t[1], t[2], t[3], t[4], t[5]];
  return [NSString stringWithFormat:@"{{%s, %s}, {%s, %s}}", t[0], t[1], t[2], t[3]];
}

// ---- Writing ----
@interface __APXConditional : NSObject {  // a reference that counts only if the object is archived for another reason
 @public
  NSMutableDictionary *_in;
  NSString *_key;
  id _object;
}
@end
@implementation __APXConditional
@end

@implementation NSKeyedArchiver {
  NSMutableArray *_objects;
  NSMutableDictionary *_top;
  NSMutableDictionary *_current;                      // the object being encoded, or _top
  id _encoding;                                       // the object itself
  NSUInteger _next;                                   // of the values without a key
  NSMapTable<id, __APXArchiverUID *> *_references;    // by address, the objects kept alive
  NSMapTable<id, id> *_replaced;
  NSMutableDictionary<NSString *, __APXArchiverUID *> *_strings, *_classes;
  NSMutableDictionary<NSString *, NSString *> *_names;
  NSMutableArray<__APXConditional *> *_conditional;
  NSMutableData *_out;
  NSData *_encoded;
  NSError *_failure;  // set instead of raising, for archivedDataWithRootObject:requiringSecureCoding:error:
  BOOL _quiet;
}
@synthesize delegate = _delegate, outputFormat = _outputFormat, requiresSecureCoding = _requiresSecureCoding;

- (instancetype)initForWritingWithMutableData:(NSMutableData *)data {
  if ((self = [super init])) {
    _out = data;
    _objects = [NSMutableArray arrayWithObject:@"$null"];
    _current = _top = [NSMutableDictionary dictionary];
    _references = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality
                                        valueOptions:NSPointerFunctionsStrongMemory];
    _replaced = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality
                                      valueOptions:NSPointerFunctionsStrongMemory];
    _strings = [NSMutableDictionary dictionary];
    _classes = [NSMutableDictionary dictionary];
    _names = [NSMutableDictionary dictionary];
    _conditional = [NSMutableArray array];
    _outputFormat = NSPropertyListBinaryFormat_v1_0;
  }
  return self;
}
- (instancetype)init { return [self initForWritingWithMutableData:[NSMutableData data]]; }
- (instancetype)initRequiringSecureCoding:(BOOL)secure {
  if ((self = [self init])) _requiresSecureCoding = secure;
  return self;
}
+ (NSData *)archivedDataWithRootObject:(id)root requiringSecureCoding:(BOOL)secure error:(NSError **)error {
  NSKeyedArchiver *a = [[self alloc] initRequiringSecureCoding:secure];
  a->_quiet = YES;
  [a encodeObject:root forKey:NSKeyedArchiveRootObjectKey];
  NSData *d = a->_failure ? nil : a.encodedData;
  if (!d) APXSetError(error, a->_failure);
  return d;
}
+ (NSData *)archivedDataWithRootObject:(id)root {
  NSKeyedArchiver *a = [[self alloc] init];
  [a encodeObject:root forKey:NSKeyedArchiveRootObjectKey];
  return a.encodedData;
}
+ (BOOL)archiveRootObject:(id)root toFile:(NSString *)path { return [[self archivedDataWithRootObject:root] writeToFile:path atomically:YES]; }

+ (void)setClassName:(NSString *)name forClass:(Class)cls {
  @synchronized([NSKeyedArchiver class]) {
    if (!globalNames) globalNames = [NSMutableDictionary dictionary];
    globalNames[NSStringFromClass(cls)] = name;
  }
}
+ (NSString *)classNameForClass:(Class)cls { @synchronized([NSKeyedArchiver class]) { return globalNames[NSStringFromClass(cls)]; } }
- (void)setClassName:(NSString *)name forClass:(Class)cls { _names[NSStringFromClass(cls)] = name; }
- (NSString *)classNameForClass:(Class)cls { return _names[NSStringFromClass(cls)]; }

- (BOOL)allowsKeyedCoding { return YES; }
- (void)_apxFail:(NSString *)text {
  if (!_quiet) APXRaise(NSInvalidArchiveOperationException, @"%@", text);
  if (!_failure) _failure = APXCocoaError(NSCoderInvalidValueError, text);
}

- (__APXArchiverUID *)_apxAppend:(id)value {
  [_objects addObject:value];
  return [__APXArchiverUID uid:(uint32_t)_objects.count - 1];
}
- (__APXArchiverUID *)_apxClassEntry:(Class)cls {
  NSString *real = NSStringFromClass(cls), *name = [self classNameForClass:cls] ?: [[self class] classNameForClass:cls] ?: real;
  __APXArchiverUID *known = _classes[real];
  if (known) return known;
  NSMutableArray *chain = [NSMutableArray arrayWithObject:name];
  for (Class c = class_getSuperclass(cls); c; c = class_getSuperclass(c)) [chain addObject:NSStringFromClass(c)];
  NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithObjectsAndKeys:name, @"$classname", chain, @"$classes", nil];
  NSArray *hints = [cls classFallbacksForKeyedArchiver];
  if (hints.count) entry[@"$classhints"] = hints;
  return _classes[real] = [self _apxAppend:entry];
}
// What stands for the object: a reference, after its first time through encodeWithCoder:.
- (__APXArchiverUID *)_apxReference:(id)object {
  if (!object) return [__APXArchiverUID uid:0];
  __APXArchiverUID *known = [_references objectForKey:object];
  if (known) return known;
  id original = object, replaced = [_replaced objectForKey:object];
  if (replaced) object = replaced;
  else {
    object = [object replacementObjectForKeyedArchiver:self];
    if (object && [_delegate respondsToSelector:@selector(archiver:willEncodeObject:)]) object = [_delegate archiver:self willEncodeObject:object];
    if (object != original) {
      if ([_delegate respondsToSelector:@selector(archiver:willReplaceObject:withObject:)])
        [_delegate archiver:self willReplaceObject:original withObject:object];
      if (object) [_replaced setObject:object forKey:original];
    }
  }
  if (!object) return [__APXArchiverUID uid:0];
  if ((known = [_references objectForKey:object])) return known;

  Class cls = [object isKindOfClass:[NSDecimalNumber class]] ? [NSDecimalNumber class] : [object classForKeyedArchiver] ?: [object class];
  if (cls == [NSString class]) {
    __APXArchiverUID *same = _strings[object];
    if (!same) {
      NSString *s = [object copy];
      same = _strings[s] = [self _apxAppend:s];
    }
    [_references setObject:same forKey:object];
    return same;
  }
  if (cls == [NSNumber class] || cls == [NSData class]) {
    known = [self _apxAppend:[object copy]];
    [_references setObject:known forKey:object];
    return known;
  }
  if (_requiresSecureCoding && !isSecure(cls)) {
    [self _apxFail:[NSString stringWithFormat:@"This decoder will only decode classes that adopt NSSecureCoding. Class '%@' does not adopt it.", cls]];
    return [__APXArchiverUID uid:0];
  }
  if (_quiet && ![object respondsToSelector:@selector(encodeWithCoder:)]) {
    [self _apxFail:[NSString stringWithFormat:@"-[%@ encodeWithCoder:]: unrecognized selector sent to instance %p", cls, object]];
    return [__APXArchiverUID uid:0];
  }
  NSMutableDictionary *entry = [NSMutableDictionary dictionary], *outer = _current;
  known = [self _apxAppend:entry];
  [_references setObject:known forKey:object];
  NSUInteger next = _next;
  id encoding = _encoding;
  _current = entry;
  _encoding = object;
  _next = 0;
  if (cls == [NSValue class]) [self _apxEncodeValue:object];
  else [object encodeWithCoder:self];
  _current = outer;
  _encoding = encoding;
  _next = next;
  entry[@"$class"] = [self _apxClassEntry:cls];
  if ([_delegate respondsToSelector:@selector(archiver:didEncodeObject:)]) [_delegate archiver:self didEncodeObject:object];
  return known;
}
- (void)_apxEncodeValue:(NSValue *)v {
  BOOL range = !strncmp(v.objCType, "{_NSRange", 9);
  const Special *s = specialOf(v.objCType, 0);
  double d[6];
  if (!s && !range)
    return [self
        _apxFail:[NSString stringWithFormat:@"*** -[NSKeyedArchiver encodeValueOfObjCType:at:]: this archiver cannot "
                                            @"encode structs (%s)",
                                            v.objCType]];
  _current[@"NS.special"] = @(range ? 4 : s->special);
  if (range) {
    NSRange r = v.rangeValue;
    _current[@"NS.rangeval.location"] = [self _apxReference:@(r.location)];
    _current[@"NS.rangeval.length"] = [self _apxReference:@(r.length)];
    return;
  }
  [v getValue:d size:(NSUInteger)s->count * sizeof(double)];
  if (s->special == 12) for (int i = 0; i < 4; i++) _current[edges[i]] = @(d[i]);
  else _current[s->key] = [self _apxReference:doublesText(d, s->count)];
}

- (void)_apxPut:(id)value forKey:(NSString *)key {
  if (!key) APXRaise(NSInvalidArgumentException, @"*** -[NSKeyedArchiver encodeObject:forKey:]: nil key");
  if (_encoded) APXRaise(NSInvalidArchiveOperationException, @"*** -[NSKeyedArchiver encodeObject:forKey:]: archive already finished, cannot encode anything more");
  if (value) _current[escaped(key)] = value;
}
- (void)encodeObject:(id)o forKey:(NSString *)key {
  if (isCollection(_encoding) && [o isKindOfClass:[NSArray class]] && ([key isEqualToString:@"NS.objects"] || [key isEqualToString:@"NS.keys"])) {
    NSMutableArray *all = [NSMutableArray arrayWithCapacity:[o count]];
    for (id item in o) [all addObject:[self _apxReference:item]];
    return [self _apxPut:all forKey:key];
  }
  if (([key isEqualToString:@"NS.string"] && [_encoding isKindOfClass:[NSString class]]) ||
      ([key isEqualToString:@"NS.data"] && [_encoding isKindOfClass:[NSData class]])) return [self _apxPut:[o copy] forKey:key];
  [self _apxPut:[self _apxReference:o] forKey:key];
}
- (void)encodeConditionalObject:(id)o forKey:(NSString *)key {
  if (!o || [_references objectForKey:o]) return [self encodeObject:o forKey:key];
  [self _apxPut:[__APXArchiverUID uid:0] forKey:key];
  __APXConditional *c = [__APXConditional new];
  c->_in = _current;
  c->_key = escaped(key);
  c->_object = o;
  [_conditional addObject:c];
}
- (void)encodeBool:(BOOL)v forKey:(NSString *)key { [self _apxPut:@(v) forKey:key]; }
- (void)encodeInt:(int)v forKey:(NSString *)key { [self _apxPut:@(v) forKey:key]; }
- (void)encodeInt32:(int32_t)v forKey:(NSString *)key { [self _apxPut:@(v) forKey:key]; }
- (void)encodeInt64:(int64_t)v forKey:(NSString *)key { [self _apxPut:@(v) forKey:key]; }
- (void)encodeFloat:(float)v forKey:(NSString *)key { [self _apxPut:@(v) forKey:key]; }
- (void)encodeDouble:(double)v forKey:(NSString *)key { [self _apxPut:@(v) forKey:key]; }
- (void)encodeBytes:(const uint8_t *)p length:(NSUInteger)n forKey:(NSString *)key { [self _apxPut:[NSData dataWithBytes:p length:n] forKey:key]; }

// Without a key, values are numbered.
- (void)_apxPutNext:(id)value { _current[[NSString stringWithFormat:@"$%lu", (unsigned long)_next++]] = value; }
- (void)encodeObject:(id)o { [self _apxPutNext:[self _apxReference:o]]; }
- (void)encodeConditionalObject:(id)o { [self encodeObject:o]; }
- (void)encodeDataObject:(NSData *)d { [self encodeObject:d]; }
- (void)encodeValueOfObjCType:(const char *)type at:(const void *)p {
  switch (*type) {
    case '@': case '#': return [self encodeObject:*type == '#' ? (id)NSStringFromClass(*(Class const *)p) : *(__unsafe_unretained id const *)p];
    case ':': return [self encodeObject:NSStringFromSelector(*(SEL const *)p)];
    case '*': return [self encodeObject:*(char *const *)p ? @(*(char *const *)p) : nil];
    case '{': case '(': case '[': case '^':
      return [self _apxFail:[NSString stringWithFormat:@"*** -[NSKeyedArchiver encodeValueOfObjCType:at:]: this archiver cannot encode structs (%s)", type]];
    case 'B': return [self _apxPutNext:@(*(const BOOL *)p)];
    default: [self _apxPutNext:[[NSNumber alloc] initWithBytes:p objCType:type]];
  }
}

- (void)finishEncoding {
  if (_encoded) return;
  if ([_delegate respondsToSelector:@selector(archiverWillFinish:)]) [_delegate archiverWillFinish:self];
  for (__APXConditional *c in _conditional) {
    __APXArchiverUID *u = [_references objectForKey:c->_object];
    if (u) c->_in[c->_key] = u;
  }
  NSDictionary *all = @{@"$version" : @100000, @"$archiver" : NSStringFromClass([self class]), @"$top" : _top, @"$objects" : _objects};
  NSError *error = nil;
  _encoded = [NSPropertyListSerialization dataWithPropertyList:all format:_outputFormat options:0 error:&error];
  if (!_encoded) {
    [self _apxFail:[NSString stringWithFormat:@"*** -[NSKeyedArchiver finishEncoding]: %@", error]];
    _encoded = [NSData data];
  }
  [_out setData:_encoded];
  if ([_delegate respondsToSelector:@selector(archiverDidFinish:)]) [_delegate archiverDidFinish:self];
}
- (NSData *)encodedData {
  [self finishEncoding];
  return _encoded;
}
@end

// ---- Reading ----
@implementation NSKeyedUnarchiver {
  NSArray *_objects;
  NSDictionary *_top, *_current;
  NSMutableDictionary<NSNumber *, id> *_done;   // reference -> object, from its alloc on
  NSMutableIndexSet *_underWay;                 // collections and values that are not complete yet
  Class _decoding;
  NSUInteger _next;
  NSSet<Class> *_allowed;
  NSMutableDictionary<NSString *, Class> *_classes;
  NSError *_error;
  const char *_stack;  // where decoding began
  NSInteger _paired;   // how many entries the first of NS.keys and NS.objects had, or -1
}
@synthesize delegate = _delegate, requiresSecureCoding = _requiresSecureCoding, decodingFailurePolicy = _policy;

- (NSString *)_apxLoad:(NSData *)data {  // what is wrong with it, or nil
  NSDictionary *all = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
  if (![all isKindOfClass:[NSDictionary class]]) return @"the data is not in the correct format";
  if (![all[@"$objects"] isKindOfClass:[NSArray class]] || ![all[@"$top"] isKindOfClass:[NSDictionary class]] ||
      ![all[@"$archiver"] isKindOfClass:[NSString class]]) return @"the data is not a keyed archive";
  _objects = all[@"$objects"];
  _current = _top = all[@"$top"];
  _done = [NSMutableDictionary dictionary];
  _underWay = [NSMutableIndexSet indexSet];
  _classes = [NSMutableDictionary dictionary];
  return nil;
}
- (instancetype)initForReadingFromData:(NSData *)data error:(NSError **)error {
  if (!(self = [super init])) return nil;
  _requiresSecureCoding = YES;
  _policy = NSDecodingFailurePolicySetErrorAndReturn;
  NSString *wrong = [self _apxLoad:data];
  if (!wrong) return self;
  APXSetError(error, APXCocoaError(NSCoderReadCorruptError, [NSString stringWithFormat:@"*** -[NSKeyedUnarchiver _initForReadingFromData:error:"
                                                                                        @"throwLegacyExceptions:]: %@", wrong]));
  return nil;
}
- (instancetype)initForReadingWithData:(NSData *)data {
  if (!(self = [super init])) return nil;
  if ([self _apxLoad:data]) {
    const uint8_t *b = data.bytes;
    NSMutableString *head = [NSMutableString string];
    for (NSUInteger i = 0; i < 8 && i < data.length; i++) [head appendFormat:@"0x%x%@", b[i], i == 7 || i == data.length - 1 ? @"" : @", "];
    APXRaise(NSInvalidArgumentException, @"*** -[NSKeyedUnarchiver initForReadingWithData:]: incomprehensible archive (%@)", head);
  }
  return self;
}
- (instancetype)init {
  if ((self = [super init])) _current = _top = @{};
  return self;
}
+ (id)unarchivedObjectOfClasses:(NSSet<Class> *)classes fromData:(NSData *)data error:(NSError **)error {
  NSKeyedUnarchiver *u = [[self alloc] initForReadingFromData:data error:error];
  id o = [u decodeObjectOfClasses:classes forKey:NSKeyedArchiveRootObjectKey];
  if (u.error) APXSetError(error, u.error);
  return u.error ? nil : o;
}
+ (id)unarchivedObjectOfClass:(Class)cls fromData:(NSData *)data error:(NSError **)error {
  return [self unarchivedObjectOfClasses:[NSSet setWithObject:cls] fromData:data error:error];
}
+ (NSArray *)unarchivedArrayOfObjectsOfClasses:(NSSet<Class> *)classes fromData:(NSData *)data error:(NSError **)error {
  NSKeyedUnarchiver *u = [[self alloc] initForReadingFromData:data error:error];
  NSArray *a = [u decodeArrayOfObjectsOfClasses:classes forKey:NSKeyedArchiveRootObjectKey];
  if (u.error) APXSetError(error, u.error);
  return u.error ? nil : a;
}
+ (NSArray *)unarchivedArrayOfObjectsOfClass:(Class)cls fromData:(NSData *)data error:(NSError **)error {
  return [self unarchivedArrayOfObjectsOfClasses:[NSSet setWithObject:cls] fromData:data error:error];
}
+ (NSDictionary *)unarchivedDictionaryWithKeysOfClasses:(NSSet<Class> *)keys objectsOfClasses:(NSSet<Class> *)values fromData:(NSData *)data
                                                  error:(NSError **)error {
  NSKeyedUnarchiver *u = [[self alloc] initForReadingFromData:data error:error];
  NSDictionary *d = [u decodeDictionaryWithKeysOfClasses:keys objectsOfClasses:values forKey:NSKeyedArchiveRootObjectKey];
  if (u.error) APXSetError(error, u.error);
  return u.error ? nil : d;
}
+ (NSDictionary *)unarchivedDictionaryWithKeysOfClass:(Class)key objectsOfClass:(Class)value fromData:(NSData *)data error:(NSError **)error {
  return [self unarchivedDictionaryWithKeysOfClasses:[NSSet setWithObject:key] objectsOfClasses:[NSSet setWithObject:value] fromData:data
                                               error:error];
}
+ (id)unarchiveObjectWithData:(NSData *)data {
  return data ? [[[self alloc] initForReadingWithData:data] decodeObjectForKey:NSKeyedArchiveRootObjectKey] : nil;
}
+ (id)unarchiveObjectWithFile:(NSString *)path { return [self unarchiveObjectWithData:[NSData dataWithContentsOfFile:path]]; }
+ (id)unarchiveTopLevelObjectWithData:(NSData *)data error:(NSError **)error {
  NSKeyedUnarchiver *u = [[self alloc] initForReadingFromData:data error:error];
  u.requiresSecureCoding = NO;
  id o = [u decodeObjectForKey:NSKeyedArchiveRootObjectKey];
  if (u.error) APXSetError(error, u.error);
  return u.error ? nil : o;
}

+ (void)setClass:(Class)cls forClassName:(NSString *)name {
  @synchronized([NSKeyedUnarchiver class]) {
    if (!globalClasses) globalClasses = [NSMutableDictionary dictionary];
    globalClasses[name] = cls;
  }
}
+ (Class)classForClassName:(NSString *)name { @synchronized([NSKeyedUnarchiver class]) { return globalClasses[name]; } }
- (void)setClass:(Class)cls forClassName:(NSString *)name { _classes[name] = cls; }
- (Class)classForClassName:(NSString *)name { return _classes[name]; }

- (BOOL)allowsKeyedCoding { return YES; }
- (NSError *)error { return _error; }
- (NSSet<Class> *)allowedClasses { return _allowed; }
- (void)failWithError:(NSError *)error {
  if (_policy == NSDecodingFailurePolicyRaiseException) return [super failWithError:error];
  if (!_error) _error = error;
}
- (void)_apxFail:(NSString *)format, ... {
  va_list args;
  va_start(args, format);
  NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
  va_end(args);
  [self failWithError:APXCocoaError(NSCoderReadCorruptError, text)];
}

static BOOL isPlist(Class c) {
  Class all[] = {[NSString class], [NSNumber class], [NSData class], [NSDate class], [NSArray class], [NSDictionary class]};
  for (int i = 0; i < 6; i++) if ([c isSubclassOfClass:all[i]]) return YES;
  return NO;
}
- (BOOL)_apxAllow:(Class)cls key:(NSString *)key {
  if (!_requiresSecureCoding) return YES;
  for (Class c in _allowed) if ([cls isSubclassOfClass:c]) return YES;
  if (_decoding && [key hasPrefix:@"NS."] && isPlist(cls)) return YES;  // iOS lets these pass inside a collection
  [self _apxFail:@"value for key '%@' was of unexpected class '%@'.\nAllowed classes are:\n %@", key, cls, _allowed];
  return NO;
}
- (Class)_apxClassOf:(NSDictionary *)entry key:(NSString *)key {
  __APXArchiverUID *u = entry[@"$class"];
  NSDictionary *info = [u isKindOfClass:[__APXArchiverUID class]] && u->_value < _objects.count ? _objects[u->_value] : nil;
  NSString *name = [info isKindOfClass:[NSDictionary class]] ? info[@"$classname"] : nil;
  if (![name isKindOfClass:[NSString class]]) {
    [self _apxFail:@"*** -[NSKeyedUnarchiver decodeObjectForKey:]: the object for key (%@) has no class", key];
    return Nil;
  }
  Class cls = [self classForClassName:name] ?: [[self class] classForClassName:name] ?: NSClassFromString(name);
  if (!cls && [name isEqual:@"NSDecimalNumberPlaceholder"]) cls = [NSDecimalNumber class];  // as models of momc call it
  NSArray *names = info[@"$classes"], *hints = info[@"$classhints"];
  if (!cls && [_delegate respondsToSelector:@selector(unarchiver:cannotDecodeObjectOfClassName:originalClasses:)])
    cls = [_delegate unarchiver:self cannotDecodeObjectOfClassName:name originalClasses:[names isKindOfClass:[NSArray class]] ? names : @[name]];
  if (!cls && [hints isKindOfClass:[NSArray class]])
    for (NSString *h in hints) if (!cls && [h isKindOfClass:[NSString class]]) cls = NSClassFromString(h);
  if (!cls)
    [self _apxFail:@"*** -[NSKeyedUnarchiver decodeObjectForKey:]: cannot decode object of class (%@) for key (%@) because no class named \"%@\" was "
               @"found; the class needs to be defined in source code or linked in from a library (ensure the class is part of the correct "
               @"target). If the class was renamed, use setClassName:forClass: to add a class translation mapping to NSKeyedUnarchiver",
               name, key, name];
  return cls ? [cls classForKeyedUnarchiver] : Nil;
}
- (id)_apxDecodeValue {
  int special = [self decodeIntForKey:@"NS.special"];
  const Special *s = specialOf(NULL, special);
  double d[6] = {0};
  if (special == 4) {
    NSNumber *at = [self decodeObjectForKey:@"NS.rangeval.location"], *n = [self decodeObjectForKey:@"NS.rangeval.length"];
    if ([at isKindOfClass:[NSNumber class]] && [n isKindOfClass:[NSNumber class]])
      return [NSValue valueWithRange:NSMakeRange(at.unsignedLongValue, n.unsignedLongValue)];
  } else if (special == 12) {
    for (int i = 0; i < 4; i++) d[i] = [self decodeDoubleForKey:edges[i]];
    return [NSValue valueWithBytes:d objCType:s->type];
  } else if (s) {
    NSString *text = [self decodeObjectForKey:s->key];
    int i = 0;
    if ([text isKindOfClass:[NSString class]]) {
      for (NSString *part in [text componentsSeparatedByString:@","]) {
        if (i < s->count)
          d[i++] = [part stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"{}[] "]]
                       .doubleValue;
      }
      if (i == s->count) return [NSValue valueWithBytes:d objCType:s->type];
    }
  }
  [self _apxFail:@"*** -[NSKeyedUnarchiver decodeObjectForKey:]: an NSValue of an unknown kind (%d)", special];
  return nil;
}
- (id)_apxObjectFor:(__APXArchiverUID *)reference key:(NSString *)key {
  uint32_t uid = reference->_value;
  if (uid >= _objects.count) {
    [self _apxFail:@"*** -[NSKeyedUnarchiver decodeObjectForKey:]: the value for key (%@) refers to an object that is not there", key];
    return nil;
  }
  id raw = _objects[uid], known = _done[@(uid)];
  if (!uid) return nil;
  if (known) {
    if ([_underWay containsIndex:uid]) {
      [self _apxFail:@"*** -[NSKeyedUnarchiver decodeObjectForKey:]: the value for key (%@) contains itself", key];
      return nil;
    }
    return [self _apxAllow:[known class] key:key] ? known : nil;
  }
  if (![raw isKindOfClass:[NSDictionary class]]) {
    BOOL plain = [raw isKindOfClass:[NSString class]] || [raw isKindOfClass:[NSNumber class]] || [raw isKindOfClass:[NSData class]];
    if (!plain) [self _apxFail:@"*** -[NSKeyedUnarchiver decodeObjectForKey:]: the value for key (%@) is damaged", key];
    else if ([self _apxAllow:[raw class] key:key]) {
      _done[@(uid)] = raw;
      return raw;
    }
    return nil;
  }
  Class cls = [self _apxClassOf:raw key:key];
  if (!cls || ![self _apxAllow:cls key:key]) return nil;
  if (_requiresSecureCoding && !isSecure(cls)) {
    [self _apxFail:@"This decoder will only decode classes that adopt NSSecureCoding. Class '%@' does not adopt it.", cls];
    return nil;
  }
  BOOL foundation = [cls isSubclassOfClass:[NSNumber class]] && cls != [NSDecimalNumber class];
  if (foundation || ![cls instancesRespondToSelector:@selector(initWithCoder:)]) {
    [self _apxFail:@"*** -[NSKeyedUnarchiver decodeObjectForKey:]: an object of class (%@) for key (%@) cannot be decoded", cls, key];
    return nil;
  }
  char here;
  if (!_stack) _stack = &here;
  if (_stack - &here > (NSThread.isMainThread ? 6 << 20 : 300 << 10)) {
    _stack = NULL;
    [self _apxFail:@"*** -[NSKeyedUnarchiver decodeObjectForKey:]: the objects are nested too deeply"];
    return nil;
  }
  BOOL outermost = _stack == &here;

  NSDictionary *outer = _current;
  Class decoding = _decoding;
  NSUInteger next = _next;
  NSInteger paired = _paired;
  _current = raw;
  _next = 0;
  _paired = -1;
  id o = nil;
  BOOL collection = [cls isSubclassOfClass:[NSArray class]] || [cls isSubclassOfClass:[NSDictionary class]] ||
                    [cls isSubclassOfClass:[NSSet class]] || [cls isSubclassOfClass:[NSOrderedSet class]];
  _decoding = collection ? cls : Nil;
  if (cls == [NSValue class]) {
    NSSet *allowed = _allowed;
    _allowed = [NSSet setWithObjects:[NSString class], [NSNumber class], nil];
    o = [self _apxDecodeValue];
    _allowed = allowed;
  } else {
    // Its own references to itself get the new object; a collection cannot be used before it is filled.
    o = [cls alloc];
    if (o) _done[@(uid)] = o;
    if (collection) [_underWay addIndex:uid];
    o = [o initWithCoder:self];
    [_underWay removeIndex:uid];
    if (o) o = [o awakeAfterUsingCoder:self];
  }
  _current = outer;
  _decoding = decoding;
  _next = next;
  _paired = paired;
  if (outermost) _stack = NULL;
  if (_error) o = nil;
  if (o && [_delegate respondsToSelector:@selector(unarchiver:didDecodeObject:)]) {
    id other = [_delegate unarchiver:self didDecodeObject:o];
    if (other != o && [_delegate respondsToSelector:@selector(unarchiver:willReplaceObject:withObject:)])
      [_delegate unarchiver:self willReplaceObject:o withObject:other];
    o = other;
  }
  if (o) _done[@(uid)] = o;
  else [_done removeObjectForKey:@(uid)];
  return o;
}

- (id)_apxValueFor:(NSString *)key { return _error || !key ? nil : _current[escaped(key)]; }
- (BOOL)containsValueForKey:(NSString *)key { return [self _apxValueFor:key] != nil; }
- (id)_apxDecode:(id)value key:(NSString *)key {
  if ([value isKindOfClass:[__APXArchiverUID class]]) return [self _apxObjectFor:value key:key];
  if ([value isKindOfClass:[NSArray class]] && _decoding) {
    NSMutableArray *all = [NSMutableArray arrayWithCapacity:[value count]];
    for (id item in value) {
      id o = _error || ![item isKindOfClass:[__APXArchiverUID class]] ? nil : [self _apxObjectFor:item key:key];
      if (!o && !_error) [self _apxFail:@"*** -[%@ initWithCoder:]: decoded nil for an object of key (%@)", _decoding, key];
      if (o) [all addObject:o];
    }
    if (_paired >= 0 && all.count != (NSUInteger)_paired && !_error)
      [self _apxFail:@"*** -[NSDictionary initWithCoder:]: count of keys differs from count of objects"];
    if (_error) return [self _apxFiller];
    _paired = all.count;
    return all;
  }
  // The text and the bytes of the mutable classes are in place.
  if (([key isEqualToString:@"NS.string"] && [value isKindOfClass:[NSString class]]) ||
      ([key isEqualToString:@"NS.data"] && [value isKindOfClass:[NSData class]])) return value;
  return nil;
}
// After an error the result is dropped, but a dictionary still wants as many keys as objects.
- (NSArray *)_apxFiller {
  NSMutableArray *a = [NSMutableArray array];
  if (_paired < 0) _paired = 0;
  for (NSInteger i = 0; i < _paired; i++) [a addObject:NSNull.null];
  return a;
}
- (id)decodeObjectForKey:(NSString *)key {
  id value = [self _apxValueFor:key];
  if (_decoding && ([key isEqualToString:@"NS.keys"] || [key isEqualToString:@"NS.objects"]) && ![value isKindOfClass:[NSArray class]]) {
    if ((value || _paired > 0) && !_error) [self _apxFail:@"*** -[%@ initWithCoder:]: the value for key (%@) is damaged", _decoding, key];
    return [self _apxFiller];
  }
  return [self _apxDecode:value key:key];
}
- (id)decodeObjectOfClasses:(NSSet<Class> *)classes forKey:(NSString *)key {
  id value = [self _apxValueFor:key];
  if (!value) return nil;
  NSSet *outer = _allowed;
  Class decoding = _decoding;
  _allowed = [classes copy] ?: [NSSet set];
  _decoding = Nil;
  id o = [self _apxDecode:value key:key];
  _allowed = outer;
  _decoding = decoding;
  return o;
}

- (NSNumber *)_apxNumberFor:(NSString *)key as:(const char *)kind {
  id v = [self _apxValueFor:key];
  if (!v || [v isKindOfClass:[NSNumber class]]) return v;
  [self _apxFail:@"*** -[NSKeyedUnarchiver decode%sForKey:]: value for key (%@) is not %s", kind, key,
             *kind == 'B' ? "a boolean" : *kind == 'I' ? "an integer number" : "a float or double number"];
  return nil;
}
- (BOOL)decodeBoolForKey:(NSString *)k { return [self _apxNumberFor:k as:"Bool"].boolValue; }
- (int64_t)decodeInt64ForKey:(NSString *)k { return [self _apxNumberFor:k as:"Int64"].longLongValue; }
- (int32_t)decodeInt32ForKey:(NSString *)k {
  long long v = [self _apxNumberFor:k as:"Int32"].longLongValue;
  if (v == (int32_t)v) return (int32_t)v;
  [self _apxFail:@"*** -[NSKeyedUnarchiver decodeInt32ForKey:]: value (%lld) for key (%@) too large to fit in 32-bit integer", v, k];
  return 0;
}
- (int)decodeIntForKey:(NSString *)k { return [self decodeInt32ForKey:k]; }
- (float)decodeFloatForKey:(NSString *)k { return [self _apxNumberFor:k as:"Float"].floatValue; }
- (double)decodeDoubleForKey:(NSString *)k { return [self _apxNumberFor:k as:"Double"].doubleValue; }
- (const uint8_t *)decodeBytesForKey:(NSString *)k returnedLength:(NSUInteger *)n {
  NSData *d = [self _apxValueFor:k];
  if (n) *n = 0;
  if (!d) return NULL;
  if ([d isKindOfClass:[__APXArchiverUID class]] && ((__APXArchiverUID *)d)->_value < _objects.count) d = _objects[((__APXArchiverUID *)d)->_value];
  if (![d isKindOfClass:[NSData class]]) {
    [self _apxFail:@"*** -[NSKeyedUnarchiver decodeBytesForKey:returnedLength:]: value for key (%@) is not bytes", k];
    return NULL;
  }
  if (n) *n = d.length;
  return d.bytes;  // the archive keeps them
}

- (id)_apxNextValue { return _error ? nil : _current[[NSString stringWithFormat:@"$%lu", (unsigned long)_next++]]; }
- (id)decodeObject {
  id v = [self _apxNextValue];
  return [v isKindOfClass:[__APXArchiverUID class]] ? [self _apxObjectFor:v key:@"$"] : nil;
}
- (NSData *)decodeDataObject {
  NSData *d = [self decodeObject];
  return [d isKindOfClass:[NSData class]] ? d : nil;
}
- (void)decodeValueOfObjCType:(const char *)type at:(void *)p size:(NSUInteger)size {
  NSUInteger need = strchr("{([^", *type) ? 0 : APXTypeSize(type, NULL, NULL);
  if (!need || need > size) return [self _apxFail:@"*** -[NSKeyedUnarchiver decodeValueOfObjCType:at:]: this unarchiver cannot decode (%s)", type];
  if (*type == '@') {
    *(void **)p = (void *)CFBridgingRetain([self decodeObject]);  // the caller's, as always with this method
    return;
  }
  if (strchr("#:*", *type)) {
    NSString *s = [self decodeObject];
    if (![s isKindOfClass:[NSString class]]) s = nil;
    if (*type == '#') *(Class __unsafe_unretained *)p = s ? NSClassFromString(s) : Nil;
    else if (*type == ':') *(SEL *)p = s ? NSSelectorFromString(s) : NULL;
    else *(char **)p = s ? strdup(s.UTF8String) : NULL;
    return;
  }
  NSNumber *n = [self _apxNextValue];
  if (![n isKindOfClass:[NSNumber class]]) n = @0;
  long long i = n.longLongValue;
  double d = n.doubleValue;
  float f = (float)d;
  if (*type == 'd') memcpy(p, &d, 8);
  else if (*type == 'f') memcpy(p, &f, 4);
  else memcpy(p, &i, need);  // little-endian
}
- (void)finishDecoding {
  if ([_delegate respondsToSelector:@selector(unarchiverWillFinish:)]) [_delegate unarchiverWillFinish:self];
  if ([_delegate respondsToSelector:@selector(unarchiverDidFinish:)]) [_delegate unarchiverDidFinish:self];
}
@end
