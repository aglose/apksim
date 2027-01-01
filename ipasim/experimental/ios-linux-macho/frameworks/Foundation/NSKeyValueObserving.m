// Key-value observing. An observed object gets a subclass made for it ("NSKVONotifying_X"), whose setters tell of
// changes. APX_NO_ARC
#import "KVO_Private.h"
#include <objc/message.h>
#include <pthread.h>

NSKeyValueChangeKey const NSKeyValueChangeKindKey = @"kind", NSKeyValueChangeNewKey = @"new",
                          NSKeyValueChangeOldKey = @"old", NSKeyValueChangeIndexesKey = @"indexes",
                          NSKeyValueChangeNotificationIsPriorKey = @"notificationIsPrior";

// One -addObserver:...: an observer of a path from an object. It has a node on every object along the path, and on what
// the keys of the path depend on; a change at any node is a change of the whole.
@interface _APXObservance : NSObject {
  @package
  id _object;    // the start of the path; not retained
  id _observer;  // not retained, as on iOS
  NSString *_path;
  NSKeyValueObservingOptions _options;
  void *_context;
  NSMutableArray *_nodes;
  BOOL _gone, _moves;  // moves: nodes sit on other objects, which a change may replace
}
@end
@interface _APXObservedKey : NSObject {
  @package
  id _object;  // not retained; nil once it is gone
  NSString *_key;
  _APXObservance *_whole;  // not retained
}
@end
@interface NSKeyValueObservationInfo : NSObject {  // hangs on the observed object
  @package
  id _object;
  NSMutableArray *_keys;    // nodes on this object
  NSMutableArray *_starts;  // observances that start here; retained
}
@end
@implementation _APXObservance
- (void)dealloc { [_path release]; [_nodes release]; [super dealloc]; }
@end
@implementation _APXObservedKey
- (void)dealloc { [_key release]; [super dealloc]; }
@end

static pthread_mutex_t lock;
static pthread_once_t made = {.__sig = 0x30B1BCBA};
static void make_lock(void) {
  pthread_mutexattr_t recursive;
  pthread_mutexattr_init(&recursive);
  pthread_mutexattr_settype(&recursive, 2);
  pthread_mutex_init(&lock, &recursive);
}
#define LOCK (pthread_once(&made, make_lock), pthread_mutex_lock(&lock))
#define UNLOCK pthread_mutex_unlock(&lock)
static const char info_key;

static BOOL notifying(Class c) { return !strncmp(class_getName(c), "NSKVONotifying_", 15); }
BOOL APXIsObserved(id o) { return o && notifying(object_getClass(o)); }
// Not retained: no autorelease pool may keep it, as it goes with its object and tells the observances that they are over.
// With the lock held it stays usable, since its -dealloc waits for that.
static NSKeyValueObservationInfo *info_of(id o) {
  return APXIsObserved(o) ? objc_getAssociatedObject(o, &info_key) : nil;
}

static void detach(_APXObservance *w) {
  for (_APXObservedKey *n in w->_nodes) {
    if (!n->_object) continue;
    NSKeyValueObservationInfo *info = info_of(n->_object);
    [info->_keys removeObjectIdenticalTo:n];
    if (info && ![info->_keys count] && ![info->_starts count] && n->_object != w->_object) {
      object_setClass(n->_object, class_getSuperclass(object_getClass(n->_object)));
      objc_setAssociatedObject(n->_object, &info_key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    n->_object = nil;
  }
  [w->_nodes removeAllObjects];
}
@implementation NSKeyValueObservationInfo
- (void)dealloc {  // the object is going, observed or not
  LOCK;
  for (_APXObservedKey *n in _keys) n->_object = nil;
  for (_APXObservance *w in _starts) { w->_gone = YES; detach(w); }
  UNLOCK;
  [_keys release];
  [_starts release];
  [super dealloc];
}
@end

// ---- The subclass ----
// The class that the object has for the app: below the made one. It is asked for while the object is in use, and by then
// the last observer may have gone, with a notice or on another thread, and the made class with it. Self's class may be
// a further subclass (never on iOS either).
static Class original_class(id self) {
  Class now = object_getClass(self), c = now;
  while (c && !notifying(c)) c = class_getSuperclass(c);
  return c ? class_getSuperclass(c) : now;
}
static Class original(id self, SEL cmd) { return original_class(self); }
static BOOL is_notifying(id self, SEL cmd) { return YES; }
static IMP own(id self, SEL sel) { return class_getMethodImplementation(original_class(self), sel); }
#define TELLING(type) \
  imp_implementationWithBlock(^(id self, type v) { \
    [self willChangeValueForKey:key]; \
    ((void (*)(id, SEL, type))own(self, sel))(self, sel, v); \
    [self didChangeValueForKey:key]; \
  })
typedef struct { float v[1]; } F1;
typedef struct { float v[2]; } F2;
typedef struct { float v[3]; } F3;
typedef struct { float v[4]; } F4;
typedef struct { double v[1]; } D1;
typedef struct { double v[2]; } D2;
typedef struct { double v[3]; } D3;
typedef struct { double v[4]; } D4;
typedef struct { uint64_t v[2]; } Words;
static IMP telling_setter(const char *t, SEL sel, NSString *key) {  // NULL: not for this type
  while (*t && strchr("rnNoORVA", *t)) t++;
  NSUInteger size = APXTypeSize(t, NULL, NULL);
  switch (*t) {
    case '@': case '#': case '^': case '*': case ':': return TELLING(id);
    case 'c': return TELLING(signed char);
    case 'C': return TELLING(unsigned char);
    case 'B': return TELLING(bool);
    case 's': return TELLING(short);
    case 'S': return TELLING(unsigned short);
    case 'i': case 'l': case 'I': case 'L': return TELLING(int);
    case 'q': case 'Q': return TELLING(long long);
    case 'f': return TELLING(float);
    case 'd': return TELLING(double);
  }
  // Structures, as arm64 passes them: by where they travel, whatever they are called. A union may be floats as well as
  // integers, which its registers depend on.
  if (*t != '{' || !size || strchr(t, '(')) return NULL;
  int each, registers = APXFloatRegisters(t, &each);
  switch (registers * 10 + each) {
    case 14: return TELLING(F1);
    case 24: return TELLING(F2);
    case 34: return TELLING(F3);
    case 44: return TELLING(F4);
    case 18: return TELLING(D1);
    case 28: return TELLING(D2);
    case 38: return TELLING(D3);
    case 48: return TELLING(D4);
  }
  if (size <= 8) return TELLING(long long);
  if (size <= 16) return TELLING(Words);
  return TELLING(void *);  // the address of the caller's copy
}
static void override(Class c, SEL sel, id block) {
  Method m = class_getInstanceMethod(class_getSuperclass(c), sel);
  if (m) class_addMethod(c, sel, imp_implementationWithBlock(block), method_getTypeEncoding(m));
}
static void watch_accessors(Class c, NSString *key) {
  NSString *cap = [[[key substringToIndex:1] uppercaseString] stringByAppendingString:[key substringFromIndex:1]];
  for (NSString *before in @[@"set", @"_set"]) {
    SEL sel = NSSelectorFromString([NSString stringWithFormat:@"%@%@:", before, cap]);
    Method m = class_getInstanceMethod(class_getSuperclass(c), sel);
    if (!m) continue;
    char *type = method_copyArgumentType(m, 2);
    IMP imp = telling_setter(type, sel, key);
    if (imp) class_addMethod(c, sel, imp, method_getTypeEncoding(m));
    else APXGap([class_getSuperclass(c) class], sel, "observing a property of this type");
    free(type);
    break;
  }
#define NAME(format) NSSelectorFromString([NSString stringWithFormat:format, cap])
  SEL insert = NAME(@"insertObject:in%@AtIndex:"), remove = NAME(@"removeObjectFrom%@AtIndex:");
  SEL replace = NAME(@"replaceObjectIn%@AtIndex:withObject:"), many = NAME(@"insert%@:atIndexes:"),
      less = NAME(@"remove%@AtIndexes:");
  SEL add = NAME(@"add%@Object:"), drop = NAME(@"remove%@Object:");
#define INDEXED(kind, set, call) \
  NSIndexSet *at = set; \
  [self willChange:kind valuesAtIndexes:at forKey:key]; \
  call; \
  [self didChange:kind valuesAtIndexes:at forKey:key]
  override(c, insert, ^(id self, id o, NSUInteger i) {
    INDEXED(NSKeyValueChangeInsertion, [NSIndexSet indexSetWithIndex:i],
            ((void (*)(id, SEL, id, NSUInteger))own(self, insert))(self, insert, o, i));
  });
  override(c, remove, ^(id self, NSUInteger i) {
    INDEXED(NSKeyValueChangeRemoval, [NSIndexSet indexSetWithIndex:i],
            ((void (*)(id, SEL, NSUInteger))own(self, remove))(self, remove, i));
  });
  override(c, replace, ^(id self, NSUInteger i, id o) {
    INDEXED(NSKeyValueChangeReplacement, [NSIndexSet indexSetWithIndex:i],
            ((void (*)(id, SEL, NSUInteger, id))own(self, replace))(self, replace, i, o));
  });
  override(c, many, ^(id self, id o, NSIndexSet *set) {
    INDEXED(NSKeyValueChangeInsertion, set, ((void (*)(id, SEL, id, id))own(self, many))(self, many, o, set));
  });
  override(c, less, ^(id self, NSIndexSet *set) {
    INDEXED(NSKeyValueChangeRemoval, set, ((void (*)(id, SEL, id))own(self, less))(self, less, set));
  });
  override(c, add, ^(id self, id o) {
    NSSet *s = [NSSet setWithObject:o];
    [self willChangeValueForKey:key withSetMutation:NSKeyValueUnionSetMutation usingObjects:s];
    ((void (*)(id, SEL, id))own(self, add))(self, add, o);
    [self didChangeValueForKey:key withSetMutation:NSKeyValueUnionSetMutation usingObjects:s];
  });
  override(c, drop, ^(id self, id o) {
    NSSet *s = [NSSet setWithObject:o];
    [self willChangeValueForKey:key withSetMutation:NSKeyValueMinusSetMutation usingObjects:s];
    ((void (*)(id, SEL, id))own(self, drop))(self, drop, o);
    [self didChangeValueForKey:key withSetMutation:NSKeyValueMinusSetMutation usingObjects:s];
  });
}
static NSKeyValueObservationInfo *start_observing(id o, NSString *key) {
  Class c = object_getClass(o);
  if (!notifying(c)) {
    char name[512];
    snprintf(name, sizeof name, "NSKVONotifying_%s", class_getName(c));
    Class made_class = objc_lookUpClass(name);
    if (!made_class) {
      made_class = objc_allocateClassPair(c, name, 0);
      class_addMethod(made_class, @selector(class), (IMP)original, "#@:");
      class_addMethod(made_class, sel_registerName("_isKVOA"), (IMP)is_notifying, "B@:");
      objc_registerClassPair(made_class);
    }
    object_setClass(o, made_class);
    c = made_class;
  }
  static NSMutableDictionary *watched;  // class -> keys
  if (!watched) watched = [[NSMutableDictionary alloc] init];
  NSValue *id_of = [NSValue valueWithPointer:c];
  NSMutableSet *keys = [watched objectForKey:id_of];
  if (!keys) [watched setObject:keys = [NSMutableSet set] forKey:id_of];
  if (![keys containsObject:key]) {
    [keys addObject:key];
    if ([key length] && [[class_getSuperclass(c) class] automaticallyNotifiesObserversForKey:key])
      watch_accessors(c, key);
  }
  NSKeyValueObservationInfo *info = objc_getAssociatedObject(o, &info_key);
  if (!info) {
    info = [[NSKeyValueObservationInfo alloc] init];
    info->_object = o;
    info->_keys = [[NSMutableArray alloc] init];
    info->_starts = [[NSMutableArray alloc] init];
    objc_setAssociatedObject(o, &info_key, info, OBJC_ASSOCIATION_RETAIN_NONATOMIC);  // see info_of
    [info release];
  }
  return info;
}

// ---- Nodes ----
static void attach(_APXObservance *w, id o, NSString *path, int depth) {
  if (!o || depth > 16) return;
  NSRange dot = [path rangeOfString:@"." options:NSLiteralSearch];
  NSString *key = dot.length ? [path substringToIndex:dot.location] : path;
  for (_APXObservedKey *n in w->_nodes) if (n->_object == o && !dot.length && [n->_key isEqualToString:key]) return;
  NSKeyValueObservationInfo *info = start_observing(o, key);
  _APXObservedKey *n = [[_APXObservedKey alloc] init];
  n->_object = o;
  n->_key = [key copy];
  n->_whole = w;
  [w->_nodes addObject:n];
  [info->_keys addObject:n];
  [n release];
  if (o != w->_object) w->_moves = YES;
  for (NSString *other in [[o class] keyPathsForValuesAffectingValueForKey:key]) attach(w, o, other, depth + 1);
  if (dot.length && ![key hasPrefix:@"@"]) {
    w->_moves = YES;
    attach(w, [o valueForKey:key], [path substringFromIndex:dot.location + 1], depth + 1);
  }
}

// ---- Changes under way, per thread ----
typedef struct Change {
  struct Change *next;
  id object;
  NSString *key;
  NSMutableArray *wholes, *olds;  // the observances concerned and their old values
  NSDictionary *details;          // of a change to a collection: kind, indexes
} Change;
static pthread_key_t changes_key;
static pthread_once_t changes_made = {.__sig = 0x30B1BCBA};
static void make_changes(void) { pthread_key_create(&changes_key, NULL); }

static id value_of(_APXObservance *w) { return [w->_object valueForKeyPath:w->_path] ?: [NSNull null]; }
static void notify(_APXObservance *w, NSDictionary *change) {
  if (w->_gone) return;
  [w->_observer observeValueForKeyPath:w->_path ofObject:w->_object change:change context:w->_context];
}
static id at_indexes(id object, NSString *key, NSIndexSet *set) {
  return [[object valueForKey:key] objectsAtIndexes:set];
}
static void will(id self, NSString *key, NSKeyValueChange kind, NSIndexSet *indexes, NSSet *old_set, NSSet *new_set) {
  if (!key || !APXIsObserved(self)) return;
  pthread_once(&changes_made, make_changes);
  Change *c = calloc(1, sizeof *c);
  c->object = [self retain];
  c->key = [key copy];
  c->wholes = [[NSMutableArray alloc] init];
  LOCK;
  NSKeyValueObservationInfo *info = info_of(self);
  for (_APXObservedKey *n in info ? info->_keys : nil)
    if ([n->_key isEqualToString:key] && [c->wholes indexOfObjectIdenticalTo:n->_whole] == NSNotFound)
      [c->wholes addObject:n->_whole];
  UNLOCK;
  c->olds = [[NSMutableArray alloc] init];
  c->next = pthread_getspecific(changes_key);
  pthread_setspecific(changes_key, c);
  for (_APXObservance *w in c->wholes) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    [c->olds addObject:d];
    if (w->_gone) continue;  // since the notice to the one before, and its object too, perhaps
    BOOL mine = kind != NSKeyValueChangeSetting && w->_object == self && [w->_path isEqualToString:key];
    [d setObject:@(mine ? kind : NSKeyValueChangeSetting) forKey:NSKeyValueChangeKindKey];
    if (mine && indexes) [d setObject:indexes forKey:NSKeyValueChangeIndexesKey];
    if (w->_options & NSKeyValueObservingOptionOld) {
      if (!mine) [d setObject:value_of(w) forKey:NSKeyValueChangeOldKey];
      else if (indexes && kind != NSKeyValueChangeInsertion)
        [d setObject:at_indexes(self, key, indexes) ?: @[] forKey:NSKeyValueChangeOldKey];
      else if (old_set) [d setObject:old_set forKey:NSKeyValueChangeOldKey];
    }
    if (mine && new_set && w->_options & NSKeyValueObservingOptionNew)
      [d setObject:new_set forKey:NSKeyValueChangeNewKey];
    if (w->_options & NSKeyValueObservingOptionPrior) {
      NSMutableDictionary *prior = [NSMutableDictionary dictionaryWithDictionary:d];
      [prior setObject:@YES forKey:NSKeyValueChangeNotificationIsPriorKey];
      [prior removeObjectForKey:NSKeyValueChangeNewKey];
      notify(w, prior);
    }
  }
}
static void did(id self, NSString *key) {
  if (!key || !APXIsObserved(self)) {
    pthread_once(&changes_made, make_changes);
    if (!pthread_getspecific(changes_key)) return;
  }
  Change *c = pthread_getspecific(changes_key), *before = NULL;
  while (c && !(c->object == self && [c->key isEqualToString:key])) { before = c; c = c->next; }
  if (!c) return;
  if (before) before->next = c->next;
  else pthread_setspecific(changes_key, c->next);
  NSUInteger i = 0;
  for (_APXObservance *w in c->wholes) {  // where the path leads now, before anybody hears of it
    LOCK;
    if (!w->_gone && w->_moves) {
      detach(w);
      attach(w, w->_object, w->_path, 0);
    }
    UNLOCK;
  }
  for (_APXObservance *w in c->wholes) {
    NSMutableDictionary *d = [c->olds objectAtIndex:i++];
    if (w->_gone) continue;
    if (w->_options & NSKeyValueObservingOptionNew && ![d objectForKey:NSKeyValueChangeNewKey]) {
      NSInteger kind = [[d objectForKey:NSKeyValueChangeKindKey] integerValue];
      NSIndexSet *set = [d objectForKey:NSKeyValueChangeIndexesKey];
      if (kind == NSKeyValueChangeSetting) [d setObject:value_of(w) forKey:NSKeyValueChangeNewKey];
      else if (set && kind != NSKeyValueChangeRemoval)
        [d setObject:at_indexes(self, key, set) ?: @[] forKey:NSKeyValueChangeNewKey];
    }
    notify(w, d);
  }
  [c->object autorelease];
  [c->key release];
  [c->wholes release];
  [c->olds release];
  free(c);
}

@implementation NSObject (NSKeyValueObserverNotification)
- (void)willChangeValueForKey:(NSString *)key { will(self, key, NSKeyValueChangeSetting, nil, nil, nil); }
- (void)didChangeValueForKey:(NSString *)key { did(self, key); }
- (void)willChange:(NSKeyValueChange)kind valuesAtIndexes:(NSIndexSet *)indexes forKey:(NSString *)key {
  will(self, key, kind, indexes, nil, nil);
}
- (void)didChange:(NSKeyValueChange)kind valuesAtIndexes:(NSIndexSet *)indexes forKey:(NSString *)key {
  did(self, key);
}
- (void)willChangeValueForKey:(NSString *)key
              withSetMutation:(NSKeyValueSetMutationKind)kind
                 usingObjects:(NSSet *)objects {
  if (!APXIsObserved(self)) return;
  NSMutableSet *now = [NSMutableSet setWithSet:[self valueForKey:key] ?: [NSSet set]], *gone = nil, *come = nil;
  if (kind == NSKeyValueUnionSetMutation || kind == NSKeyValueSetSetMutation) {
    come = [NSMutableSet setWithSet:objects];
    [come minusSet:now];
  }
  if (kind == NSKeyValueMinusSetMutation) { gone = [NSMutableSet setWithSet:objects]; [gone intersectSet:now]; }
  if (kind == NSKeyValueIntersectSetMutation || kind == NSKeyValueSetSetMutation) {
    gone = now;
    [gone minusSet:objects];
  }
  will(self, key,
       come && gone ? NSKeyValueChangeReplacement
       : come       ? NSKeyValueChangeInsertion
                    : NSKeyValueChangeRemoval,
       nil, gone, come);
}
- (void)didChangeValueForKey:(NSString *)key
             withSetMutation:(NSKeyValueSetMutationKind)kind
                usingObjects:(NSSet *)objects {
  did(self, key);
}
@end

@implementation NSObject (NSKeyValueObserverRegistration)
- (void)addObserver:(NSObject *)observer forKeyPath:(NSString *)path options:(NSKeyValueObservingOptions)options
            context:(void *)context {
  if (!path || !observer) return;
  _APXObservance *w = [[_APXObservance alloc] init];
  w->_object = self;
  w->_observer = observer;
  w->_path = [path copy];
  w->_options = options;
  w->_context = context;
  w->_nodes = [[NSMutableArray alloc] init];
  if (options & NSKeyValueObservingOptionInitial) {
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObject:@(NSKeyValueChangeSetting)
                                                                forKey:NSKeyValueChangeKindKey];
    if (options & NSKeyValueObservingOptionNew) [d setObject:value_of(w) forKey:NSKeyValueChangeNewKey];
    notify(w, d);
  }
  LOCK;
  attach(w, self, path, 0);
  [info_of(self)->_starts addObject:w];
  UNLOCK;
  [w release];
}
static BOOL remove_observer(id self, id observer, NSString *path, void *context, BOOL any) {
  LOCK;
  NSKeyValueObservationInfo *info = info_of(self);
  BOOL found = NO;
  for (NSUInteger i = info ? [info->_starts count] : 0; i--;) {
    _APXObservance *w = [info->_starts objectAtIndex:i];
    if (w->_observer != observer || ![w->_path isEqualToString:path] || (!any && w->_context != context)) continue;
    [[w retain] autorelease];
    w->_gone = YES;
    detach(w);
    [info->_starts removeObjectAtIndex:i];
    if (![info->_starts count] && ![info->_keys count]) {
      object_setClass(self, class_getSuperclass(object_getClass(self)));
      objc_setAssociatedObject(self, &info_key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    found = YES;
    break;
  }
  UNLOCK;
  return found;
}
- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)path {
  [self apxRemove:observer path:path context:NULL any:YES];
}
- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)path context:(void *)context {
  [self apxRemove:observer path:path context:context any:NO];
}
- (void)apxRemove:(NSObject *)observer path:(NSString *)path context:(void *)context any:(BOOL)any {
  if (remove_observer(self, observer, path, context, any)) return;
  APXRaise(NSRangeException,
           @"Cannot remove an observer <%@ %p> for the key path \"%@\" from <%@ %p> because it is not registered as "
            "an observer.",
           NSStringFromClass([observer class]), observer, path, NSStringFromClass([self class]), self);
}
@end

@implementation NSObject (NSKeyValueObserving)
- (void)observeValueForKeyPath:(NSString *)path
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
  APXRaise(NSInternalInconsistencyException,
           @"<%@: %p>: An -observeValueForKeyPath:ofObject:change:context: message was received but "
            "not handled.\nKey path: %@\nObserved object: %@\nChange: %@\nContext: %p",
           NSStringFromClass([self class]), self, path, object, change, context);
}
@end

@implementation NSObject (NSKeyValueObservingCustomization)
+ (NSSet *)keyPathsForValuesAffectingValueForKey:(NSString *)key {
  if (![key length]) return [NSSet set];
  SEL sel = NSSelectorFromString([NSString stringWithFormat:@"keyPathsForValuesAffecting%@%@",
                                                            [[key substringToIndex:1] uppercaseString],
                                                            [key substringFromIndex:1]]);
  return class_getClassMethod(self, sel) ? ((NSSet * (*)(id, SEL)) objc_msgSend)(self, sel) : [NSSet set];
}
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
  if (![key length]) return YES;
  SEL sel = NSSelectorFromString([NSString stringWithFormat:@"automaticallyNotifiesObserversOf%@%@",
                                                            [[key substringToIndex:1] uppercaseString],
                                                            [key substringFromIndex:1]]);
  return class_getClassMethod(self, sel) ? ((BOOL(*)(id, SEL))objc_msgSend)(self, sel) : YES;
}
- (void *)observationInfo { return info_of(self); }
- (void)setObservationInfo:(void *)info {}  // it is kept with the object, whatever a subclass overrides
@end
