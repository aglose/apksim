// Key-value coding: accessors, instance variables, key paths, collection operators, collection proxies. APX_NO_ARC
#import "KVO_Private.h"
#include <objc/message.h>
#include <pthread.h>

NSExceptionName const NSUndefinedKeyException = @"NSUnknownKeyException";
NSKeyValueOperator const NSAverageKeyValueOperator = @"avg", NSCountKeyValueOperator = @"count",
                         NSDistinctUnionOfArraysKeyValueOperator = @"distinctUnionOfArrays",
                         NSDistinctUnionOfObjectsKeyValueOperator = @"distinctUnionOfObjects",
                         NSDistinctUnionOfSetsKeyValueOperator = @"distinctUnionOfSets",
                         NSMaximumKeyValueOperator = @"max", NSMinimumKeyValueOperator = @"min",
                         NSSumKeyValueOperator = @"sum", NSUnionOfArraysKeyValueOperator = @"unionOfArrays",
                         NSUnionOfObjectsKeyValueOperator = @"unionOfObjects",
                         NSUnionOfSetsKeyValueOperator = @"unionOfSets";

// ---- How a class gives and takes a key, looked up once ----
enum { NONE, METHOD, IVAR, INDEXED, MEMBERS };
typedef struct Access {
  struct Access *next;
  Class cls;
  NSString *key;
  int kind;
  SEL sel;
  Ivar ivar;
  const char *type;
} Access;
enum { BUCKETS = 1024 };
static Access *getters[BUCKETS], *setters[BUCKETS];
static pthread_mutex_t lock = {.__sig = 0x32AAABA7};

static const char *plain_type(const char *t) { while (*t && strchr("rnNoORVA", *t)) t++; return t; }
// The first type of t as @encode writes it, without a method's other types and an instance variable's names, "{CGPoint=\"x\"d\"y\"d}":
// it becomes the objCType of the NSValue, which Swift compares. Malloc'd; kept with the entry.
static const char *one_type(const char *t) {
  char *out = strdup(plain_type(t)), *to = out;
  int depth = 0;
  for (const char *p = out; *p; p++) {
    if (*p == '"') { if (!(p = strchr(p + 1, '"'))) break; continue; }
    *to++ = *p;
    if (strchr("{([", *p)) depth++;
    else if (strchr("})]", *p)) depth--;
    if (!depth && !strchr("^rnNoORVAj", *p)) break;
  }
  *to = 0;
  return out;
}
static SEL selector(const char *before, const char *key, BOOL capital, const char *after) {
  char name[512];
  if (snprintf(name, sizeof name, "%s%s%s", before, key, after) >= (int)sizeof name) return NULL;
  size_t n = strlen(before);
  if (capital && name[n] >= 'a' && name[n] <= 'z') name[n] -= 32;
  return sel_registerName(name);
}
static BOOL has(Class c, SEL s) { return s && class_getInstanceMethod(c, s) != NULL; }
static Ivar ivar_for(Class c, const char *key) {
  if (![c accessInstanceVariablesDirectly]) return NULL;
  static const struct { const char *before; BOOL capital; } forms[] = {{"_", NO}, {"_is", YES}, {"", NO}, {"is", YES}};
  for (int i = 0; i < 4; i++) {
    SEL name = selector(forms[i].before, key, forms[i].capital, "");
    Ivar v = name ? class_getInstanceVariable(c, sel_getName(name)) : NULL;
    if (v) return v;
  }
  return NULL;
}
static void find_getter(Access *a, const char *key) {
  SEL names[] = {selector("get", key, YES, ""), sel_registerName(key), selector("is", key, YES, ""),
                 selector("_get", key, YES, ""), selector("_", key, NO, "")};
  for (int i = 0; i < 5; i++) {
    Method m = names[i] ? class_getInstanceMethod(a->cls, names[i]) : NULL;
    if (!m || method_getNumberOfArguments(m) != 2) continue;
    const char *t = plain_type(method_getTypeEncoding(m));
    if (*t == 'v') continue;
    a->kind = METHOD;
    a->sel = names[i];
    a->type = one_type(t);
    return;
  }
  SEL count = selector("countOf", key, YES, "");
  if (has(a->cls, count)) {
    if (has(a->cls, selector("objectIn", key, YES, "AtIndex:")) || has(a->cls, selector("", key, NO, "AtIndexes:"))) {
      a->kind = INDEXED;
      return;
    }
    if (has(a->cls, selector("enumeratorOf", key, YES, "")) && has(a->cls, selector("memberOf", key, YES, ":"))) {
      a->kind = MEMBERS;
      return;
    }
  }
  if ((a->ivar = ivar_for(a->cls, key))) { a->kind = IVAR; a->type = one_type(ivar_getTypeEncoding(a->ivar)); }
}
static void find_setter(Access *a, const char *key) {
  SEL names[] = {selector("set", key, YES, ":"), selector("_set", key, YES, ":"), selector("setIs", key, YES, ":")};
  for (int i = 0; i < 3; i++) {
    Method m = names[i] ? class_getInstanceMethod(a->cls, names[i]) : NULL;
    if (!m) continue;
    a->kind = METHOD;
    a->sel = names[i];
    a->type = plain_type(method_copyArgumentType(m, 2) ?: "@");
    return;
  }
  if ((a->ivar = ivar_for(a->cls, key))) { a->kind = IVAR; a->type = one_type(ivar_getTypeEncoding(a->ivar)); }
}
static const Access *access_to(Class c, NSString *key, BOOL set) {
  Access **slot = &(set ? setters : getters)[((uintptr_t)c >> 4 ^ [key hash]) % BUCKETS];
  pthread_mutex_lock(&lock);
  Access *a = *slot;
  while (a && !(a->cls == c && (a->key == key || [a->key isEqualToString:key]))) a = a->next;
  pthread_mutex_unlock(&lock);
  if (a) return a;
  a = calloc(1, sizeof *a);
  a->cls = c;
  a->key = [key copy];
  const char *name = [key UTF8String];
  if (name && *name) (set ? find_setter : find_getter)(a, name);
  if (a->kind == NONE) {  // may be looked for before a category or a method is added: not kept
    [a->key release];
    free(a);
    return NULL;
  }
  pthread_mutex_lock(&lock);
  a->next = *slot;
  *slot = a;
  pthread_mutex_unlock(&lock);
  return a;
}

// ---- Boxing ----
static id box(const void *p, const char *t) {
  switch (*t) {
    case '@': case '#': return *(id *)p;
    case 'c': return [NSNumber numberWithChar:*(char *)p];
    case 'C': return [NSNumber numberWithUnsignedChar:*(unsigned char *)p];
    case 's': return [NSNumber numberWithShort:*(short *)p];
    case 'S': return [NSNumber numberWithUnsignedShort:*(unsigned short *)p];
    case 'i': case 'l': return [NSNumber numberWithInt:*(int *)p];
    case 'I': case 'L': return [NSNumber numberWithUnsignedInt:*(unsigned *)p];
    case 'q': return [NSNumber numberWithLongLong:*(long long *)p];
    case 'Q': return [NSNumber numberWithUnsignedLongLong:*(unsigned long long *)p];
    case 'f': return [NSNumber numberWithFloat:*(float *)p];
    case 'd': return [NSNumber numberWithDouble:*(double *)p];
    case 'B': return [NSNumber numberWithBool:*(bool *)p];
    default: return [NSValue valueWithBytes:p objCType:t];
  }
}
static void unbox(id v, const char *t, void *out) {
  switch (*t) {
    case '@': case '#': *(id *)out = v; return;
    case 'c': *(char *)out = [v charValue]; return;
    case 'C': *(unsigned char *)out = [v unsignedCharValue]; return;
    case 's': *(short *)out = [v shortValue]; return;
    case 'S': *(unsigned short *)out = [v unsignedShortValue]; return;
    case 'i': case 'l': *(int *)out = [(NSNumber *)v intValue]; return;
    case 'I': case 'L': *(unsigned *)out = [v unsignedIntValue]; return;
    case 'q': *(long long *)out = [(NSNumber *)v longLongValue]; return;
    case 'Q': *(unsigned long long *)out = [(NSNumber *)v unsignedLongLongValue]; return;
    case 'f': *(float *)out = [(NSNumber *)v floatValue]; return;
    case 'd': *(double *)out = [(NSNumber *)v doubleValue]; return;
    case 'B': *(bool *)out = [(NSNumber *)v boolValue]; return;
    default: [(NSValue *)v getValue:out];
  }
}
static id get_by_method(id o, SEL sel, const char *t) {
#define CALL(type) ((type(*)(id, SEL))objc_msgSend)(o, sel)
  switch (*t) {
    case '@': case '#': return CALL(id);
    case 'c': { char v = CALL(char); return box(&v, t); }
    case 'B': { bool v = CALL(bool); return box(&v, t); }
    case 'i': case 'I': case 'l': case 'L': { int v = CALL(int); return box(&v, t); }
    case 'q': case 'Q': { long long v = CALL(long long); return box(&v, t); }
    case 'f': { float v = CALL(float); return box(&v, t); }
    case 'd': { double v = CALL(double); return box(&v, t); }
  }
  NSInvocation *inv = [NSInvocation invocationWithMethodSignature:[o methodSignatureForSelector:sel]];
  [inv setSelector:sel];
  [inv invokeWithTarget:o];
  void *v = calloc(1, MAX(APXTypeSize(t, NULL, NULL), 16));
  [inv getReturnValue:v];
  id r = box(v, t);
  free(v);
  return r;
}
// Calls a setter; imp NULL: whatever the object's class has.
static void set_by_method(id o, SEL sel, IMP imp, const char *t, id value) {
  if (!imp) imp = (IMP)objc_msgSend;
#define SEND(type) { type v; unbox(value, t, &v); ((void (*)(id, SEL, type))imp)(o, sel, v); return; }
  switch (*t) {
    case '@': case '#': SEND(id)
    case 'c': SEND(char)
    case 'B': SEND(bool)
    case 'i': case 'I': case 'l': case 'L': SEND(int)
    case 'q': case 'Q': SEND(long long)
    case 'f': SEND(float)
    case 'd': SEND(double)
  }
  NSInvocation *inv = [NSInvocation invocationWithMethodSignature:[o methodSignatureForSelector:sel]];
  void *v = calloc(1, MAX(APXTypeSize(t, NULL, NULL), 16));
  unbox(value, t, v);
  [inv setSelector:sel];
  [inv setArgument:v atIndex:2];
  [inv invokeWithTarget:o];
  free(v);
}

// ---- Proxies ----
@interface NSKeyValueArray : NSArray {  // countOf<Key> and objectIn<Key>AtIndex:
  @package
  id _target;
  SEL _count, _at, _some;
}
@end
@implementation NSKeyValueArray
- (void)dealloc { [_target release]; [super dealloc]; }
- (NSUInteger)count { return ((NSUInteger(*)(id, SEL))objc_msgSend)(_target, _count); }
- (id)objectAtIndex:(NSUInteger)i {
  if (_at) return ((id(*)(id, SEL, NSUInteger))objc_msgSend)(_target, _at, i);
  return [((NSArray * (*)(id, SEL, id)) objc_msgSend)(_target, _some, [NSIndexSet indexSetWithIndex:i]) firstObject];
}
@end
@interface NSKeyValueSet : NSSet {  // countOf<Key>, enumeratorOf<Key>, memberOf<Key>:
  @package
  id _target;
  SEL _count, _enumerator, _member;
}
@end
@implementation NSKeyValueSet
- (void)dealloc { [_target release]; [super dealloc]; }
- (NSUInteger)count { return ((NSUInteger(*)(id, SEL))objc_msgSend)(_target, _count); }
- (NSEnumerator *)objectEnumerator { return ((id(*)(id, SEL))objc_msgSend)(_target, _enumerator); }
- (id)member:(id)o { return ((id(*)(id, SEL, id))objc_msgSend)(_target, _member, o); }
@end

// What -mutableArrayValueForKey: returns. It changes the property through its indexed accessors when it has them, else
// by setting a changed copy; both read it through the getter, which may show something else than is kept. Without a
// setter it reads and changes the object in the instance variable. Observers hear which indexes changed.
@interface NSKeyValueMutableArray : NSMutableArray {
  @package
  id _target;
  NSString *_key;
  Class _kind;  // NSMutableArray, or NSMutableOrderedSet: this is then the order of an NSKeyValueMutableOrderedSet
  SEL _insert, _remove, _replace;
}
@end
// The collection in the instance variable of a key that has no setter, if it can be changed in place.
static id variable(id target, NSString *key, Class kind) {
  const Access *a = access_to([target class], key, YES);
  id v = a && a->kind == IVAR && *a->type == '@' ? object_getIvar(target, a->ivar) : nil;
  return [v isKindOfClass:kind] ? v : nil;
}
static void set_quietly(id target, NSString *key, id value) {  // by the class's own setter, past the observing one
  const Access *a = access_to([target class], key, YES);
  if (!a) [target setValue:value forUndefinedKey:key];
  else if (a->kind == METHOD)
    set_by_method(target, a->sel, class_getMethodImplementation([target class], a -> sel), a->type, value);
  else object_setIvarWithStrongDefault(target, a->ivar, value);
}
@implementation NSKeyValueMutableArray
- (void)dealloc { [_target release]; [_key release]; [super dealloc]; }
- (NSArray *)now { return (_insert ? nil : variable(_target, _key, _kind)) ?: [_target valueForKey:_key]; }
- (NSUInteger)count { return [[self now] count]; }
- (id)objectAtIndex:(NSUInteger)i { return [[self now] objectAtIndex:i]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  return [[self now] countByEnumeratingWithState:s objects:b count:n];
}
- (IMP)_apxOwn:(SEL)sel { return class_getMethodImplementation([_target class], sel); }
- (void)_apxChange:(NSKeyValueChange)kind
                at:(NSUInteger)i
                by:(void (^)(NSMutableArray *))edit
            direct:(SEL)sel
            object:(id)o {
  NSIndexSet *set = [NSIndexSet indexSetWithIndex:i];
  BOOL tell = [[_target class] automaticallyNotifiesObserversForKey:_key];
  if (tell) [_target willChange:kind valuesAtIndexes:set forKey:_key];
  if (sel && kind == NSKeyValueChangeInsertion)
    ((void (*)(id, SEL, id, NSUInteger))[self _apxOwn:sel])(_target, sel, o, i);
  else if (sel && kind == NSKeyValueChangeRemoval) ((void (*)(id, SEL, NSUInteger))[self _apxOwn:sel])(_target, sel, i);
  else if (sel) ((void (*)(id, SEL, NSUInteger, id))[self _apxOwn:sel])(_target, sel, i, o);
  else {
    id own = variable(_target, _key, _kind), copy = own ? nil : [[[self now] mutableCopy] autorelease];
    if (!own && !copy) copy = [[[_kind alloc] init] autorelease];
    edit(own ?: copy);
    if (!own) set_quietly(_target, _key, copy);
  }
  if (tell) [_target didChange:kind valuesAtIndexes:set forKey:_key];
}
- (void)insertObject:(id)o atIndex:(NSUInteger)i {
  [self _apxChange:NSKeyValueChangeInsertion at:i by:^(NSMutableArray *a) { [a insertObject:o atIndex:i]; }
            direct:_insert
            object:o];
}
- (void)removeObjectAtIndex:(NSUInteger)i {
  [self _apxChange:NSKeyValueChangeRemoval at:i by:^(NSMutableArray *a) { [a removeObjectAtIndex:i]; } direct:_remove
            object:nil];
}
- (void)replaceObjectAtIndex:(NSUInteger)i withObject:(id)o {
  if (_insert && !_replace) {  // the accessor for it is optional
    [[o retain] autorelease];
    [self removeObjectAtIndex:i];
    [self insertObject:o atIndex:i];
    return;
  }
  [self _apxChange:NSKeyValueChangeReplacement at:i by:^(NSMutableArray *a) { [a replaceObjectAtIndex:i withObject:o]; }
            direct:_replace
            object:o];
}
@end
@interface NSKeyValueMutableSet : NSMutableSet {
  @package
  id _target;
  NSString *_key;
  SEL _add, _remove;
}
@end
@implementation NSKeyValueMutableSet
- (void)dealloc { [_target release]; [_key release]; [super dealloc]; }
- (NSSet *)now { return (_add ? nil : variable(_target, _key, [NSMutableSet class])) ?: [_target valueForKey:_key]; }
- (NSUInteger)count { return [[self now] count]; }
- (id)member:(id)o { return [[self now] member:o]; }
- (NSEnumerator *)objectEnumerator { return [[self now] objectEnumerator]; }
- (void)_apxChange:(NSKeyValueSetMutationKind)kind object:(id)o direct:(SEL)sel {
  NSSet *objects = [NSSet setWithObject:o];
  BOOL tell = [[_target class] automaticallyNotifiesObserversForKey:_key];
  if (tell) [_target willChangeValueForKey:_key withSetMutation:kind usingObjects:objects];
  if (sel) ((void (*)(id, SEL, id))class_getMethodImplementation([_target class], sel))(_target, sel, o);
  else {
    NSMutableSet *own = variable(_target, _key, [NSMutableSet class]);
    NSMutableSet *set = own ?: [NSMutableSet setWithSet:[self now] ?: [NSSet set]];
    if (kind == NSKeyValueUnionSetMutation) [set addObject:o];
    else [set removeObject:o];
    if (!own) set_quietly(_target, _key, set);
  }
  if (tell) [_target didChangeValueForKey:_key withSetMutation:kind usingObjects:objects];
}
- (void)addObject:(id)o { [self _apxChange:NSKeyValueUnionSetMutation object:o direct:_add]; }
- (void)removeObject:(id)o { [self _apxChange:NSKeyValueMinusSetMutation object:o direct:_remove]; }
@end
// An ordered set keeps an array and a set of its members. Here the array is a proxy, which makes the changes, and the
// set only says what the property has.
@interface _APXKeyedMembers : NSMutableSet {
  @package
  NSKeyValueMutableArray *_order;
}
@end
@implementation _APXKeyedMembers
- (void)dealloc { [_order release]; [super dealloc]; }
- (NSUInteger)count { return [_order count]; }
- (id)member:(id)o {
  NSUInteger i = o ? [[_order now] indexOfObject:o] : NSNotFound;
  return i == NSNotFound ? nil : [_order objectAtIndex:i];
}
- (NSEnumerator *)objectEnumerator { return [_order objectEnumerator]; }
- (void)addObject:(id)o {}
- (void)removeObject:(id)o {}
@end
@interface NSKeyValueMutableOrderedSet : NSMutableOrderedSet
@end
@implementation NSKeyValueMutableOrderedSet
- (id)_initApxWithOrder:(NSKeyValueMutableArray *)order {
  if (!(self = [super init])) return nil;
  _APXKeyedMembers *members = [[_APXKeyedMembers alloc] init];
  members->_order = [order retain];
  [self _apxKeepOrder:order members:members];
  [members release];
  return self;
}
// Nothing may be there twice, not even for a moment, so objects move by leaving first.
- (void)exchangeObjectAtIndex:(NSUInteger)i withObjectAtIndex:(NSUInteger)j {
  if (i == j) return;
  NSUInteger low = MIN(i, j), high = MAX(i, j);
  id a = [[[self objectAtIndex:low] retain] autorelease], b = [[[self objectAtIndex:high] retain] autorelease];
  [self removeObjectAtIndex:high];
  [self removeObjectAtIndex:low];
  [self insertObject:b atIndex:low];
  [self insertObject:a atIndex:high];
}
- (void)sortUsingComparator:(NSComparator NS_NOESCAPE)c {
  NSUInteger to = 0;
  for (id o in [self sortedArrayUsingComparator:c]) {
    NSUInteger from = [self indexOfObject:o];
    if (from != to) {
      [self removeObjectAtIndex:from];
      [self insertObject:o atIndex:to];
    }
    to++;
  }
}
@end

static id collection_proxy(id o, const Access *a) {
  const char *key = [a->key UTF8String];
  if (a->kind == INDEXED) {
    NSKeyValueArray *p = [[[NSKeyValueArray alloc] init] autorelease];
    p->_target = [o retain];
    p->_count = selector("countOf", key, YES, "");
    SEL at = selector("objectIn", key, YES, "AtIndex:");
    if (has(a->cls, at)) p->_at = at;
    else p->_some = selector("", key, NO, "AtIndexes:");
    return p;
  }
  NSKeyValueSet *s = [[[NSKeyValueSet alloc] init] autorelease];
  s->_target = [o retain];
  s->_count = selector("countOf", key, YES, "");
  s->_enumerator = selector("enumeratorOf", key, YES, "");
  s->_member = selector("memberOf", key, YES, ":");
  return s;
}

static void __attribute__((noreturn)) undefined(id self, NSString *key, const char *method) {
  NSString *why =
      [NSString stringWithFormat:@"[<%@ %p> %s]: this class is not key value coding-compliant for the key %@.",
                                 NSStringFromClass([self class]), self, method, key];
  NSDictionary *info = @{@"NSTargetObjectUserInfoKey" : self, @"NSUnknownUserInfoKey" : key ?: @""};
  @throw [NSException exceptionWithName:NSUndefinedKeyException reason:why userInfo:info];
}

@implementation NSObject (NSKeyValueCoding)
+ (BOOL)accessInstanceVariablesDirectly { return YES; }
- (id)valueForKey:(NSString *)key {
  const Access *a = key ? access_to(object_getClass(self), key, NO) : NULL;
  if (!a) return [self valueForUndefinedKey:key];
  if (a->kind == METHOD) return get_by_method(self, a->sel, a->type);
  if (a->kind == IVAR && *a->type == '@') return [[object_getIvar(self, a->ivar) retain] autorelease];
  if (a->kind == IVAR) return box((char *)self + ivar_getOffset(a->ivar), a->type);
  return collection_proxy(self, a);
}
- (void)setValue:(id)value forKey:(NSString *)key {
  const Access *a = key ? access_to(object_getClass(self), key, YES) : NULL;
  if (!a) { [self setValue:value forUndefinedKey:key]; return; }
  if (!value && *a->type != '@' && *a->type != '#') { [self setNilValueForKey:key]; return; }
  if (a->kind == METHOD) { set_by_method(self, a->sel, NULL, a->type, value); return; }
  BOOL tell = APXIsObserved(self) && [[self class] automaticallyNotifiesObserversForKey:key];
  if (tell) [self willChangeValueForKey:key];
  void *p = (char *)self + ivar_getOffset(a->ivar);
  if (*a->type == '@') object_setIvarWithStrongDefault(self, a->ivar, value);  // a weak one, such as an outlet, stays weak
  else unbox(value, a->type, p);
  if (tell) [self didChangeValueForKey:key];
}
- (BOOL)validateValue:(inout id *)value forKey:(NSString *)key error:(out NSError **)error {
  SEL sel = selector("validate", [key UTF8String], YES, ":error:");
  if (!has(object_getClass(self), sel)) return YES;
  return ((BOOL(*)(id, SEL, id *, NSError **))objc_msgSend)(self, sel, value, error);
}
static NSKeyValueMutableArray *array_proxy(id o, NSString *key, Class kind) {
  NSKeyValueMutableArray *p = [[[NSKeyValueMutableArray alloc] init] autorelease];
  const char *k = [key UTF8String];
  Class c = object_getClass(o);
  p->_target = [o retain];
  p->_key = [key copy];
  p->_kind = kind;
  SEL insert = selector("insertObject:in", k, YES, "AtIndex:"),
      remove = selector("removeObjectFrom", k, YES, "AtIndex:");
  SEL replace = selector("replaceObjectIn", k, YES, "AtIndex:withObject:");
  if (has(c, insert) && has(c, remove)) {
    p->_insert = insert;
    p->_remove = remove;
    if (has(c, replace)) p->_replace = replace;
  }
  return p;
}
- (NSMutableArray *)mutableArrayValueForKey:(NSString *)key {
  return array_proxy(self, key, [NSMutableArray class]);
}
- (NSMutableSet *)mutableSetValueForKey:(NSString *)key {
  NSKeyValueMutableSet *p = [[[NSKeyValueMutableSet alloc] init] autorelease];
  const char *k = [key UTF8String];
  Class c = object_getClass(self);
  p->_target = [self retain];
  p->_key = [key copy];
  SEL add = selector("add", k, YES, "Object:"), remove = selector("remove", k, YES, "Object:");
  if (has(c, add) && has(c, remove)) { p->_add = add; p->_remove = remove; }
  return p;
}
- (NSMutableOrderedSet *)mutableOrderedSetValueForKey:(NSString *)key {
  NSKeyValueMutableArray *order = array_proxy(self, key, [NSMutableOrderedSet class]);
  return [[[NSKeyValueMutableOrderedSet alloc] _initApxWithOrder:order] autorelease];
}
static BOOL split(NSString *path, NSString **first, NSString **rest) {
  NSRange dot = [path rangeOfString:@"." options:NSLiteralSearch];
  if (!dot.length) return NO;
  *first = [path substringToIndex:dot.location];
  *rest = [path substringFromIndex:dot.location + 1];
  return YES;
}
- (id)valueForKeyPath:(NSString *)path {
  NSString *first, *rest;
  return split(path, &first, &rest) ? [[self valueForKey:first] valueForKeyPath:rest] : [self valueForKey:path];
}
- (void)setValue:(id)value forKeyPath:(NSString *)path {
  NSString *first, *rest;
  if (split(path, &first, &rest)) [[self valueForKey:first] setValue:value forKeyPath:rest];
  else [self setValue:value forKey:path];
}
- (BOOL)validateValue:(inout id *)value forKeyPath:(NSString *)path error:(out NSError **)error {
  NSString *first, *rest;
  return split(path, &first, &rest) ? [[self valueForKey:first] validateValue:value forKeyPath:rest error:error]
                                    : [self validateValue:value forKey:path error:error];
}
- (NSMutableArray *)mutableArrayValueForKeyPath:(NSString *)path {
  NSString *first, *rest;
  return split(path, &first, &rest) ? [[self valueForKey:first] mutableArrayValueForKeyPath:rest]
                                    : [self mutableArrayValueForKey:path];
}
- (NSMutableSet *)mutableSetValueForKeyPath:(NSString *)path {
  NSString *first, *rest;
  return split(path, &first, &rest) ? [[self valueForKey:first] mutableSetValueForKeyPath:rest]
                                    : [self mutableSetValueForKey:path];
}
- (NSMutableOrderedSet *)mutableOrderedSetValueForKeyPath:(NSString *)path {
  NSString *first, *rest;
  return split(path, &first, &rest) ? [[self valueForKey:first] mutableOrderedSetValueForKeyPath:rest]
                                    : [self mutableOrderedSetValueForKey:path];
}
- (id)valueForUndefinedKey:(NSString *)key { undefined(self, key, "valueForUndefinedKey:"); }
- (void)setValue:(id)value forUndefinedKey:(NSString *)key { undefined(self, key, "setValue:forUndefinedKey:"); }
- (void)setNilValueForKey:(NSString *)key {
  APXRaise(NSInvalidArgumentException, @"[<%@ %p> setNilValueForKey]: could not set nil as the value for the key %@.",
           NSStringFromClass([self class]), self, key);
}
- (NSDictionary *)dictionaryWithValuesForKeys:(NSArray *)keys {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (NSString *k in keys) [d setObject:[self valueForKey:k] ?: [NSNull null] forKey:k];
  return d;
}
- (void)setValuesForKeysWithDictionary:(NSDictionary *)d {
  for (NSString *k in d) {
    id v = [d objectForKey:k];
    [self setValue:v == [NSNull null] ? nil : v forKey:k];
  }
}
@end

// ---- Collections: a key goes to each element, "@name" is an operator on all ----
static double number_of(id v) { return v && v != [NSNull null] ? [(NSNumber *)v doubleValue] : 0; }
static id operate(id self, NSString *op, NSString *path) {
  if ([op isEqualToString:@"@count"]) return @([(NSArray *)self count]);
  NSMutableArray *values = [NSMutableArray array];
  for (id o in self) {
    id v = path ? [o valueForKeyPath:path] : o;
    if (v && v != [NSNull null]) [values addObject:v];
  }
  if ([op isEqualToString:@"@sum"] || [op isEqualToString:@"@avg"]) {
    BOOL avg = [op isEqualToString:@"@avg"], whole = YES;
    double sum = 0;
    long long exact = 0;
    for (id v in values) {
      sum += number_of(v);
      if (![v isKindOfClass:[NSNumber class]] || APXNumberValue(v, NULL, NULL, NULL) != 'q') whole = NO;
      else exact += [(NSNumber *)v longLongValue];
    }
    if (avg) return @([(NSArray *)self count] ? sum / (double)[(NSArray *)self count] : 0);
    return whole ? @(exact) : @(sum);
  }
  if ([op isEqualToString:@"@max"] || [op isEqualToString:@"@min"]) {
    id best = nil;
    NSComparisonResult wanted = [op isEqualToString:@"@max"] ? NSOrderedAscending : NSOrderedDescending;
    for (id v in values) if (!best || [(NSNumber *)best compare:v] == wanted) best = v;
    return best;
  }
  if ([op isEqualToString:@"@unionOfObjects"]) return values;
  if ([op isEqualToString:@"@distinctUnionOfObjects"]) return [[NSOrderedSet orderedSetWithArray:values] array];
  NSMutableArray *all = [NSMutableArray array];
  if ([op isEqualToString:@"@unionOfArrays"] || [op isEqualToString:@"@distinctUnionOfArrays"] ||
      [op isEqualToString:@"@unionOfSets"] || [op isEqualToString:@"@distinctUnionOfSets"]) {
    for (id inner in self) {
      id v = path ? [inner valueForKeyPath:path] : inner;
      for (id o in v) if (o != [NSNull null]) [all addObject:o];
    }
    if ([op hasSuffix:@"Sets"]) return [NSSet setWithArray:all];
    return [op hasPrefix:@"@distinct"] ? [[NSOrderedSet orderedSetWithArray:all] array] : all;
  }
  APXRaise(NSInvalidArgumentException, @"[<%@ %p> valueForKeyPath:]: this class does not implement the %@ operation.",
           NSStringFromClass([self class]), self, [op substringFromIndex:1]);
}
static id collection_path(id self, NSString *path) {
  if (![path hasPrefix:@"@"]) return nil;
  NSString *op = path, *rest = nil;
  split(path, &op, &rest);
  id v = operate(self, op, [op isEqualToString:@"@count"] ? nil : rest);
  return [op isEqualToString:@"@count"] && rest ? [v valueForKeyPath:rest] : v;
}
@implementation NSArray (NSKeyValueCoding)
- (id)valueForKey:(NSString *)key {
  if ([key hasPrefix:@"@"])
    return [key isEqualToString:@"@count"] ? @([self count]) : [super valueForKey:[key substringFromIndex:1]];
  NSMutableArray *a = [NSMutableArray arrayWithCapacity:[self count]];
  for (id o in self) [a addObject:[o valueForKey:key] ?: [NSNull null]];
  return [[a copy] autorelease];
}
- (id)valueForKeyPath:(NSString *)path {
  return [path hasPrefix:@"@"] ? collection_path(self, path) : [super valueForKeyPath:path];
}
- (void)setValue:(id)value forKey:(NSString *)key { for (id o in self) [o setValue:value forKey:key]; }
@end
@implementation NSSet (NSKeyValueCoding)
- (id)valueForKey:(NSString *)key {
  if ([key hasPrefix:@"@"])
    return [key isEqualToString:@"@count"] ? @([self count]) : [super valueForKey:[key substringFromIndex:1]];
  NSMutableSet *s = [NSMutableSet set];
  for (id o in self) { id v = [o valueForKey:key]; if (v) [s addObject:v]; }
  return s;
}
- (id)valueForKeyPath:(NSString *)path {
  return [path hasPrefix:@"@"] ? collection_path(self, path) : [super valueForKeyPath:path];
}
- (void)setValue:(id)value forKey:(NSString *)key { for (id o in self) [o setValue:value forKey:key]; }
@end
@implementation NSOrderedSet (NSKeyValueCoding)
- (id)valueForKey:(NSString *)key {
  if ([key isEqualToString:@"@count"]) return @([self count]);
  NSMutableOrderedSet *s = [NSMutableOrderedSet orderedSet];
  for (id o in self) [s addObject:[o valueForKey:key] ?: [NSNull null]];
  return s;
}
- (id)valueForKeyPath:(NSString *)path {
  return [path hasPrefix:@"@"] ? collection_path(self, path) : [super valueForKeyPath:path];
}
- (void)setValue:(id)value forKey:(NSString *)key { for (id o in self) [o setValue:value forKey:key]; }
@end
@implementation NSDictionary (NSKeyValueCoding)
- (id)valueForKey:(NSString *)key {
  return [key hasPrefix:@"@"] ? [super valueForKey:[key substringFromIndex:1]] : [self objectForKey:key];
}
@end
@implementation NSMutableDictionary (NSKeyValueCoding)
- (void)setValue:(id)value forKey:(NSString *)key {
  if (value) [self setObject:value forKey:key];
  else [self removeObjectForKey:key];
}
@end
