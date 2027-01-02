// The root classes: NSObject, NSProxy, Protocol, NSBlock, NSNull, NSAutoreleasePool. APX_NO_ARC
#import "Foundation_Private.h"
#include <Block.h>
#include <objc/message.h>

@interface Protocol : NSObject
@end
@interface NSBlock : NSObject
@end

static BOOL kind_of(Class c, Class wanted) {
  for (; c; c = class_getSuperclass(c)) if (c == wanted) return YES;
  return NO;
}
static BOOL conforms(Class c, Protocol *p) {
  for (; c && p; c = class_getSuperclass(c)) if (class_conformsToProtocol(c, p)) return YES;
  return NO;
}
static const char *protocol_types(Protocol *p, SEL sel, BOOL instance) {
  struct objc_method_description d = protocol_getMethodDescription(p, sel, YES, instance);
  if (!d.types) d = protocol_getMethodDescription(p, sel, NO, instance);
  return d.types;
}
// A method that only an adopted protocol declares has a signature too: delegates ask before they forward.
static NSMethodSignature *signature_for(Class c, SEL sel, BOOL instance) {
  if (!sel) return nil;
  Method m = instance ? class_getInstanceMethod(c, sel) : class_getClassMethod(c, sel);
  const char *types = m ? method_getTypeEncoding(m) : NULL;
  for (Class k = c; k && !types; k = class_getSuperclass(k)) {
    unsigned n = 0;
    Protocol **list = class_copyProtocolList(k, &n);
    for (unsigned i = 0; i < n && !types; i++) types = protocol_types(list[i], sel, instance);
    free(list);
  }
  return types ? [NSMethodSignature signatureWithObjCTypes:types] : nil;
}

@implementation NSObject
+ (void)load {}
+ (void)initialize {}
+ (id)allocWithZone:(NSZone *)zone { return class_createInstance(self, 0); }
+ (id)alloc { return [self allocWithZone:nil]; }
+ (id)new { return [[self alloc] init]; }
- (id)init { return self; }
- (void)dealloc { _objc_rootDealloc(self); }
- (void)finalize {}
- (id)retain { return _objc_rootRetain(self); }
- (oneway void)release { _objc_rootRelease(self); }
- (id)autorelease { return _objc_rootAutorelease(self); }
- (NSUInteger)retainCount { return _objc_rootRetainCount(self); }
- (BOOL)allowsWeakReference { return YES; }
- (BOOL)_tryRetain { return _objc_rootTryRetain(self); }  // Kotlin's runtime and others with a count of their own replace it
- (BOOL)retainWeakReference { return [self _tryRetain]; }
- (NSZone *)zone { return NULL; }

+ (Class)class { return self; }
- (Class)class { return object_getClass(self); }
+ (Class)superclass { return class_getSuperclass(self); }
- (Class)superclass { return class_getSuperclass([self class]); }
- (id)self { return self; }
- (BOOL)isProxy { return NO; }
// These serve class objects as well: a class is an instance of its metaclass, and NSObject is every metaclass's root.
- (BOOL)isKindOfClass:(Class)c { return kind_of(object_getClass(self), c); }
- (BOOL)isMemberOfClass:(Class)c { return object_getClass(self) == c || [self class] == c; }
+ (BOOL)isMemberOfClass:(Class)c { return object_getClass(self) == c; }
+ (BOOL)isSubclassOfClass:(Class)c { return kind_of(self, c); }
- (BOOL)respondsToSelector:(SEL)sel { return sel && class_respondsToSelector(object_getClass(self), sel); }
+ (BOOL)instancesRespondToSelector:(SEL)sel { return sel && class_respondsToSelector(self, sel); }
- (BOOL)conformsToProtocol:(Protocol *)p { return conforms([self class], p); }
+ (BOOL)conformsToProtocol:(Protocol *)p { return conforms(self, p); }

- (BOOL)isEqual:(id)other { return self == other; }
- (NSUInteger)hash { return (NSUInteger)self; }
+ (NSUInteger)hash { return (NSUInteger)self; }
- (NSString *)description {
  return [NSString stringWithFormat:@"<%s: %p>", class_getName([self class]), self];
}
- (NSString *)debugDescription { return [self description]; }
+ (NSString *)description { return NSStringFromClass(self); }
+ (NSString *)debugDescription { return [self description]; }

- (id)copy { return [(id<NSCopying>)self copyWithZone:nil]; }
- (id)mutableCopy { return [(id<NSMutableCopying>)self mutableCopyWithZone:nil]; }
+ (id)copyWithZone:(NSZone *)zone { return self; }
+ (id)mutableCopyWithZone:(NSZone *)zone { return self; }

- (id)performSelector:(SEL)sel {
  if (!sel) APXRaise(NSInvalidArgumentException, @"*** %@: selector must not be NULL", APXMethodName(self, _cmd));
  return ((id(*)(id, SEL))objc_msgSend)(self, sel);
}
- (id)performSelector:(SEL)sel withObject:(id)a {
  if (!sel) APXRaise(NSInvalidArgumentException, @"*** %@: selector must not be NULL", APXMethodName(self, _cmd));
  return ((id(*)(id, SEL, id))objc_msgSend)(self, sel, a);
}
- (id)performSelector:(SEL)sel withObject:(id)a withObject:(id)b {
  if (!sel) APXRaise(NSInvalidArgumentException, @"*** %@: selector must not be NULL", APXMethodName(self, _cmd));
  return ((id(*)(id, SEL, id, id))objc_msgSend)(self, sel, a, b);
}
- (IMP)methodForSelector:(SEL)sel { return class_getMethodImplementation(object_getClass(self), sel); }
+ (IMP)instanceMethodForSelector:(SEL)sel { return class_getMethodImplementation(self, sel); }
- (void)doesNotRecognizeSelector:(SEL)sel {
  APXRaise(NSInvalidArgumentException, @"%c[%s %s]: unrecognized selector sent to %s %p",
           class_isMetaClass(object_getClass(self)) ? '+' : '-', object_getClassName(self), sel_getName(sel),
           class_isMetaClass(object_getClass(self)) ? "class" : "instance", self);
}
- (id)forwardingTargetForSelector:(SEL)sel { return nil; }
- (void)forwardInvocation:(NSInvocation *)inv { [self doesNotRecognizeSelector:[inv selector]]; }
- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel { return signature_for([self class], sel, YES); }
+ (NSMethodSignature *)methodSignatureForSelector:(SEL)sel { return signature_for(self, sel, NO); }
+ (NSMethodSignature *)instanceMethodSignatureForSelector:(SEL)sel { return signature_for(self, sel, YES); }
+ (BOOL)resolveClassMethod:(SEL)sel { return NO; }
+ (BOOL)resolveInstanceMethod:(SEL)sel { return NO; }
@end

static char version_key;
@implementation NSObject (NSCoderMethods)
+ (NSInteger)version { return [objc_getAssociatedObject(self, &version_key) integerValue]; }
+ (void)setVersion:(NSInteger)v {
  objc_setAssociatedObject(self, &version_key, [NSNumber numberWithInteger:v], OBJC_ASSOCIATION_RETAIN);
}
- (Class)classForCoder { return [self class]; }
- (id)replacementObjectForCoder:(NSCoder *)coder { return self; }
- (id)awakeAfterUsingCoder:(NSCoder *)coder { return self; }
- (id)autoContentAccessingProxy { return self; }
@end

@implementation Protocol
+ (void)load { apx_class_set_immortal(self); }  // the compiler emits these as constant data
- (BOOL)isEqual:(id)other {
  return self == other || ([other isKindOfClass:[Protocol class]] && protocol_isEqual(self, other));
}
- (NSUInteger)hash { return strlen(protocol_getName(self)); }
- (BOOL)conformsToProtocol:(Protocol *)p { return protocol_conformsToProtocol(self, p); }
- (const char *)name { return protocol_getName(self); }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

struct block { void *isa; int flags, reserved; void (*invoke)(void *, ...); };
@implementation NSBlock
- (id)retain { return _Block_copy(self); }
- (id)copy { return _Block_copy(self); }
- (id)copyWithZone:(NSZone *)zone { return _Block_copy(self); }
- (oneway void)release { _Block_release(self); }
- (void)invoke { ((void (*)(void *))((struct block *)self)->invoke)(self); }
@end

extern const char null_class[] __asm__("_OBJC_CLASS_$_NSNull");
@implementation NSNull
static struct { const void *isa; } null_object = {null_class};
+ (void)load { apx_class_set_immortal(self); }
+ (NSNull *)null { return (NSNull *)&null_object; }
+ (id)allocWithZone:(NSZone *)zone { return [self null]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)description { return @"<null>"; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {}
- (id)initWithCoder:(NSCoder *)coder { return self; }
@end
const CFNullRef kCFNull = (CFNullRef)&null_object;

@implementation NSAutoreleasePool
+ (id)allocWithZone:(NSZone *)zone { return class_createInstance(self, 0); }
- (id)init { _token = objc_autoreleasePoolPush(); return self; }
+ (void)addObject:(id)o { objc_autorelease(o); }
- (void)addObject:(id)o { objc_autorelease(o); }
- (void)drain {
  void *token = _token;
  object_dispose(self);
  objc_autoreleasePoolPop(token);
}
- (oneway void)release { [self drain]; }
- (id)retain {
  APXRaise(NSInvalidArgumentException, @"*** -[NSAutoreleasePool retain]: Cannot retain an autorelease pool");
}
- (id)autorelease {
  APXRaise(NSInvalidArgumentException, @"*** -[NSAutoreleasePool autorelease]: Cannot autorelease an autorelease pool");
}
@end

@implementation NSProxy
+ (void)load {}
+ (void)initialize {}
+ (id)allocWithZone:(NSZone *)zone { return class_createInstance(self, 0); }
+ (id)alloc { return [self allocWithZone:nil]; }
+ (Class)class { return self; }
+ (Class)superclass { return class_getSuperclass(self); }
+ (BOOL)respondsToSelector:(SEL)sel { return sel && class_respondsToSelector(object_getClass(self), sel); }
+ (BOOL)instancesRespondToSelector:(SEL)sel { return sel && class_respondsToSelector(self, sel); }
+ (BOOL)conformsToProtocol:(Protocol *)p { return conforms(self, p); }
+ (BOOL)isKindOfClass:(Class)c { return kind_of(object_getClass(self), c); }
+ (BOOL)isSubclassOfClass:(Class)c { return kind_of(self, c); }
+ (BOOL)isEqual:(id)other { return (id)self == other; }
+ (NSUInteger)hash { return (NSUInteger)self; }
+ (id)self { return self; }
+ (id)retain { return self; }
+ (oneway void)release {}
+ (id)autorelease { return self; }
+ (id)copyWithZone:(NSZone *)zone { return self; }
+ (NSString *)description { return NSStringFromClass(self); }
- (void)dealloc { _objc_rootDealloc(self); }
- (void)finalize {}
- (id)retain { return _objc_rootRetain(self); }
- (oneway void)release { _objc_rootRelease(self); }
- (id)autorelease { return _objc_rootAutorelease(self); }
- (NSUInteger)retainCount { return _objc_rootRetainCount(self); }
- (NSZone *)zone { return NULL; }
- (BOOL)allowsWeakReference { return YES; }
- (BOOL)_tryRetain { return _objc_rootTryRetain(self); }  // Kotlin's runtime and others with a count of their own replace it
- (BOOL)retainWeakReference { return [self _tryRetain]; }
- (id)self { return self; }
- (Class)class { return object_getClass(self); }
- (Class)superclass { return class_getSuperclass(object_getClass(self)); }
- (BOOL)isProxy { return YES; }
- (BOOL)isEqual:(id)other { return self == other; }
- (NSUInteger)hash { return (NSUInteger)self; }
- (NSString *)description { return [NSString stringWithFormat:@"<%s: %p>", object_getClassName(self), self]; }
- (NSString *)debugDescription { return [self description]; }
- (id)performSelector:(SEL)sel { return ((id(*)(id, SEL))objc_msgSend)(self, sel); }
- (id)performSelector:(SEL)sel withObject:(id)a { return ((id(*)(id, SEL, id))objc_msgSend)(self, sel, a); }
- (id)performSelector:(SEL)sel withObject:(id)a withObject:(id)b {
  return ((id(*)(id, SEL, id, id))objc_msgSend)(self, sel, a, b);
}
// Questions about the object go to what it stands for, so a mock or a weak proxy answers as its target does.
- (BOOL)_apxAsk:(SEL)question with:(void *)argument {
  NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:"B24@0:8:16"];
  NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
  [inv setSelector:question];
  [inv setArgument:argument atIndex:2];
  [inv setTarget:self];
  [self forwardInvocation:inv];
  BOOL r = NO;
  [inv getReturnValue:&r];
  return r;
}
- (BOOL)isKindOfClass:(Class)c { return [self _apxAsk:_cmd with:&c]; }
- (BOOL)isMemberOfClass:(Class)c { return [self _apxAsk:_cmd with:&c]; }
- (BOOL)conformsToProtocol:(Protocol *)p { return [self _apxAsk:_cmd with:&p]; }
- (BOOL)respondsToSelector:(SEL)sel { return [self _apxAsk:_cmd with:&sel]; }
- (void)doesNotRecognizeSelector:(SEL)sel {
  APXRaise(NSInvalidArgumentException, @"*** -[%s %s] called!", object_getClassName(self), sel_getName(sel));
}
- (void)forwardInvocation:(NSInvocation *)inv {
  APXRaise(NSInvalidArgumentException, @"*** -[NSProxy forwardInvocation:] called!");
}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel {
  APXRaise(NSInvalidArgumentException, @"*** -[NSProxy methodSignatureForSelector:] called!");
}
@end

// ---- Runtime functions with strings ----
double NSFoundationVersionNumber = 2143.0;
// Read by the ARC support library in apps for iOS 8 and older: it replaces methods of a system that looks too old for ARC.
double kCFCoreFoundationVersionNumber = 2143.0;
NSString *NSStringFromSelector(SEL s) { return s ? [NSString stringWithUTF8String:sel_getName(s)] : nil; }
SEL NSSelectorFromString(NSString *s) { return s ? sel_registerName([s UTF8String]) : NULL; }
NSString *NSStringFromClass(Class c) { return c ? [NSString stringWithUTF8String:class_getName(c)] : nil; }
Class NSClassFromString(NSString *s) { return s ? objc_getClass([s UTF8String]) : Nil; }  // Swift's hook makes a class that nothing has used yet
NSString *NSStringFromProtocol(Protocol *p) { return p ? [NSString stringWithUTF8String:protocol_getName(p)] : nil; }
Protocol *NSProtocolFromString(NSString *s) { return s ? objc_getProtocol([s UTF8String]) : nil; }
NSZone *NSDefaultMallocZone(void) { return NULL; }
NSUInteger NSPageSize(void) { return 16384; }
NSUInteger NSLogPageSize(void) { return 14; }
NSUInteger NSRoundUpToMultipleOfPageSize(NSUInteger bytes) { return (bytes + 16383) & ~(NSUInteger)16383; }
NSUInteger NSRoundDownToMultipleOfPageSize(NSUInteger bytes) { return bytes & ~(NSUInteger)16383; }
void NSCopyMemoryPages(const void *source, void *dest, NSUInteger bytes) { memmove(dest, source, bytes); }
id NSAllocateObject(Class c, NSUInteger extra, NSZone *zone) { return c ? class_createInstance(c, extra) : nil; }
void NSDeallocateObject(id o) { object_dispose(o); }

const char *NSGetSizeAndAlignment(const char *type, NSUInteger *size, NSUInteger *align) {
  const char *end;
  NSUInteger a, s = APXTypeSize(type, &a, &end);
  if (size) *size = s;
  if (align) *align = a;
  return end;
}
static const char *skip_qualifiers(const char *t) {
  while (*t && strchr("rnNoORVA", *t)) t++;
  return t;
}
static const char *skip_balanced(const char *t, char open, char close) {
  int depth = 0;
  for (BOOL quoted = NO; *t; t++) {
    if (*t == '"') quoted = !quoted;
    if (quoted) continue;
    if (*t == open) depth++;
    if (*t == close && !--depth) return t + 1;
  }
  return t;
}
NSUInteger APXTypeSize(const char *t, NSUInteger *align, const char **end) {
  NSUInteger size = 0, al = 1;
  t = skip_qualifiers(t);
  char c = *t;
  if (*t) t++;
  switch (c) {
    case 'c': case 'C': case 'B': size = al = 1; break;
    case 's': case 'S': size = al = 2; break;
    case 'i': case 'I': case 'f': case 'l': case 'L': size = al = 4; break;
    case 'q': case 'Q': case 'd': case 'D': case '*': case ':': case '#': size = al = 8; break;
    case 't': case 'T': size = al = 16; break;
    case '@':
      size = al = 8;
      if (*t == '?') { t++; if (*t == '<') t = skip_balanced(t, '<', '>'); }
      else if (*t == '"') { t = strchr(t + 1, '"'); t = t ? t + 1 : ""; }
      break;
    case '^': {
      size = al = 8;
      NSUInteger ignored;
      if (*t == '?' || *t == '{' || *t == '(' || *t == '[')
        t = *t == '?' ? t + 1 : skip_balanced(t, *t, *t == '{' ? '}' : *t == '(' ? ')' : ']');
      else if (*t) APXTypeSize(t, &ignored, &t);
      break;
    }
    case '[': {
      NSUInteger n = strtoul(t, (char **)&t, 10), one = *t == ']' ? 0 : APXTypeSize(t, &al, &t);
      size = n * one;
      if (*t == ']') t++;
      break;
    }
    case '{': case '(': {
      char close = c == '{' ? '}' : ')';
      while (*t && *t != '=' && *t != close) t = *t == '<' ? skip_balanced(t, '<', '>') : t + 1;
      if (*t == '=') t++;
      while (*t && *t != close) {
        if (*t == '"') { t = strchr(t + 1, '"'); if (!t) { t = ""; break; } t++; continue; }
        if (*t == 'b') {  // bit-field: the widths are given, the layout is not; round up to whole ints
          NSUInteger bits = 0;
          while (*t == 'b') bits += strtoul(t + 1, (char **)&t, 10);
          size = (size + 3) / 4 * 4 + (bits + 31) / 32 * 4;
          al = MAX(al, 4);
          continue;
        }
        NSUInteger a, s = APXTypeSize(t, &a, &t);
        al = MAX(al, a);
        if (c == '{') size = (size + a - 1) / a * a + s;
        else size = MAX(size, s);
      }
      if (*t == close) t++;
      size = (size + al - 1) / al * al;
      break;
    }
    default: break;  // v, ?, end
  }
  while (*t >= '0' && *t <= '9') t++;  // a method's argument offsets
  if (align) *align = al;
  if (end) *end = t;
  return size;
}

// ---- Errors in using a class ----
NSString *APXMethodName(id self, SEL cmd) {
  return [NSString stringWithFormat:@"%c[%s %s]", class_isMetaClass(object_getClass(self)) ? '+' : '-',
                                    object_getClassName(self), sel_getName(cmd)];
}
void APXRaise(NSExceptionName name, NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *reason = [[[NSString alloc] initWithFormat:format arguments:args] autorelease];
  va_end(args);
  objc_exception_throw([NSException exceptionWithName:name reason:reason userInfo:nil]);
}
void APXGap(id self, SEL cmd, const char *what) {
  char line[512];
  Class c = self ? object_getClass(self) : Nil;
  snprintf(line, sizeof line, "%c[%s %s]: %s", c && class_isMetaClass(c) ? '+' : '-', c ? class_getName(c) : "?",
           cmd ? sel_getName(cmd) : "?", what);
  apx_gap(line);
}
void *APXAutoreleasedBytes(NSUInteger size) {
  id holder = class_createInstance([NSObject class], size + 1);
  return apx_extra_bytes([holder autorelease]);
}
