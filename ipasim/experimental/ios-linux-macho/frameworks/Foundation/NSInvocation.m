// NSMethodSignature, NSInvocation and message forwarding, by the arm64 calling convention. APX_NO_ARC
#import "Foundation_Private.h"
#include <objc/message.h>
#include <objc/runtime.h>

// Where an argument travels.
typedef struct {
  const char *text;     // the type as the signature gives it
  const char *type;     // the same behind its qualifiers (const, inout, oneway...)
  NSUInteger size, align;
  int fregs, fsize;     // floats and homogeneous aggregates of them: how many registers, 4 or 8 bytes each
  int reg;              // first register (x or q), or -1: on the stack at `stack`
  NSUInteger stack;
  BOOL by_address;      // a struct over 16 bytes: the caller passes a pointer to its copy
} Place;

static const char *skip_qualifiers(const char *t) { while (*t && strchr("rnNoORVA", *t)) t++; return t; }
// Counts the floating-point members of a type into *n; NO when it has any other member or they differ in size.
static const char *floats(const char *t, int *n, int *size, BOOL *ok) {
  t = skip_qualifiers(t);
  const char *end;
  if (*t == 'f' || *t == 'd') {
    int s = *t == 'f' ? 4 : 8;
    if (*size && *size != s) *ok = NO;
    *size = s;
    ++*n;
    return t + 1;
  }
  if (*t == '{') {
    while (*t && *t != '=' && *t != '}') t++;
    if (*t == '=') t++;
    while (*t && *t != '}') {
      if (*t == '"') { while (*++t && *t != '"') {} t++; continue; }
      t = floats(t, n, size, ok);
    }
    return *t ? t + 1 : t;
  }
  if (*t == '[') {
    int count = (int)strtol(t + 1, (char **)&t, 10), inner = 0;
    t = floats(t, &inner, size, ok);
    *n += inner * count;
    return *t ? t + 1 : t;
  }
  *ok = NO;
  APXTypeSize(t, NULL, &end);
  return end > t ? end : t + 1;
}
int APXFloatRegisters(const char *type, int *size) {
  int n = 0;
  BOOL ok = YES;
  *size = 0;
  floats(type, &n, size, &ok);
  return ok && n <= 4 ? n : 0;
}
static Place place_of(const char *type) {
  Place p = {.text = type, .type = skip_qualifiers(type)};
  p.size = APXTypeSize(p.type, &p.align, NULL);
  p.fregs = APXFloatRegisters(p.type, &p.fsize);
  p.by_address = !p.fregs && *p.type == '{' && p.size > 16;
  return p;
}

@implementation NSMethodSignature {
  @package
  char *_text;   // the types one after the other, each ended by a NUL
  Place _result, *_args;
  NSUInteger _count, _stack;
  BOOL _oneway;
}
+ (NSMethodSignature *)signatureWithObjCTypes:(const char *)types {
  if (!types)
    APXRaise(NSInvalidArgumentException, @"+[NSMethodSignature signatureWithObjCTypes:]: type signature is NULL");
  // The same few signatures come again and again.
  static NSMutableDictionary *known;
  NSString *key = [NSString stringWithUTF8String:types];
  @synchronized(self) {
    NSMethodSignature *s = [known objectForKey:key];
    if (s) return [[s retain] autorelease];
    s = [[[self alloc] init] autorelease];
    [s _apxParse:types];
    if (!known) known = [[NSMutableDictionary alloc] init];
    [known setObject:s forKey:key];
    return s;
  }
}
- (void)_apxParse:(const char *)types {
  NSUInteger room = strlen(types) * 2 + 2, count = 0;
  char *out = _text = calloc(room, 1);
  const char *starts[128];
  for (const char *t = types; *t && count < 128;) {
    const char *end;
    if (*t == '+' || *t == '-' || (*t >= '0' && *t <= '9')) { t++; continue; }  // offsets
    APXTypeSize(t, NULL, &end);
    if (end <= t) end = t + 1;
    const char *next = end;
    while (end > t + 1 && end[-1] >= '0' && end[-1] <= '9') end--;  // it is behind the offset too
    starts[count++] = out;
    memcpy(out, t, (size_t)(end - t));
    if (count == 1) for (const char *q = t; q < end && strchr("rnNoORV", *q); q++) if (*q == 'V') _oneway = YES;
    out += end - t + 1;
    t = next;
  }
  if (!count) starts[count++] = "v";
  _result = place_of(starts[0]);
  _count = count - 1;
  _args = calloc(_count + 1, sizeof *_args);
  int x = 0, q = 0;
  NSUInteger stack = 0;
  for (NSUInteger i = 0; i < _count; i++) {
    Place p = place_of(starts[i + 1]);
    NSUInteger size = p.by_address ? 8 : p.size, align = p.by_address ? 8 : MAX(p.align, 1);
    int need = p.fregs ? p.fregs : (int)((size + 7) / 8);
    int *next = p.fregs ? &q : &x;
    if (p.align == 16 && !p.fregs && x % 2) x++;
    if (*next + need <= 8) {
      p.reg = *next;
      *next += need;
    } else {  // Darwin packs stack arguments at their own alignment
      *next = 8;
      p.reg = -1;
      if (*p.type == '{' && !p.fregs) align = MAX(align, 8);
      stack = (stack + align - 1) & ~(align - 1);
      p.stack = stack;
      stack += size;
    }
    _args[i] = p;
  }
  _stack = (stack + 15) & ~15ul;
}
- (void)dealloc { free(_text); free(_args); [super dealloc]; }
- (NSUInteger)numberOfArguments { return _count; }
- (const char *)getArgumentTypeAtIndex:(NSUInteger)i {
  if (i >= _count)
    APXRaise(NSInvalidArgumentException,
             @"-[NSMethodSignature getArgumentTypeAtIndex:]: index (%lu) out of bounds [0, %ld]", (unsigned long)i,
             (long)_count - 1);
  return _args[i].text;
}
- (NSUInteger)frameLength { return 224; }
- (BOOL)isOneway { return _oneway; }
- (const char *)methodReturnType { return _result.text; }
- (NSUInteger)methodReturnLength { return _result.size; }
- (BOOL)isEqual:(id)o {
  if (o == self) return YES;
  if (![o isKindOfClass:[NSMethodSignature class]] || ((NSMethodSignature *)o)->_count != _count) return NO;
  NSMethodSignature *s = o;
  if (strcmp(s->_result.type, _result.type)) return NO;
  for (NSUInteger i = 0; i < _count; i++) if (strcmp(s->_args[i].type, _args[i].type)) return NO;
  return YES;
}
- (NSUInteger)hash { return _count * 31 + (NSUInteger)*_result.type; }
- (NSString *)debugDescription {
  NSMutableString *s = [NSMutableString stringWithFormat:@"<NSMethodSignature: %p> %s", self, _result.type];
  for (NSUInteger i = 0; i < _count; i++) [s appendFormat:@" %s", _args[i].type];
  return s;
}
@end

@implementation NSInvocation {
  @package
  NSMethodSignature *_sig;
  uint8_t **_values;  // one block per argument
  uint8_t *_return;
  BOOL _retained;
}
+ (NSInvocation *)invocationWithMethodSignature:(NSMethodSignature *)sig {
  if (!sig)
    APXRaise(NSInvalidArgumentException,
             @"*** +[NSInvocation invocationWithMethodSignature:]: method signature argument cannot be nil");
  NSInvocation *i = [[[self alloc] init] autorelease];
  i->_sig = [sig retain];
  i->_values = calloc(sig->_count + 1, sizeof *i->_values);
  for (NSUInteger k = 0; k < sig->_count; k++) i->_values[k] = calloc(1, MAX(sig->_args[k].size, 16));
  i->_return = calloc(1, MAX(sig->_result.size, 64));
  return i;
}
static BOOL is_object(const char *t) { return *t == '@'; }  // blocks ("@?") as well
- (void)dealloc {
  for (NSUInteger i = 0; i < _sig->_count; i++) {
    const char *t = _sig->_args[i].type;
    if (_retained && is_object(t)) [*(id *)_values[i] release];
    if (_retained && *t == '*') free(*(char **)_values[i]);
    free(_values[i]);
  }
  free(_values);
  free(_return);
  [_sig release];
  [super dealloc];
}
- (NSMethodSignature *)methodSignature { return _sig; }
static void hold(NSInvocation *inv, NSUInteger i) {
  const char *t = inv->_sig->_args[i].type;
  void **v = (void **)inv->_values[i];
  if (t[0] == '@' && t[1] == '?') *v = [(id)*v copy];
  else if (is_object(t)) [(id)*v retain];
  else if (*t == '*' && *v) *v = strdup(*v);
}
- (void)retainArguments {
  if (_retained) return;
  _retained = YES;
  for (NSUInteger i = 0; i < _sig->_count; i++) hold(self, i);
}
- (BOOL)argumentsRetained { return _retained; }
- (id)target { return *(id *)_values[0]; }
- (void)setTarget:(id)t { [self setArgument:&t atIndex:0]; }
- (SEL)selector { return *(SEL *)_values[1]; }
- (void)setSelector:(SEL)s { [self setArgument:&s atIndex:1]; }
#define BOUND(i)                                                                                                  \
  if ((NSUInteger)(i) >= _sig->_count)                                                                            \
  APXRaise(NSInvalidArgumentException, @"*** %@: index (%ld) out of bounds [-1, %ld]", APXMethodName(self, _cmd), \
           (long)(i), (long)_sig->_count - 1)
- (void)getArgument:(void *)out atIndex:(NSInteger)i {
  if (i == -1) { [self getReturnValue:out]; return; }
  BOUND(i);
  memcpy(out, _values[i], _sig->_args[i].size);
}
- (void)setArgument:(void *)in atIndex:(NSInteger)i {
  if (i == -1) { [self setReturnValue:in]; return; }
  BOUND(i);
  void *old = *(void **)_values[i];
  memcpy(_values[i], in, _sig->_args[i].size);
  if (!_retained) return;
  hold(self, (NSUInteger)i);
  if (is_object(_sig->_args[i].type)) [(id)old release];
  else if (*_sig->_args[i].type == '*') free(old);
}
- (void)getReturnValue:(void *)out { memcpy(out, _return, _sig->_result.size); }
- (void)setReturnValue:(void *)in { memcpy(_return, in, _sig->_result.size); }

// ---- Registers ----
static uint64_t widen(const void *p, const Place *a) {  // small integers are passed extended to 32 bits
  uint64_t v = 0;
  switch (*a->type) {
    case 'c': return (uint32_t)(int32_t)*(const int8_t *)p;
    case 's': return (uint32_t)(int32_t)*(const int16_t *)p;
    default: memcpy(&v, p, MIN(a->size, 8)); return v;
  }
}
static void to_registers(const Place *a, void *value, ApxCallFrame *f, uint8_t *stack) {
  if (a->reg < 0) {
    if (a->by_address) memcpy(stack + a->stack, &value, 8);
    else memcpy(stack + a->stack, value, a->size);
  } else if (a->fregs) {
    for (int i = 0; i < a->fregs; i++) {
      f->q[a->reg + i] = 0;
      memcpy(&f->q[a->reg + i], (char *)value + i * a->fsize, (size_t)a->fsize);
    }
  } else if (a->by_address) {
    f->x[a->reg] = (uint64_t)value;
  } else if (a->size > 8) {
    memcpy(&f->x[a->reg], value, a->size);
  } else {
    f->x[a->reg] = widen(value, a);
  }
}
static void from_registers(const Place *a, void *value, const ApxCallFrame *f) {
  if (a->reg < 0) memcpy(value, a->by_address ? *(void **)(f->sp + a->stack) : f->sp + a->stack, a->size);
  else if (a->fregs)
    for (int i = 0; i < a->fregs; i++) memcpy((char *)value + i * a->fsize, &f->q[a->reg + i], (size_t)a->fsize);
  else memcpy(value, a->by_address ? (void *)f->x[a->reg] : (void *)&f->x[a->reg], a->size);
}
- (void)invoke { [self invokeWithTarget:[self target]]; }
- (void)invokeWithTarget:(id)target {
  if (target != [self target]) [self setTarget:target];
  // With the signature of a block the target is the block, and there is no selector.
  BOOL block = _sig->_count && !strncmp(_sig->_args[0].type, "@?", 2);
  [self _apxInvoke:block && target ? ((void **)target)[2] : (void *)objc_msgSend];
}
// Private on iOS too: inspectors call one implementation of several with it.
- (void)invokeUsingIMP:(IMP)imp { [self _apxInvoke:(void *)imp]; }
- (void)_apxInvoke:(void *)function {
  id target = [self target];
  if (!target) { memset(_return, 0, _sig->_result.size); return; }
  ApxCallFrame f;
  memset(&f, 0, sizeof f);
  uint8_t *stack = _sig->_stack ? calloc(1, _sig->_stack) : NULL;
  f.sp = stack;
  for (NSUInteger i = 0; i < _sig->_count; i++) to_registers(&_sig->_args[i], _values[i], &f, stack);
  if (_sig->_result.by_address) f.x[8] = (uint64_t)_return;
  apx_invoke(function, &f, _sig->_stack);
  free(stack);
  const Place *r = &_sig->_result;
  if (r->fregs) for (int i = 0; i < r->fregs; i++) memcpy(_return + i * r->fsize, &f.q[i], (size_t)r->fsize);
  else if (!r->by_address) memcpy(_return, f.x, r->size);
}
- (NSString *)debugDescription {
  return [NSString stringWithFormat:@"<NSInvocation: %p>\nreturn value: {%s}\ntarget: {%s} %p\nselector: {:} %s", self,
                                    _sig->_result.type, _sig->_args[0].type, [self target],
                                    [self selector] ? sel_getName([self selector]) : "null"];
}
@end

// Is it the app's mistake, so that iOS would throw? It is when another class has the method or nobody knows it, and
// this one is the app's own down to NSObject or one of the value classes, which are complete here. Anything else may be
// missing from this Foundation.
static BOOL wrong_receiver(Class c, SEL sel) {
  Class first = c;
  if (apx_class_missing(c)) return NO;
  if (c == [NSObject class]) return YES;  // and nothing else: whatever it does not know, it does not know on iOS either
  while (c && (!APXImageOf(c) || !strstr(APXImageOf(c), "ApksimKit"))) c = class_getSuperclass(c);
  if (c != [NSObject class]) {
    static const char *const complete[] = {"NSString", "NSNumber", "NSArray", "NSDictionary",
                                           "NSSet",    "NSData",   "NSDate",  "NSNull"};
    BOOL value = NO;
    for (Class k = first; k; k = class_getSuperclass(k))
      for (unsigned i = 0; i < sizeof complete / sizeof *complete; i++) value |= !strcmp(class_getName(k), complete[i]);
    if (!value) return NO;
  }
  // A selector made from text at run time, that no image mentions: no SDK header promised it to the app. The private
  // ones (with an underscore) may still exist on a phone.
  const char *name = sel_getName(sel);
  if (*name != '_' && !APXImageOf(name)) return YES;
  unsigned n = 0;
  Class *all = objc_copyClassList(&n);
  BOOL known = NO;
  for (unsigned i = 0; i < n && !known; i++) known = class_getInstanceMethod(all[i], sel) != NULL;
  free(all);
  return known;
}
// A message without a method: a class that forwards deals with it; otherwise the runtime reports a gap and answers 0.
static int forward(id self, SEL sel, ApxCallFrame *f) {
  static IMP plain, proxy;
  if (!plain) {
    plain = class_getMethodImplementation([NSObject class], @selector(forwardInvocation:));
    proxy = class_getMethodImplementation([NSProxy class], @selector(forwardInvocation:));
  }
  Class c = object_getClass(self);
  if (!class_respondsToSelector(c, @selector(forwardInvocation:))) return 0;
  Class named = class_isMetaClass(c) ? (Class)self : c;
  IMP imp = class_getMethodImplementation(c, @selector(forwardInvocation:));
  if (imp == plain && wrong_receiver(named, sel)) [self doesNotRecognizeSelector:sel];
  if (imp == plain || imp == proxy) return 0;
  NSMethodSignature *sig = [self methodSignatureForSelector:sel];
  if (!sig) [self doesNotRecognizeSelector:sel];
  void *pool = objc_autoreleasePoolPush();
  NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
  uint64_t result_at = f->x[8];
  for (NSUInteger i = 0; i < sig->_count; i++) from_registers(&sig->_args[i], inv->_values[i], f);
  [self forwardInvocation:inv];
  const Place *r = &sig->_result;
  if (r->by_address) memcpy((void *)result_at, inv->_return, r->size);
  else if (r->fregs)
    for (int i = 0; i < r->fregs; i++) {
      f->q[i] = 0;
      memcpy(&f->q[i], inv->_return + i * r->fsize, (size_t)r->fsize);
    }
  else if (r->size > 8) memcpy(f->x, inv->_return, r->size);
  else if (r->size) f->x[0] = widen(inv->_return, r);
  id object = is_object(r->type) ? [*(id *)inv->_return retain] : nil;
  objc_autoreleasePoolPop(pool);
  [object autorelease];
  return 1;
}
@interface _APXForwarding : NSObject
@end
@implementation _APXForwarding
+ (void)load { apx_set_forward_handler(forward); }
@end
