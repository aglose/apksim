// The input interface of iOS 16: the same elements, seen through protocols, and a queue of states.
#import "GC_Private.h"

@interface ApxGCSource : NSObject <GCPhysicalInputSource>
@end
@implementation ApxGCSource {
  GCControllerElement *_of;
}
@synthesize direction = _direction;
+ (NSSet *)of:(GCControllerElement *)e direction:(GCPhysicalInputSourceDirection)direction {
  ApxGCSource *s = [self new];
  s->_of = e->_collection ?: e;
  s->_direction = direction;
  return [NSSet setWithObject:s];
}
- (NSString *)elementLocalizedName { return _of.localizedName; }
- (NSString *)sfSymbolsName { return _of.sfSymbolsName; }
- (NSSet *)elementAliases { return _of.aliases; }
@end

// What an element's inputs share. `apxTell` calls the handlers if the value is another one than it told last.
@interface ApxGCInput : NSObject {
 @package
  GCControllerElement *_of;
  __weak id<GCPhysicalInputElement> _element;
  GCPhysicalInputSourceDirection _direction;
}
@property (readonly) NSTimeInterval lastValueTimestamp;
@end
@implementation ApxGCInput
+ (instancetype)of:(GCControllerElement *)e in:(id<GCPhysicalInputElement>)element {
  ApxGCInput *i = [self new];
  i->_of = e;
  i->_element = element;
  return i;
}
- (BOOL)canWrap { return NO; }
- (BOOL)isAnalog { return _of.analog; }
- (NSTimeInterval)lastValueLatency { return 0; }
- (NSSet *)sources { return [ApxGCSource of:_of direction:_direction]; }
- (void)apxTell { _lastValueTimestamp = NSProcessInfo.processInfo.systemUptime; }
@end
@interface ApxGCLinear : ApxGCInput <GCLinearInput, GCPressedStateInput, GCTouchedStateInput>
@end
@implementation ApxGCLinear {
  float _told;
  BOOL _toldTouch;
}
@synthesize valueDidChangeHandler = _valueDidChangeHandler, pressedDidChangeHandler = _pressedDidChangeHandler, touchedDidChangeHandler = _touchedDidChangeHandler;
@dynamic canWrap, analog, sources, lastValueTimestamp, lastValueLatency;
#define B ((GCControllerButtonInput *)_of)
- (float)value { return B.value; }
- (BOOL)isPressed { return B.pressed; }
- (BOOL)isTouched { return B.touched; }
- (NSTimeInterval)lastPressedStateTimestamp { return self.lastValueTimestamp; }
- (NSTimeInterval)lastPressedStateLatency { return 0; }
- (NSTimeInterval)lastTouchedStateTimestamp { return self.lastValueTimestamp; }
- (NSTimeInterval)lastTouchedStateLatency { return 0; }
- (id<GCPhysicalInputExtents>)physicalExtents { return nil; }
- (void)apxTell {
  float v = self.value, was = _told;
  BOOL t = self.touched, touch = t != _toldTouch;
  if (v == was && !touch) return;
  [super apxTell];
  _told = v;
  _toldTouch = t;
  id e = _element;
  if (touch && _touchedDidChangeHandler) _touchedDidChangeHandler(e, self, t);
  if (v != was && _valueDidChangeHandler) _valueDidChangeHandler(e, self, v);
  if ((v > 0) != (was > 0) && _pressedDidChangeHandler) _pressedDidChangeHandler(e, self, v > 0);
}
@end
@interface ApxGCAxis : ApxGCInput <GCAxisInput>
@end
@implementation ApxGCAxis {
  float _told;
}
@synthesize valueDidChangeHandler = _valueDidChangeHandler;
@dynamic canWrap, analog, sources, lastValueTimestamp, lastValueLatency;
- (float)value { return ((GCControllerAxisInput *)_of).value; }
- (void)apxTell {
  if (self.value == _told) return;
  [super apxTell];
  _told = self.value;
  if (_valueDidChangeHandler) _valueDidChangeHandler(_element, self, _told);
}
@end
@interface ApxGCAxes : ApxGCInput <GCAxis2DInput>
@end
@implementation ApxGCAxes {
  GCPoint2 _told;
}
@synthesize valueDidChangeHandler = _valueDidChangeHandler;
@dynamic canWrap, analog, sources, lastValueTimestamp, lastValueLatency;
- (GCPoint2)value {
  GCControllerDirectionPad *p = (id)_of;
  return GCPoint2Make(p.xAxis.value, p.yAxis.value);
}
- (void)apxTell {
  GCPoint2 v = self.value;
  if (GCPoint2Equal(v, _told)) return;
  [super apxTell];
  _told = v;
  if (_valueDidChangeHandler) _valueDidChangeHandler(_element, self, v);
}
@end

@interface ApxGCWrapped : NSObject <GCPhysicalInputElement> {
 @package
  GCControllerElement *_of;
  NSArray<ApxGCInput *> *_inputs;
}
@end
@implementation ApxGCWrapped
- (instancetype)initApxElement:(GCControllerElement *)e {
  if ((self = [super init])) _of = e;
  return self;
}
- (NSString *)localizedName { return _of.localizedName; }
- (NSString *)sfSymbolsName { return _of.sfSymbolsName; }
- (NSSet *)aliases { return _of.aliases; }
@end
@interface ApxGCButton : ApxGCWrapped <GCButtonElement>
@end
@implementation ApxGCButton
- (instancetype)initApxElement:(GCControllerElement *)e {
  if ((self = [super initApxElement:e])) _inputs = @[ [ApxGCLinear of:e in:self] ];
  return self;
}
- (id<GCTouchedStateInput>)touchedInput { return (id)_inputs[0]; }
- (id<GCLinearInput, GCPressedStateInput>)pressedInput { return (id)_inputs[0]; }
- (id<GCLinearInput>)forceInput { return nil; }
@end
@interface ApxGCPad : ApxGCWrapped <GCDirectionPadElement>
@end
@implementation ApxGCPad
- (instancetype)initApxElement:(GCControllerElement *)e {
  if ((self = [super initApxElement:e])) {
    GCControllerDirectionPad *p = (id)e;
    _inputs = @[ [ApxGCLinear of:p.left in:self], [ApxGCLinear of:p.right in:self], [ApxGCLinear of:p.up in:self], [ApxGCLinear of:p.down in:self],
                 [ApxGCAxis of:p.xAxis in:self], [ApxGCAxis of:p.yAxis in:self], [ApxGCAxes of:p in:self] ];
    GCPhysicalInputSourceDirection ways[] = {GCPhysicalInputSourceDirectionLeft, GCPhysicalInputSourceDirectionRight, GCPhysicalInputSourceDirectionUp, GCPhysicalInputSourceDirectionDown};
    for (int i = 0; i < 4; i++) _inputs[i]->_direction = ways[i];
  }
  return self;
}
- (id<GCLinearInput, GCPressedStateInput>)left { return (id)_inputs[0]; }
- (id<GCLinearInput, GCPressedStateInput>)right { return (id)_inputs[1]; }
- (id<GCLinearInput, GCPressedStateInput>)up { return (id)_inputs[2]; }
- (id<GCLinearInput, GCPressedStateInput>)down { return (id)_inputs[3]; }
- (id<GCAxisInput>)xAxis { return (id)_inputs[4]; }
- (id<GCAxisInput>)yAxis { return (id)_inputs[5]; }
- (id<GCAxis2DInput>)xyAxes { return (id)_inputs[6]; }
@end

@interface GCPhysicalInputElementCollection ()
- (instancetype)initApxElements:(NSDictionary *)byName;
@end
@implementation GCPhysicalInputElementCollection {
  NSDictionary *_byName;
}
- (instancetype)initApxElements:(NSDictionary *)byName {
  if ((self = [super init])) _byName = byName;
  return self;
}
- (NSEnumerator *)elementEnumerator { return _byName.objectEnumerator; }
- (NSUInteger)count { return _byName.count; }
- (id)objectForKeyedSubscript:(id)key { return key ? _byName[key] : nil; }
- (id)elementForAlias:(id)alias { return self[alias]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id __unsafe_unretained[])buffer count:(NSUInteger)n {
  return [_byName countByEnumeratingWithState:state objects:buffer count:n];  // the names, as of a dictionary
}
@end

@implementation GCControllerInputState
- (instancetype)initApxProfile:(GCPhysicalInputProfile *)profile {
  if (!(self = [super init])) return nil;
  _profile = profile;
  _wrapped = [NSMutableDictionary dictionary];
  for (GCControllerElement *e in profile->_top) {
    Class kind = [e isKindOfClass:[GCControllerDirectionPad class]] ? [ApxGCPad class] : [ApxGCButton class];
    _wrapped[e->_name] = [[kind alloc] initApxElement:e];
  }
  return self;
}
- (id<GCDevice>)device { return _profile.device; }
- (NSTimeInterval)lastEventTimestamp { return _profile.lastEventTimestamp; }
- (NSTimeInterval)lastEventLatency { return 0; }
- (id<GCPhysicalInputElement>)objectForKeyedSubscript:(NSString *)key { return key ? _wrapped[key] : nil; }
- (GCPhysicalInputElementCollection *)_apxOf:(Class)kind {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (NSString *name in _wrapped) if ([(id)_wrapped[name] isKindOfClass:kind]) d[name] = _wrapped[name];
  return [[GCPhysicalInputElementCollection alloc] initApxElements:d];
}
- (GCPhysicalInputElementCollection *)elements { return [self _apxOf:[ApxGCWrapped class]]; }
- (GCPhysicalInputElementCollection *)buttons { return [self _apxOf:[ApxGCButton class]]; }
- (GCPhysicalInputElementCollection *)dpads { return [self _apxOf:[ApxGCPad class]]; }
- (GCPhysicalInputElementCollection *)axes { return [self _apxOf:Nil]; }
- (GCPhysicalInputElementCollection *)switches { return [self _apxOf:Nil]; }
@end
@interface ApxGCQueuedState : GCControllerInputState <GCDevicePhysicalInputStateDiff> {
 @package
  NSString *_changed;
}
@end
@implementation ApxGCQueuedState
- (GCDevicePhysicalInputElementChange)changeForElement:(id<GCPhysicalInputElement>)element {
  NSString *name = element.aliases.anyObject;
  return !name || !_wrapped[name] ? GCDevicePhysicalInputElementUnknownChange
         : [name isEqualToString:_changed] ? GCDevicePhysicalInputElementChanged : GCDevicePhysicalInputElementNoChange;
}
- (NSEnumerator *)changedElements { return @[ _wrapped[_changed] ].objectEnumerator; }
@end

@implementation GCControllerLiveInput {
  NSMutableArray<ApxGCQueuedState *> *_states;
  NSInteger _depth;
}
@synthesize inputStateAvailableHandler = _inputStateAvailableHandler, elementValueDidChangeHandler = _elementValueDidChangeHandler, queue = _queue;
@dynamic device;
- (instancetype)initApxProfile:(GCPhysicalInputProfile *)profile {
  if ((self = [super initApxProfile:profile])) {
    _states = [NSMutableArray array];
    _depth = 1;
  }
  return self;
}
- (NSInteger)inputStateQueueDepth {
  @synchronized(_states) { return _depth; }
}
- (void)setInputStateQueueDepth:(NSInteger)depth {
  @synchronized(_states) { _depth = MIN(MAX(depth, 1), 1000); }
}
- (GCControllerLiveInput *)unmappedInput { return nil; }  // nothing is mapped to something else
- (GCControllerInputState *)capture { return [[GCControllerInputState alloc] initApxProfile:[_profile capture]]; }
- (GCControllerInputState<GCDevicePhysicalInputStateDiff> *)nextInputState {
  @synchronized(_states) {
    ApxGCQueuedState *s = _states.firstObject;
    if (s) [_states removeObjectAtIndex:0];
    return s;
  }
}
- (void)_apxTell:(NSString *)name {
  ApxGCWrapped *w = (id)_wrapped[name];
  for (ApxGCInput *i in w->_inputs) [i apxTell];
  if (_elementValueDidChangeHandler) _elementValueDidChangeHandler(self, w);
  if (_inputStateAvailableHandler) _inputStateAvailableHandler(self);
}
- (void)_apxChanged:(GCControllerElement *)element {
  NSString *name = element->_name;
  @synchronized(_states) {
    ApxGCQueuedState *s = [[ApxGCQueuedState alloc] initApxProfile:[_profile capture]];
    s->_changed = name;
    [_states addObject:s];
    while ((NSInteger)_states.count > _depth) [_states removeObjectAtIndex:0];
  }
  dispatch_queue_t q = _queue;
  if (q) dispatch_async(q, ^{ [self _apxTell:name]; });
  else [self _apxTell:name];
}
@end
