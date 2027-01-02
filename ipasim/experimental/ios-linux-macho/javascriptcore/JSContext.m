// JSContext, JSVirtualMachine and JSManagedValue.
#import "Private.h"

void (^const default_handler)(JSContext *, JSValue *) = ^(JSContext *context, JSValue *exception) { context.exception = exception; };

static void release_object(void *object) { CFRelease(object); }
static void state_release(void *state) { CFRelease(state); }
__attribute__((constructor)) static void setup(void) {
  jsc_release = release_object;
  jsc_state_release = state_release;
  jsc_created = APXLocale;
}

JSValue *APXRun(JSContext *context, JSValueRef (^work)(JSContextRef, JSValueRef *)) {
  if (!context) return nil;
  JSValue *result, *error;
  {
    SCOPE scope;
    jsc_begin(context.JSGlobalContextRef, &scope);
    JSValueRef e = NULL, v = work(scope.ctx, &e);
    if (e) { error = APXValue(context, e); v = JSValueMakeUndefined(scope.ctx); }
    result = APXValue(context, v);
  }
  if (error) [context _apxHandle:error];
  return result;
}

@implementation JSContext {
  @package
  JSGlobalContextRef _ref;
  JSVirtualMachine *_machine;
  JSValueRef _exception;  // not a JSValue, which would hold the context
  void (^_handler)(JSContext *, JSValue *);
}
- (instancetype)init { return [self initWithVirtualMachine:[[JSVirtualMachine alloc] init]]; }
- (instancetype)initWithVirtualMachine:(JSVirtualMachine *)machine {
  if (!(self = [super init])) return nil;
  _machine = machine ?: [[JSVirtualMachine alloc] init];
  _ref = JSGlobalContextCreateInGroup(_machine._apxGroup, NULL);
  _handler = default_handler;
  jsc_slot_set(&jsc_context_data(_ref)->context, (__bridge void *)self);
  return self;
}
JSContext *APXContextFor(JSContextRef ctx) {
  SCOPE scope;
  jsc_begin(ctx, &scope);
  JSCContextData *data = jsc_context_data(ctx);
  JSContext *there = (__bridge_transfer JSContext *)jsc_slot_get(&data->context);
  if (there) return there;
  // The context comes from the C API, or a JSContext for it is gone.
  void **group = jsc_group_data(JSContextGetGroup(ctx));
  JSVirtualMachine *machine = (__bridge_transfer JSVirtualMachine *)jsc_slot_get(group);
  JSContext *context = [JSContext alloc];
  context->_machine = machine ?: [[JSVirtualMachine alloc] _initApxWithGroup:JSContextGetGroup(ctx)];
  context->_ref = JSGlobalContextRetain((JSGlobalContextRef)ctx);
  context->_handler = default_handler;
  jsc_slot_set(&data->context, (__bridge void *)context);
  return context;
}
- (void)dealloc {
  if (!_ref) return;
  jsc_lock(_machine._apxGroup);
  jsc_slot_leave(&jsc_context_data(_ref)->context, (__bridge void *)self);
  JSValueUnprotect(_ref, _exception);
  JSGlobalContextRelease(_ref);
  jsc_unlock(_machine._apxGroup);
}
- (JSVirtualMachine *)virtualMachine { return _machine; }
- (JSValue *)globalObject { return APXRun(self, ^(JSContextRef ctx, JSValueRef *e) { return (JSValueRef)JSContextGetGlobalObject(ctx); }); }
- (JSValue *)evaluateScript:(NSString *)script { return [self evaluateScript:script withSourceURL:nil]; }
// UNDOCUMENTED what it gives after an exception: `undefined`.
- (JSValue *)evaluateScript:(NSString *)script withSourceURL:(NSURL *)sourceURL {
  return APXRun(self, ^(JSContextRef ctx, JSValueRef *e) {
    JSStringRef text = JSStringCreateWithCFString((__bridge CFStringRef)(script ?: @"")), url = sourceURL ? JSStringCreateWithCFString((__bridge CFStringRef)sourceURL.absoluteString) : NULL;
    JSValueRef v = JSEvaluateScript(ctx, text, NULL, url, 1, e);
    JSStringRelease(text);
    if (url) JSStringRelease(url);
    return v;
  });
}
- (JSValue *)exception {
  SCOPE scope;
  jsc_begin(_ref, &scope);
  return APXValue(self, _exception);
}
- (void)setException:(JSValue *)exception {
  SCOPE scope;
  jsc_begin(_ref, &scope);
  JSValueRef old = _exception;
  _exception = exception ? APXToJS(self, exception) : NULL;
  JSValueProtect(_ref, _exception);
  JSValueUnprotect(_ref, old);
}
- (void (^)(JSContext *, JSValue *))exceptionHandler { @synchronized(self) { return _handler; } }
- (void)setExceptionHandler:(void (^)(JSContext *, JSValue *))handler { @synchronized(self) { _handler = [handler copy]; } }
- (void)_apxHandle:(JSValue *)exception {
  void (^handler)(JSContext *, JSValue *) = self.exceptionHandler;
  if (handler) handler(self, exception);
}
- (NSString *)name {
  JSStringRef name = JSGlobalContextCopyName(_ref);
  NSString *s = name ? CFBridgingRelease(JSStringCopyCFString(NULL, name)) : nil;
  if (name) JSStringRelease(name);
  return s;
}
- (void)setName:(NSString *)name {
  JSStringRef s = name ? JSStringCreateWithCFString((__bridge CFStringRef)name) : NULL;
  JSGlobalContextSetName(_ref, s);
  if (s) JSStringRelease(s);
}
- (BOOL)isInspectable { return JSGlobalContextIsInspectable(_ref); }
- (void)setInspectable:(BOOL)inspectable { JSGlobalContextSetInspectable(_ref, inspectable); }

// ---- Callbacks ----
typedef struct Frame { JSContextRef ctx; JSValueRef callee, thisValue; size_t argc; const JSValueRef *argv; struct Frame *up; } Frame;
static __thread Frame *frame;
JSValueRef APXCallback(JSContext *context, JSValueRef callee, JSValueRef thisValue, size_t argc, const JSValueRef *argv, void (^call)(void)) {
  Frame now = {context->_ref, callee, thisValue, argc, argv, frame};
  // "The context preserves the prior value of this property and then sets its value to nil. After the callback has completed, the context
  // reads the new value ... After reading the property, the context restores the prior value."
  JSValueRef before = context->_exception;
  context->_exception = NULL;
  frame = &now;
  bool ours = jsc_app_begin(now.ctx);
  call();
  jsc_app_end(now.ctx, ours);
  frame = now.up;
  JSValueRef thrown = context->_exception;
  context->_exception = before;
  jsc_keep_for_now(now.ctx, thrown);
  JSValueUnprotect(now.ctx, thrown);
  return thrown;
}
+ (JSContext *)currentContext { return frame ? APXContextFor(frame->ctx) : nil; }
+ (JSValue *)currentCallee { return frame && frame->callee ? APXValue(APXContextFor(frame->ctx), frame->callee) : nil; }
+ (JSValue *)currentThis { return frame ? APXValue(APXContextFor(frame->ctx), frame->thisValue) : nil; }
+ (NSArray *)currentArguments {
  if (!frame) return nil;
  NSMutableArray *all = [NSMutableArray array];
  for (size_t i = 0; i < frame->argc; i++) [all addObject:APXValue(APXContextFor(frame->ctx), frame->argv[i])];
  return all;
}
@end

@implementation JSContext (SubscriptSupport)
// Apple's text says `nil` for a name that is not there, but also that the name is looked up "in JavaScript", as for JSValue's method of the
// same name, where it is `undefined`. UNDOCUMENTED which holds: `undefined` here, which cannot stop an app in Swift.
- (JSValue *)objectForKeyedSubscript:(id)key { return self.globalObject[key]; }
- (void)setObject:(id)object forKeyedSubscript:(NSObject<NSCopying> *)key { self.globalObject[key] = object; }
@end
@implementation JSContext (JSContextRefSupport)
+ (JSContext *)contextWithJSGlobalContextRef:(JSGlobalContextRef)ref { return ref ? APXContextFor(ref) : nil; }
- (JSGlobalContextRef)JSGlobalContextRef { return _ref; }
@end

// ---- Managed references ----
// "If an Objective-C or Swift object is reachable from within the JavaScript runtime, all managed references transitively reachable from it as
// recorded using addManagedReference:withOwner: are scanned by the garbage collector." Each owner has an entry. Once its wrapper, or a
// wrapped owner above it, exists, it has a node in the engine's heap as well, which holds the values of what it owns and the nodes of that.
@class APXOwner;
@interface APXOwned : NSObject {
  @public
  const void *object;  // to know it by
  __weak id there;
  NSUInteger count;
  JSValueRef held;  // what the owner's node holds for it, by that alone
}
@end
@implementation APXOwned
@end
@interface APXOwner : NSObject {
  @public
  __weak id owner;
  JSObjectRef node;  // cleared when it ends
  NSMutableDictionary<NSValue *, APXOwned *> *owned;  // by the object
}
@end
@implementation APXOwner
@end

@interface JSManagedValue () {
  @public
  __weak JSContext *_context;
  __weak JSVirtualMachine *_machine;
  JSValueRef _ref;   // protected, or without need of that
  JSObjectRef _weak;  // for an object: a WeakRef, protected
  NSMutableArray<APXOwner *> *_owners;  // under the lock of the virtual machine
}
@end

@implementation JSVirtualMachine {
  JSContextGroupRef _group;
  @public
  NSMutableDictionary<NSValue *, APXOwner *> *_owners;
  NSUInteger _look;
}
- (instancetype)init {
  JSContextGroupRef group = JSContextGroupCreate();
  self = [self _initApxWithGroup:group];
  JSContextGroupRelease(group);
  return self;
}
- (instancetype)_initApxWithGroup:(JSContextGroupRef)group {
  if (!(self = [super init])) return nil;
  _group = JSContextGroupRetain(group);
  _owners = [NSMutableDictionary dictionary];
  jsc_lock(group);
  jsc_slot_set(jsc_group_data(group), (__bridge void *)self);
  jsc_unlock(group);
  return self;
}
- (void)dealloc {
  if (!_group) return;
  jsc_lock(_group);
  jsc_slot_leave(jsc_group_data(_group), (__bridge void *)self);
  jsc_unlock(_group);
  JSContextGroupRelease(_group);
}
- (JSContextGroupRef)_apxGroup { return _group; }

static NSValue *key_of(const void *object) { return [NSValue valueWithPointer:object]; }
static JSObjectRef node_of(JSVirtualMachine *vm, JSContextRef ctx, APXOwner *entry);
static APXOwner *entry_of(JSVirtualMachine *vm, id owner, BOOL make) {
  NSValue *key = key_of((__bridge void *)owner);
  APXOwner *entry = vm->_owners[key];
  if (entry && entry->owner == owner) return entry;
  if (!make) return nil;
  if (vm->_owners.count >= vm->_look) {  // for those whose owner is gone
    for (NSValue *k in vm->_owners.allKeys) if (!vm->_owners[k]->owner && !vm->_owners[k]->node) [vm->_owners removeObjectForKey:k];
    vm->_look = vm->_owners.count * 2 + 16;
  }
  entry = [[APXOwner alloc] init];  // also for another object at the place of one that is gone
  entry->owner = owner;
  entry->owned = [NSMutableDictionary dictionary];
  vm->_owners[key] = entry;
  return entry;
}
static JSValueRef managed_ref(JSManagedValue *managed, JSContextRef ctx) { return managed->_weak ? jsc_weak_get(ctx, managed->_weak) : managed->_ref; }
static void hold(JSVirtualMachine *vm, JSContextRef ctx, APXOwner *entry, APXOwned *owned, id object) {
  if (owned->held || !entry->node || !object) return;
  owned->held = [object isKindOfClass:[JSManagedValue class]] ? managed_ref(object, ctx) : node_of(vm, ctx, entry_of(vm, object, YES));
  if (owned->held) jsc_node_add(ctx, entry->node, owned->held);
}
static JSObjectRef node_of(JSVirtualMachine *vm, JSContextRef ctx, APXOwner *entry) {
  if (entry->node) return entry->node;
  for (NSValue *key in entry->owned) entry->owned[key]->held = NULL;  // of a node before
  JSObjectRef node = jsc_node_make(ctx, &entry->node, (__bridge_retained void *)entry);
  for (APXOwned *o in entry->owned.allValues) hold(vm, ctx, entry, o, o->there);
  return node;
}
static void attach(JSContextRef ctx, JSObjectRef wrapper, void *node) { jsc_wrapper_set_node(ctx, wrapper, node); }
void APXAttachManaged(JSContext *context, id object, JSObjectRef wrapper) {
  JSVirtualMachine *vm = context.virtualMachine;
  APXOwner *entry = vm->_owners.count ? entry_of(vm, object, NO) : nil;
  if (entry) jsc_wrapper_set_node(context.JSGlobalContextRef, wrapper, node_of(vm, context.JSGlobalContextRef, entry));
}
static void let_go(JSContextGroupRef group, APXOwner *entry, APXOwned *owned) {
  JSContextRef ctx = jsc_any_context(group);
  if (owned->held && entry->node && ctx) jsc_node_remove(ctx, entry->node, owned->held);
  owned->held = NULL;
  [entry->owned removeObjectForKey:key_of(owned->object)];
}
- (void)addManagedReference:(id)object withOwner:(id)owner {
  if (!object || !owner) return;
  jsc_lock(_group);
  JSContextRef ctx = jsc_any_context(_group);
  APXOwner *entry = entry_of(self, owner, YES);
  APXOwned *owned = entry->owned[key_of((__bridge void *)object)];
  if (owned && owned->there != object) { let_go(_group, entry, owned); owned = nil; }  // of one at the same place that is gone
  if (!owned) {
    owned = [[APXOwned alloc] init];
    owned->object = (__bridge void *)object;
    owned->there = object;
    entry->owned[key_of(owned->object)] = owned;
    if ([object isKindOfClass:[JSManagedValue class]]) {
      JSManagedValue *managed = object;
      if (!managed->_owners) managed->_owners = [NSMutableArray array];
      [managed->_owners addObject:entry];
    }
  }
  owned->count++;
  if (ctx) {
    SCOPE scope;
    jsc_begin(ctx, &scope);
    if (!entry->node && jsc_wrapper_exists(ctx, (__bridge void *)owner)) jsc_wrapper_in_group(ctx, (__bridge void *)owner, attach, node_of(self, ctx, entry));
    else hold(self, ctx, entry, owned, object);
  }
  jsc_unlock(_group);
}
- (void)removeManagedReference:(id)object withOwner:(id)owner {
  if (!object || !owner) return;
  jsc_lock(_group);
  APXOwner *entry = entry_of(self, owner, NO);
  APXOwned *owned = entry->owned[key_of((__bridge void *)object)];
  if (owned && !--owned->count) {
    let_go(_group, entry, owned);
    if ([object isKindOfClass:[JSManagedValue class]]) [((JSManagedValue *)object)->_owners removeObject:entry];
  }
  if (entry && !entry->owned.count && !entry->node) [_owners removeObjectForKey:key_of((__bridge void *)owner)];
  jsc_unlock(_group);
}
@end

@implementation JSManagedValue
+ (JSManagedValue *)managedValueWithValue:(JSValue *)value { return [[self alloc] initWithValue:value]; }
+ (JSManagedValue *)managedValueWithValue:(JSValue *)value andOwner:(id)owner {
  JSManagedValue *managed = [[self alloc] initWithValue:value];
  [value.context.virtualMachine addManagedReference:managed withOwner:owner];
  return managed;
}
- (instancetype)init { return [self initWithValue:nil]; }
- (instancetype)initWithValue:(JSValue *)value {
  if (!(self = [super init])) return nil;
  _context = value.context;
  _machine = _context.virtualMachine;
  if (!value) return self;
  SCOPE scope;
  jsc_begin(value.context.JSGlobalContextRef, &scope);
  JSValueRef ref = value.JSValueRef;
  if (JSValueIsObject(scope.ctx, ref)) {
    _weak = jsc_weak_make(scope.ctx, ref);
    // The engine frees an object with its last reference. On a device it is there until the next collection, and apps read the value before that.
    jsc_keep_for_now(scope.ctx, ref);
  } else {
    _ref = ref;
  }
  JSValueProtect(scope.ctx, _weak ?: _ref);
  return self;
}
- (JSValue *)value {
  JSContext *context = _context;
  if (!context || (!_weak && !_ref)) return nil;
  SCOPE scope;
  jsc_begin(context.JSGlobalContextRef, &scope);
  return APXValue(context, managed_ref(self, scope.ctx));
}
- (void)dealloc {
  JSVirtualMachine *machine = _machine;
  if (!machine) return;  // and with it all values
  JSContextGroupRef group = machine._apxGroup;
  jsc_lock(group);
  for (APXOwner *entry in _owners) {
    APXOwned *owned = entry->owned[key_of((__bridge void *)self)];
    if (owned) let_go(group, entry, owned);
  }
  jsc_unprotect_soon(group, _weak ?: _ref);
  jsc_unlock(group);
}
@end
