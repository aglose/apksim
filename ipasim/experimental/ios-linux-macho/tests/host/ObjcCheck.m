// The Objective-C runtime beyond what HostCheck.m covers: categories, protocols, +initialize, forwarding, swizzling, classes
// made at run time, introspection, blocks and properties.
#include "Check.h"

const char *_protocol_getMethodTypeEncoding(Protocol *, SEL, BOOL, BOOL), *_Block_signature(const void *);
void *object_getIndexedIvars(id);

// ---- +load ----
static const char *order[16];
static volatile int loads;  // or the compiler runs the constructor itself
#define LOAD(n) + (void)load { order[loads++] = n; }
@interface LoadParent : NSObject @end
@interface LoadChild : LoadParent @end
@implementation LoadChild LOAD("child") @end
@interface LoadChild (Cat) @end
@implementation LoadChild (Cat) LOAD("child category") @end
@implementation LoadParent LOAD("parent") @end
__attribute__((constructor)) static void constructed(void) { order[loads++] = "constructor"; }
static int parent_initialized;
@interface LoadParent (Init) @end
@implementation LoadParent (Init) + (void)initialize { parent_initialized++; } LOAD("parent category") @end

static void load_order(void) {
  const char *want[] = {"parent", "child", "child category", "parent category", "constructor"};
  CHECK(loads == 5);
  for (int i = 0; i < 5; i++) if (order[i] && strcmp(order[i], want[i])) printf("%d: %s, not %s\n", i, order[i], want[i]);
  for (int i = 0; i < 5; i++) CHECK(order[i] && !strcmp(order[i], want[i]));
  CHECK(parent_initialized == 0);  // +load is called directly, and does not send +initialize
  (void)[LoadChild class];
  CHECK(parent_initialized == 2);  // once for itself and once for the subclass that inherits it
}

// ---- Categories ----
@interface Who : NSObject - (int)who; + (int)who; @property(class, readonly) int shared; @end
@implementation Who - (int)who { return 1; } + (int)who { return 1; } + (int)shared { return 9; } @end
@interface Who (One) - (int)who; + (int)who; - (int)fromOne; @end
@implementation Who (One) - (int)who { return 2; } + (int)who { return 2; } - (int)fromOne { return 1; } @end
@interface Who (Two) - (int)who; + (int)who; @property(class, readonly) int categoryShared; @end
@implementation Who (Two) - (int)who { return 3; } + (int)who { return 3; } + (int)categoryShared { return 8; } @end
@interface NSObject (FromTheApp) - (int)appAdded; + (int)appAddedClass; @end
@implementation NSObject (FromTheApp) - (int)appAdded { return 77; } + (int)appAddedClass { return 78; } @end
@protocol Tagged @end
@interface MiniString : NSString @end  // the kit's class of constant strings
@interface MiniString (FromTheApp) <Tagged> - (unsigned long)twice; @end
@implementation MiniString (FromTheApp) - (unsigned long)twice { return self.length * 2; } @end

// A category with a relative method list, as Apple's linker writes them: offsets to a selector reference, types and code.
extern int relative_one(id, SEL), relative_two(id, SEL, int);
int relative_one(id self, SEL _cmd) { return 501; }
int relative_two(id self, SEL _cmd, int n) { return 500 + n; }
__asm__(".section __TEXT,__objc_methname,cstring_literals\n"
        "_rel_name1: .asciz \"relativeOne\"\n_rel_name2: .asciz \"relativeTwo:\"\n"
        ".section __TEXT,__objc_methtype,cstring_literals\n_rel_type1: .asciz \"i16@0:8\"\n_rel_type2: .asciz \"i20@0:8i16\"\n"
        ".section __TEXT,__objc_classname,cstring_literals\nLrel_cat: .asciz \"Relative\"\n"
        ".section __DATA,__objc_selrefs,literal_pointers,no_dead_strip\n.p2align 3\n_rel_sel1: .quad _rel_name1\n_rel_sel2: .quad _rel_name2\n"
        ".section __DATA,__objc_const\n.p2align 3\n"
        "_rel_list: .long 0x8000000c, 2\n"
        "_rel_a: .long _rel_sel1 - _rel_a\n_rel_b: .long _rel_type1 - _rel_b\n_rel_c: .long _relative_one - _rel_c\n"
        "_rel_d: .long _rel_sel2 - _rel_d\n_rel_e: .long _rel_type2 - _rel_e\n_rel_f: .long _relative_two - _rel_f\n"
        ".p2align 3\n_rel_category: .quad Lrel_cat, _OBJC_CLASS_$_Who, _rel_list, 0, 0, 0, 0\n.long 64, 0\n"
        ".section __DATA,__objc_catlist,regular,no_dead_strip\n.p2align 3\n.quad _rel_category\n.text\n");

static void categories(void) {
  Who *w = [Who new];
  CHECK([w who] == 3 && [Who who] == 3 && [w fromOne] == 1);
  CHECK([w appAdded] == 77 && [Who appAddedClass] == 78 && [(MiniString *)@"abc" twice] == 6);
  CHECK(((int (*)(id, SEL))objc_msgSend)(w, sel_registerName("relativeOne")) == 501);
  CHECK(((int (*)(id, SEL, int))objc_msgSend)(w, sel_registerName("relativeTwo:"), 7) == 507);
  Method m = class_getInstanceMethod([Who class], sel_registerName("relativeTwo:"));
  CHECK(m && !strcmp(method_getTypeEncoding(m), "i20@0:8i16"));
  // All three are listed, the one that runs first.
  unsigned n = 0, found = 0;
  Method *l = class_copyMethodList([Who class], &n);
  for (unsigned i = 0; i < n; i++) if (method_getName(l[i]) == @selector(who) && !found++) CHECK(((int (*)(id, SEL))method_getImplementation(l[i]))(w, @selector(who)) == 3);
  CHECK(found == 3 && l[n] == NULL);
  free(l);
  objc_property_t *p = class_copyPropertyList(object_getClass([Who class]), &n);
  CHECK(n == 2);  // class properties are the metaclass's
  free(p);
  CHECK(class_conformsToProtocol(object_getClass(@"x"), @protocol(Tagged)));
}

// ---- Protocols ----
@protocol First - (void)one:(int)a; @optional - (id)maybe:(NSString *)s with:(void (^)(int))b; + (void)classMaybe; @property(nonatomic, readonly) int size; @end
@protocol Second <First> - (void)two; @end
@protocol Third <Second, NSObject> @end
@interface Adopts : NSObject <Third> @end
@implementation Adopts - (void)one:(int)a {} - (void)two {} @synthesize size; @end
@interface AdoptsLess : Adopts @end
@implementation AdoptsLess @end

static void protocols(void) {
  CHECK(class_conformsToProtocol([Adopts class], @protocol(First)) && class_conformsToProtocol([Adopts class], @protocol(Third)));
  CHECK(!class_conformsToProtocol([AdoptsLess class], @protocol(First)));  // own ones only
  CHECK(!class_conformsToProtocol([Adopts class], @protocol(Tagged)));
  CHECK(protocol_conformsToProtocol(@protocol(Third), @protocol(First)) && !protocol_conformsToProtocol(@protocol(First), @protocol(Third)));
  SEL maybe = @selector(maybe:with:);
  struct objc_method_description d = protocol_getMethodDescription(@protocol(Third), maybe, NO, YES);
  CHECK(d.name == maybe && !strcmp(d.types, "@32@0:8@16@?24"));
  CHECK(!protocol_getMethodDescription(@protocol(Third), maybe, YES, YES).name && !protocol_getMethodDescription(@protocol(Third), maybe, NO, NO).name);
  CHECK(protocol_getMethodDescription(@protocol(First), sel_registerName("classMaybe"), NO, NO).name);
  const char *ext = _protocol_getMethodTypeEncoding(@protocol(Third), maybe, NO, YES);
  CHECK(ext && !strcmp(ext, "@32@0:8@\"NSString\"16@?<v@?i>24"));
  unsigned n = 9;
  Protocol *__unsafe_unretained *l = protocol_copyProtocolList(@protocol(Third), &n);
  CHECK(n == 2 && l && protocol_isEqual(l[0], @protocol(Second)));
  free(l);
  CHECK(protocol_getProperty(@protocol(Second), "size", YES, YES) && !protocol_getProperty(@protocol(Second), "none", YES, YES));
  CHECK(objc_getProtocol("Second") == @protocol(Second) && !objc_getProtocol("Nowhere"));
  Protocol *made = objc_allocateProtocol("Made");
  CHECK(made && !objc_allocateProtocol("First"));
  if (made) {
    protocol_addProtocol(made, @protocol(First));
    protocol_addMethodDescription(made, sel_registerName("made:"), "v@:i", YES, YES);
    objc_registerProtocol(made);
    CHECK(objc_getProtocol("Made") == made && protocol_conformsToProtocol(made, @protocol(First)));
    CHECK(protocol_getMethodDescription(made, sel_registerName("made:"), YES, YES).name == sel_registerName("made:"));
    CHECK(class_addProtocol([AdoptsLess class], made) && !class_addProtocol([AdoptsLess class], made) && class_conformsToProtocol([AdoptsLess class], made));
  }
}

// ---- +initialize ----
static _Atomic int lazy_inits, helper_calls;
static int *_Atomic table;
@interface Slow : NSObject + (int)value; + (int)helper; @end
@implementation Slow
+ (void)initialize {
  if (self != [Slow class]) return;
  CHECK([self helper] == 0);  // reached while initializing, on this thread
  usleep(60000);
  static int seven = 7;
  table = &seven;
}
+ (int)helper { helper_calls++; return table ? *table : 0; }
+ (int)value { return *table; }
@end
@interface Lazy : NSObject @end
@implementation Lazy + (void)initialize { lazy_inits++; } - (void)here {} @end

static void initializing(void) {
  dispatch_group_t g = dispatch_group_create();
  __block _Atomic int early = 0;
  dispatch_group_async(g, dispatch_get_global_queue(0, 0), ^{ (void)[Slow value]; });
  while (!helper_calls) usleep(500);
  // Another thread waits until +initialize has ended, also for a method that it has already called itself.
  for (int i = 0; i < 4; i++) dispatch_group_async(g, dispatch_get_global_queue(0, 0), ^{ if ([Slow helper] != 7 || [Slow value] != 7) early++; });
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  CHECK(early == 0);
  // Looking at a class does not initialize it: code that walks every class relies on that.
  Class lazy = objc_getClass("Lazy");
  CHECK(class_respondsToSelector(lazy, @selector(here)) && class_getInstanceMethod(lazy, @selector(here)) && class_getInstanceSize(lazy) >= 8);
  CHECK(lazy_inits == 0);
  CHECK(class_getMethodImplementation(lazy, @selector(here)) != NULL && lazy_inits == 1);
}

// ---- Dynamic methods and forwarding ----
typedef struct { double x, y, w, h; } Rect;
typedef struct { long a, b, c; } Big;
typedef struct { float r, g; } Two;
@interface Target : NSObject @end
@implementation Target
- (double)scale:(double)d by:(int)n and:(float)f { return d * n + f; }
- (Rect)rect:(double)x { return (Rect){x, 2, 3, 4}; }
- (Big)big:(long)a { return (Big){a, 8, 9}; }
@end
@interface Dynamic : NSObject @property(nonatomic, strong) id target; @end
static int resolved;
static int dynamic_value(id self, SEL _cmd) { return 31; }
@implementation Dynamic
+ (BOOL)resolveInstanceMethod:(SEL)s {
  if (strcmp(sel_getName(s), "dynamicValue")) return NO;
  resolved++;
  return class_addMethod(self, s, (IMP)dynamic_value, "i@:");
}
+ (BOOL)resolveClassMethod:(SEL)s {
  return !strcmp(sel_getName(s), "dynamicClassValue") && class_addMethod(object_getClass(self), s, (IMP)dynamic_value, "i@:");
}
- (id)forwardingTargetForSelector:(SEL)s { return self.target; }
@end
@interface Hooked : NSObject - (int)hook:(int)n with:(double)d; @end
@implementation Hooked - (int)hook:(int)n with:(double)d { return n; } @end
static int forwarded(id self, SEL sel, ApxCallFrame *f) {
  if (![self isKindOfClass:[Hooked class]]) return 0;
  double d;
  memcpy(&d, &f->q[0], 8);
  f->x[0] = f->x[2] * 10 + (uint64_t)d;
  return 1;
}

static void forwarding(void) {
  Dynamic *d = [Dynamic new];
  CHECK(((int (*)(id, SEL))objc_msgSend)(d, sel_registerName("dynamicValue")) == 31 && ((int (*)(id, SEL))objc_msgSend)(d, sel_registerName("dynamicValue")) == 31 && resolved == 1);
  CHECK(((int (*)(id, SEL))objc_msgSend)([Dynamic class], sel_registerName("dynamicClassValue")) == 31);
  CHECK(class_getClassMethod([Dynamic class], sel_registerName("dynamicClassValue")) != NULL);
  d.target = [Target new];
  CHECK(((double (*)(id, SEL, double, int, float))objc_msgSend)(d, @selector(scale:by:and:), 2.5, 4, 0.5f) == 10.5);
  Rect r = ((Rect (*)(id, SEL, double))objc_msgSend)(d, @selector(rect:), 1.5);
  CHECK(r.x == 1.5 && r.h == 4);
  Big b = ((Big (*)(id, SEL, long))objc_msgSend)(d, @selector(big:), 6);
  CHECK(b.a == 6 && b.c == 9);
  CHECK(![d respondsToSelector:@selector(big:)]);
  // What Aspects and ReactiveCocoa do: the method's code becomes _objc_msgForward, and it still counts as implemented.
  Hooked *h = [Hooked new];
  CHECK([h hook:5 with:1] == 5);
  apx_set_forward_handler(forwarded);
  Method m = class_getInstanceMethod([Hooked class], @selector(hook:with:));
  IMP old = class_replaceMethod([Hooked class], @selector(hook:with:), (IMP)_objc_msgForward, method_getTypeEncoding(m));
  CHECK([h hook:5 with:3] == 53);
  CHECK([h respondsToSelector:@selector(hook:with:)]);
  class_replaceMethod([Hooked class], @selector(hook:with:), old, NULL);
  CHECK([h hook:5 with:1] == 5);
  CHECK(class_getMethodImplementation([Hooked class], sel_registerName("nobodyHasThis")) == (IMP)_objc_msgForward);
  apx_set_forward_handler(NULL);
}

// ---- nil, super, struct returns ----
@interface Returns : NSObject - (Rect)rect; - (Big)big; - (Two)two; - (float)f; - (long long)ll; - (BOOL)yes; - (id)obj; @end
@implementation Returns
- (Rect)rect { return (Rect){1, 2, 3, 4}; } - (Big)big { return (Big){1, 2, 3}; } - (Two)two { return (Two){1, 2}; }
- (float)f { return 5; } - (long long)ll { return -6; } - (BOOL)yes { return YES; } - (id)obj { return self; }
@end
@interface ReturnsMore : Returns @end
@implementation ReturnsMore
- (Rect)rect { Rect r = [super rect]; r.x += 10; return r; } - (Big)big { Big b = [super big]; b.c += 10; return b; } - (Two)two { Two t = [super two]; t.g += 10; return t; }
+ (Class)superclass { return [super superclass]; }
@end
static void returns(void) {
  Returns *none = nil, *some = [ReturnsMore new];
  Rect r = [none rect]; Big b = [none big]; Two t = [none two];
  CHECK(r.x == 0 && r.y == 0 && r.w == 0 && r.h == 0 && b.a == 0 && b.b == 0 && b.c == 0 && t.r == 0 && t.g == 0);
  CHECK([none f] == 0 && [none ll] == 0 && ![none yes] && [none obj] == nil);
  r = [some rect]; b = [some big]; t = [some two];
  CHECK(r.x == 11 && r.h == 4 && b.a == 1 && b.c == 13 && t.r == 1 && t.g == 12 && [some yes] && [some ll] == -6);
  CHECK([ReturnsMore superclass] == [Returns class]);
}

// ---- Swizzling ----
@interface Swap : NSObject - (int)a; - (int)b; @end
@implementation Swap - (int)a { return 1; } - (int)b { return 2; } @end
@interface SwapSub : Swap @end
@implementation SwapSub @end
@interface SwapSub (More) - (int)x_a; @end
@implementation SwapSub (More) - (int)x_a { return 100 + [self x_a]; } @end
static void swizzling(void) {
  Swap *s = [Swap new]; SwapSub *u = [SwapSub new];
  CHECK([s a] == 1 && [u a] == 1 && [u b] == 2);
  method_exchangeImplementations(class_getInstanceMethod([Swap class], @selector(a)), class_getInstanceMethod([Swap class], @selector(b)));
  CHECK([s a] == 2 && [s b] == 1 && [u a] == 2 && [u b] == 1);
  // The usual recipe for a method that only the superclass has.
  Class c = [SwapSub class];
  Method a = class_getInstanceMethod(c, @selector(a)), x = class_getInstanceMethod(c, @selector(x_a));
  CHECK(class_addMethod(c, @selector(a), method_getImplementation(x), method_getTypeEncoding(x)));
  class_replaceMethod(c, @selector(x_a), method_getImplementation(a), method_getTypeEncoding(a));
  CHECK([u a] == 102 && [s a] == 2);
  IMP was = method_setImplementation(class_getInstanceMethod([Swap class], @selector(b)), imp_implementationWithBlock(^(id self) { return 55; }));
  CHECK([u b] == 55 && [s b] == 55 && ((int (*)(id, SEL))was)(s, @selector(b)) == 1);
  IMP block = method_getImplementation(class_getInstanceMethod([Swap class], @selector(b)));
  method_setImplementation(class_getInstanceMethod([Swap class], @selector(b)), was);
  CHECK(imp_getBlock(block) != nil && imp_removeBlock(block) && imp_getBlock(block) == nil && !imp_removeBlock(was));
}

// ---- Classes made at run time ----
static Class pretend(id self, SEL _cmd) { return class_getSuperclass(object_getClass(self)); }
static void made_classes(void) {
  Class c = objc_allocateClassPair([Who class], "RunTime", 32);
  CHECK(c && !objc_getClass("RunTime"));
  CHECK(class_addMethod(c, sel_registerName("first"), imp_implementationWithBlock(^(id self) { return 1; }), "i@:"));
  // Ivars may be added until the class is registered, also after its first method.
  CHECK(class_addIvar(c, "small", 1, 0, "c") && class_addIvar(c, "object", 8, 3, "@") && class_addIvar(c, "last", 4, 2, "i"));
  CHECK(!class_addIvar(c, "small", 1, 0, "c"));
  objc_property_attribute_t attrs[] = {{"T", "@\"NSString\""}, {"C", ""}, {"N", ""}, {"V", "object"}};
  CHECK(class_addProperty(c, "title", attrs, 4) && !class_addProperty(c, "title", attrs, 4));
  objc_registerClassPair(c);
  CHECK(!class_addIvar(c, "late", 4, 2, "i"));
  memset(object_getIndexedIvars(c), 7, 32);
  id o = [c new];
  CHECK(((int (*)(id, SEL))objc_msgSend)(o, sel_registerName("first")) == 1 && [(Who *)o who] == 3);
  unsigned n = 0;
  Ivar *iv = class_copyIvarList(c, &n);
  CHECK(n == 3 && !strcmp(ivar_getName(iv[0]), "small") && !strcmp(ivar_getName(iv[2]), "last"));
  if (n == 3) CHECK(ivar_getOffset(iv[1]) % 8 == 0 && ivar_getOffset(iv[1]) > ivar_getOffset(iv[0]) && class_getInstanceSize(c) >= (size_t)ivar_getOffset(iv[2]) + 4);
  free(iv);
  objc_property_t p = class_getProperty(c, "title");
  CHECK(p && !strcmp(property_getAttributes(p), "T@\"NSString\",C,N,Vobject"));
  objc_property_attribute_t *al = p ? property_copyAttributeList(p, &n) : NULL;
  CHECK(al && n == 4 && !strcmp(al[0].name, "T") && !strcmp(al[0].value, "@\"NSString\"") && !strcmp(al[1].name, "C") && !strcmp(al[1].value, "") && !strcmp(al[3].value, "object"));
  free(al);
  // As KVO does it.
  Who *w = [Who new];
  CHECK([w who] == 3);
  Class k = objc_allocateClassPair([Who class], "KVO_Who", 0);
  class_addMethod(k, @selector(who), imp_implementationWithBlock(^(id self) { struct objc_super s = {self, [Who class]}; return 1000 + ((int (*)(struct objc_super *, SEL))objc_msgSendSuper)(&s, @selector(who)); }), "i@:");
  class_addMethod(k, @selector(class), (IMP)pretend, "#@:");
  objc_registerClassPair(k);
  CHECK(object_setClass(w, k) == [Who class] && [w who] == 1003 && [w class] == [Who class] && object_getClass(w) == k && [w fromOne] == 1);
  // A change to the superclass reaches it.
  Method m = class_getInstanceMethod([Who class], @selector(fromOne));
  IMP was = method_setImplementation(m, imp_implementationWithBlock(^(id self) { return 5; }));
  CHECK([w fromOne] == 5);
  method_setImplementation(m, was);
  object_setClass(w, [Who class]);
  CHECK([w who] == 3);
  objc_disposeClassPair(k);
  CHECK(!objc_getClass("KVO_Who") && (k = objc_allocateClassPair([Who class], "KVO_Who", 0)));
  objc_registerClassPair(k);
  CHECK(objc_getClass("KVO_Who") == k && !objc_allocateClassPair([NSObject class], "Who", 0));
}

// A class that is laid out in memory as the compiler does it. In apps for iOS 8 and older, a support library patches a
// system that lacks this function.
extern Class objc_readClassPair(Class, const void *info);
typedef struct { uint32_t flags, start, size, reserved; const void *layout; const char *name; const void *lists[5]; } RawInfo;
typedef struct { const void *isa, *super, *cache, *table; const RawInfo *info; uintptr_t swift[8]; } RawClass;
static int raw_answer(id self, SEL _cmd) { return 7; }
// A category on such a class waits for it.
static int raw_added(id self, SEL _cmd) { return 8; }
static struct { uint32_t entsize, count; const char *name, *types; IMP imp; } raw_category_methods = {24, 1, "rawAdded", "i@:", (IMP)raw_added};
static RawClass raw_meta, raw;
static struct { const char *name; const void *cls, *lists[6]; } raw_category = {"More", &raw, {&raw_category_methods}};
__attribute__((used, section("__DATA,__objc_catlist,regular,no_dead_strip"))) static const void *raw_category_ref = &raw_category;
static void read_classes(void) {
  static struct { uint32_t entsize, count; const char *name, *types; IMP imp; } methods = {24, 1, "rawAnswer", "i@:", (IMP)raw_answer};
  static const RawInfo info = {0, 8, 8, 0, NULL, "RawPair", {&methods}}, meta_info = {1, 40, 40, 0, NULL, "RawPair", {NULL}};
  raw_meta = (RawClass){(__bridge void *)object_getClass(object_getClass([Who class])), (__bridge void *)object_getClass([Who class]), NULL, NULL, &meta_info};
  raw = (RawClass){&raw_meta, (__bridge void *)[Who class], NULL, NULL, &info};
  const uint32_t image[2] = {0, 64};
  CHECK(!objc_getClass("RawPair") && !objc_readClassPair(nil, image));
  Class c = objc_readClassPair((__bridge Class)(void *)&raw, image);
  CHECK(c == (__bridge Class)(void *)&raw && objc_getClass("RawPair") == c && class_getSuperclass(c) == [Who class]);
  id o = [c new];
  CHECK([(Who *)o who] == 3 && ((int (*)(id, SEL))objc_msgSend)(o, sel_registerName("rawAnswer")) == 7);
  CHECK(((int (*)(id, SEL))objc_msgSend)(o, sel_registerName("rawAdded")) == 8);
  CHECK(!objc_readClassPair(c, image));  // the name is taken
  // A Swift class in an app for iOS 12.1 and older has the bit of the Swift before; the libraries look for the one of today's.
  static const RawInfo old_info = {0, 8, 8, 0, NULL, "RawOld", {NULL}};
  static RawClass old;
  old = (RawClass){&raw_meta, (__bridge void *)[Who class], NULL, NULL, (const RawInfo *)((const char *)&old_info + 1)};
  CHECK(objc_readClassPair((__bridge Class)(void *)&old, image) && ((uintptr_t)old.info & 7) == 2);
}

// ---- Ivars ----
static int gone;
@interface Mortal : NSObject @end
@implementation Mortal - (void)dealloc { gone++; } @end
@interface MixedBase : NSObject { char _c; } @end
@implementation MixedBase @end
@interface Mixed : MixedBase { @public char _d; id _strong; __weak id _weak; __unsafe_unretained id _unsafe; double _n; id _second; unsigned _bits : 3, : 5, _more : 4; } @end
@implementation Mixed @end
static void ivars(void) {
  Mixed *m = [Mixed new];
  Class c = [Mixed class];
  @autoreleasepool {
    object_setIvar(m, class_getInstanceVariable(c, "_strong"), [Mortal new]);
    object_setIvar(m, class_getInstanceVariable(c, "_second"), [Mortal new]);
  }
  CHECK(gone == 0 && m->_strong && m->_second && object_getIvar(m, class_getInstanceVariable(c, "_strong")) == m->_strong);
  if (gone) { *(void **)(void *)&m->_strong = NULL; *(void **)(void *)&m->_second = NULL; }
  @autoreleasepool {
    id kept = [Mortal new];
    int before = gone;
    object_setIvar(m, class_getInstanceVariable(c, "_weak"), kept);
    object_setIvar(m, class_getInstanceVariable(c, "_unsafe"), kept);
    @autoreleasepool { CHECK(m->_weak == kept && object_getIvar(m, class_getInstanceVariable(c, "_weak")) == kept); }
    m->_unsafe = nil;
    kept = nil;
    CHECK(gone == before + 1 && m->_weak == nil);
  }
  int before = gone;
  @autoreleasepool { m = nil; }
  CHECK(gone == before + 2);
  unsigned n = 0;
  Ivar *l = class_copyIvarList(c, &n);
  for (unsigned i = 0; i < n; i++) CHECK(ivar_getName(l[i]) && ivar_getOffset(l[i]) > 0);
  CHECK(n == 8);
  free(l);
  CHECK(class_getInstanceVariable(c, "_c") && !class_getInstanceVariable(c, "_zzz"));
}

// ---- Types ----
typedef void (^Handler)(int, id);
@interface Types : NSObject @property(copy) Handler handler; @property(atomic) Rect frame; @property(nonatomic, getter=isOn, setter=turn:) BOOL on; @property(readonly) id nothing; @property(atomic, strong) id object; @end
@implementation Types @synthesize nothing;
- (Rect)convert:(Rect)r from:(const char *)s block:(Handler)b array:(int (*)[3])a bits:(unsigned char)c out:(out id *)o { return r; }
@end
static void types(void) {
  Method m = class_getInstanceMethod([Types class], @selector(convert:from:block:array:bits:out:));
  CHECK(method_getNumberOfArguments(m) == 8);
  char t[64];
  method_getReturnType(m, t, sizeof t);
  CHECK(!strcmp(t, "{?=dddd}"));
  const char *want[] = {"@", ":", "{?=dddd}", "r*", "@?", "^[3i]", "C", "o^@"};
  for (unsigned i = 0; i < 8; i++) {
    method_getArgumentType(m, i, t, sizeof t);
    char *copy = method_copyArgumentType(m, i);
    CHECK(copy && !strcmp(t, want[i]) && !strcmp(copy, want[i]));
    free(copy);
  }
  CHECK(method_copyArgumentType(m, 8) == NULL);
  method_getReturnType(m, t, 4);
  CHECK(!strncmp(t, "{?=d", 4));
  CHECK(method_getDescription(m) && method_getDescription(m)->name == method_getName(m) && !strcmp(method_getDescription(m)->types, method_getTypeEncoding(m)));
  objc_property_t p = class_getProperty([Types class], "on");
  char *g = property_copyAttributeValue(p, "G"), *s = property_copyAttributeValue(p, "S"), *none = property_copyAttributeValue(p, "R"), *nonatomic = property_copyAttributeValue(p, "N");
  CHECK(g && !strcmp(g, "isOn") && s && !strcmp(s, "turn:") && !none && nonatomic && !*nonatomic);
  free(g); free(s); free(nonatomic);
  Types *x = [Types new];
  x.frame = (Rect){1, 2, 3, 4};
  CHECK(x.frame.w == 3);
  int k = 3; __block int sum = 0;
  x.handler = ^(int a, id b) { sum = a + k; };
  x.handler(4, nil);
  CHECK(sum == 7);
  gone = 0;
  x.object = [Mortal new];
  CHECK(x.object != nil);
  x.object = nil;
  CHECK(gone == 1);  // an atomic getter's result is not left in the pool either
}

// ---- Blocks ----
static void blocks(void) {
  gone = 0;
  __block int calls = 0;
  dispatch_block_t inc = ^{ calls++; };
  // More references to one __block variable than fit in 16 bits.
  enum { MANY = 40000 };
  void **many = malloc(MANY * sizeof *many);
  for (int i = 0; i < MANY; i++) many[i] = (__bridge_retained void *)[^{ calls += i ? 1 : 2; } copy];
  for (int i = 0; i < MANY - 1; i++) (void)(__bridge_transfer id)many[i];
  char *noise[64];
  for (int i = 0; i < 64; i++) memset(noise[i] = malloc(28), 0x5a, 28);  // where the variable was, if it was freed
  ((__bridge dispatch_block_t)many[MANY - 1])();
  inc();
  CHECK(calls == 2);
  for (int i = 0; i < 64; i++) free(noise[i]);
  (void)(__bridge_transfer id)many[MANY - 1];
  free(many);
  @autoreleasepool {
    __block Mortal *held = [Mortal new];
    __block __weak Mortal *weak = held;
    dispatch_block_t drop = ^{ held = nil; };
    dispatch_block_t look = ^{ if (weak) calls = 100; };
    look();
    CHECK(calls == 100 && weak == held);
    drop();
    CHECK(gone == 1 && weak == nil && held == nil);
  }
  Rect (^returns)(double) = ^(double d) { return (Rect){d, d, d, d + calls}; };
  CHECK(returns(1).h == 101 && !strcmp(_Block_signature((__bridge void *)returns), "{?=dddd}16@?0d8"));
  CHECK(!strcmp(object_getClassName(returns), "__NSMallocBlock__") && !strcmp(object_getClassName(^{}), "__NSGlobalBlock__"));
}

// ---- Associations, @synchronized ----
static void associated(void) {
  static char a, b, c;
  gone = 0;
  Who *w = [Who new];
  @autoreleasepool {
    objc_setAssociatedObject(w, &a, [Mortal new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CHECK(objc_getAssociatedObject(w, &a) != nil);
    objc_setAssociatedObject(w, &a, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CHECK(gone == 1 && !objc_getAssociatedObject(w, &a));  // at once, without waiting for the pool
    int n = 4;
    objc_setAssociatedObject(w, &b, ^{ return n; }, OBJC_ASSOCIATION_COPY);
    CHECK(((int (^)(void))objc_getAssociatedObject(w, &b))() == 4);
    objc_setAssociatedObject(w, &c, [Mortal new], OBJC_ASSOCIATION_RETAIN);
    objc_setAssociatedObject(w, &a, w, OBJC_ASSOCIATION_ASSIGN);
    CHECK(objc_getAssociatedObject(w, &a) == w);
    objc_setAssociatedObject(w, &a, nil, OBJC_ASSOCIATION_ASSIGN);
    objc_removeAssociatedObjects(w);
    CHECK(gone == 2 && !objc_getAssociatedObject(w, &b));
    objc_setAssociatedObject([Who class], &c, [Mortal new], OBJC_ASSOCIATION_RETAIN);
    CHECK(objc_getAssociatedObject([Who class], &c) != nil && !objc_getAssociatedObject([Swap class], &c));
  }
  @synchronized(w) { @synchronized(w) { CHECK(objc_sync_enter(w) == 0 && objc_sync_exit(w) == 0); } }
  @synchronized(nil) {}
  CHECK(objc_sync_exit(w) != 0);
}

static void images(void) {
  const char *image = class_getImageName([Who class]);
  CHECK(image && strstr(image, "ObjcCheck"));
  unsigned n = 0, hit = 0;
  const char **l = image ? objc_copyClassNamesForImage(image, &n) : NULL;
  for (unsigned i = 0; i < n; i++) hit += !strcmp(l[i], "Who");
  CHECK(n > 10 && hit == 1);
  free(l);
  l = objc_copyImageNames(&n);
  CHECK(n >= 2);
  free(l);
  Class *all = objc_copyClassList(&n);
  hit = 0;
  for (unsigned i = 0; i < n; i++) hit += all[i] == [Who class];
  CHECK(hit == 1);
  free(all);
  Class meta = object_getClass([Who class]);
  CHECK(class_isMetaClass(meta) && meta == objc_getMetaClass("Who") && object_getClass(meta) == object_getClass([NSObject class]));
  CHECK(class_getSuperclass(object_getClass([NSObject class])) == [NSObject class] && !class_getSuperclass([NSObject class]));
}

// ---- The rarer functions of <objc/runtime.h> ----
@interface Below : NSObject - (int)level; @end
@implementation Below - (int)level { return 1; } @end
@interface Other : NSObject - (int)level; - (int)only; @end
@implementation Other - (int)level { return 2; } - (int)only { return 7; } @end
@interface Moved : Below - (int)up; @end
@implementation Moved - (int)up { return [super level]; } @end
@interface Pair : NSObject { @public id strong; __weak id weak; __unsafe_unretained id plain; int n; } @end
@implementation Pair @end
static BOOL make_class(const char *name, Class *out) {
  if (strcmp(name, "MadeOnDemand")) return NO;
  Class c = objc_allocateClassPair(objc_getClass("NSObject"), name, 0);
  objc_registerClassPair(c);
  *out = c;
  return YES;
}
id copy_object(id o, size_t extra) __asm__("_object_copy") __attribute__((ns_returns_retained));
static void rare(void) {
  CHECK(object_isClass([Below class]) && object_isClass(object_getClass([Below class])) && !object_isClass([Below new]) && !object_isClass(nil));
  CHECK(class_getVersion([Below class]) == 0);
  class_setVersion([Below class], 3);
  CHECK(class_getVersion([Below class]) == 3);

  Moved *m = [Moved new];
  CHECK([m level] == 1 && [m up] == 1 && ![m respondsToSelector:@selector(only)]);
  CHECK(class_setSuperclass([Moved class], [Other class]) == [Below class]);
  // [super level] goes by the class's own superclass, which has changed; the method caches must follow.
  CHECK([m level] == 2 && [m up] == 2 && [m respondsToSelector:@selector(only)] && [m isKindOfClass:[Other class]] && ![m isKindOfClass:[Below class]]);

  Class twin = objc_duplicateClass([Below class], "BelowTwin", 0);
  CHECK(twin && objc_getClass("BelowTwin") == twin && class_getSuperclass(twin) == class_getSuperclass([Below class]));
  id t = class_createInstance(twin, 0);
  method_setImplementation(class_getInstanceMethod(twin, @selector(level)), imp_implementationWithBlock((id)^int(id self) { return 9; }));
  CHECK([(Below *)t level] == 9 && [[Below new] level] == 1);  // methods of its own

  id a = [NSObject new], b = [NSObject new];
  Pair *p = [Pair new];
  p->strong = a; p->weak = b; p->plain = b; p->n = 5;
  uintptr_t before = _objc_rootRetainCount(a);
  @autoreleasepool {
    Pair *q = copy_object(p, 0);
    CHECK(q != p && q->strong == a && q->weak == b && q->plain == b && q->n == 5 && _objc_rootRetainCount(a) >= before + 1);
    b = nil;
    CHECK(q->weak == nil && p->weak == nil);
  }
  CHECK(_objc_rootRetainCount(a) == before);

  objc_hook_getClass old;
  CHECK(!objc_getClass("MadeOnDemand"));
  objc_setHook_getClass(make_class, &old);
  CHECK(!strcmp(class_getName(objc_getClass("MadeOnDemand")), "MadeOnDemand") && !objc_getClass("StillNone"));
  objc_setHook_getClass(old, &old);

  Protocol *made = objc_allocateProtocol("MadeWithProperties");
  objc_property_attribute_t at[] = {{"T", "i"}, {"R", ""}};
  protocol_addProperty(made, "count", at, 2, YES, YES);
  protocol_addProperty(made, "shared", at, 2, YES, NO);
  objc_registerProtocol(made);
  unsigned n = 0;
  objc_property_t *l = protocol_copyPropertyList2(made, &n, YES, NO);
  CHECK(n == 1 && !strcmp(property_getName(l[0]), "shared") && !strcmp(property_getAttributes(l[0]), "Ti,R"));
  free(l);
  l = protocol_copyPropertyList(made, &n);
  CHECK(n == 1 && !strcmp(property_getName(l[0]), "count"));
  free(l);

  Class weak = objc_allocateClassPair([NSObject class], "WithLayouts", 0);
  class_addIvar(weak, "a", 8, 3, "@");
  class_addIvar(weak, "b", 8, 3, "@");
  class_setIvarLayout(weak, (const uint8_t *)"\x01");
  class_setWeakIvarLayout(weak, (const uint8_t *)"\x11");
  objc_registerClassPair(weak);
  CHECK(!strcmp((const char *)class_getWeakIvarLayout(weak), "\x11"));
  id w = class_createInstance(weak, 0), value = [NSObject new];
  before = _objc_rootRetainCount(value);
  object_setIvar(w, class_getInstanceVariable(weak, "a"), value);
  CHECK(_objc_rootRetainCount(value) == before + 1);
  @autoreleasepool { object_setIvar(w, class_getInstanceVariable(weak, "a"), nil); object_setIvar(w, class_getInstanceVariable(weak, "b"), value); }
  CHECK(_objc_rootRetainCount(value) == before);
  value = nil;
  CHECK(object_getIvar(w, class_getInstanceVariable(weak, "b")) == nil);

  __block int seen = 0;
  objc_enumerateClasses(NULL, "Bel", nil, [NSObject class], ^(Class c, BOOL *stop) { seen += c == [Below class] ? 1 : 100; });
  CHECK(seen == 1);
}

int main(void) {
  load_order();
  categories();
  protocols();
  initializing();
  forwarding();
  returns();
  swizzling();
  made_classes();
  read_classes();
  ivars();
  types();
  blocks();
  associated();
  images();
  rare();
  done();
}
