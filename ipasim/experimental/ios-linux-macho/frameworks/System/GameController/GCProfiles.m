// The elements of each kind of device.
#import "GC_Private.h"
#import "GCKeys.h"

static NSString *symbol(NSString *name) {
  return @{@"Button A" : @"a.circle", @"Button B" : @"b.circle", @"Button X" : @"x.circle", @"Button Y" : @"y.circle", @"Direction Pad" : @"dpad",
           @"Left Thumbstick" : @"l.joystick", @"Right Thumbstick" : @"r.joystick", @"Left Shoulder" : @"l1.rectangle.roundedbottom",
           @"Right Shoulder" : @"r1.rectangle.roundedbottom", @"Left Trigger" : @"l2.rectangle.roundedtop", @"Right Trigger" : @"r2.rectangle.roundedtop",
           @"Button Menu" : @"line.horizontal.3.circle", @"Button Options" : @"ellipsis.circle"}[name];
}
GCControllerElement *ApxGCElement(GCPhysicalInputProfile *p, Class kind, NSString *name, BOOL analog) {
  GCControllerElement *e = [kind new];
  e->_name = name;
  e->_aliases = [NSSet setWithObject:name];
  e->_analog = analog;
  e->_profile = p;
  e.localizedName = e.unmappedLocalizedName = name;
  e.sfSymbolsName = e.unmappedSfSymbolsName = symbol(name);
  if ([e isKindOfClass:[GCControllerDirectionPad class]]) [(id)e _apxMake];
  p->_named[name] = e;
  [p->_top addObject:e];
  return e;
}
#define BUTTON(name) (GCControllerButtonInput *)ApxGCElement(self, [GCControllerButtonInput class], name, NO)
#define TRIGGER(kind, name) (kind *)ApxGCElement(self, [kind class], name, YES)
#define PAD(name, isAnalog) (GCControllerDirectionPad *)ApxGCElement(self, [GCControllerDirectionPad class], name, isAnalog)

@implementation GCPhysicalInputProfile
@synthesize device = _device, lastEventTimestamp = _lastEventTimestamp;
+ (instancetype)_apxOf:(id<GCDevice>)device full:(BOOL)full {
  GCPhysicalInputProfile *p = [self new];
  p->_device = device;
  p->_full = full;
  p->_named = [NSMutableDictionary dictionary];
  p->_top = [NSMutableArray array];
  [p _apxBuild];
  return p;
}
- (void)_apxBuild {}
- (void)_apxTell:(GCControllerElement *)element {
  if (_valueDidChangeHandler) _valueDidChangeHandler(self, element);
}
// Those of a kind: with a name of their own, or all.
- (NSDictionary *)_apxNamed:(Class)kind {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (NSString *name in _named) if ([_named[name] isKindOfClass:kind]) d[name] = _named[name];
  return d;
}
- (NSSet *)_apxAll:(Class)kind {
  NSMutableSet *all = [NSMutableSet set];
  for (GCControllerElement *e in _top) {
    if ([e isKindOfClass:kind]) [all addObject:e];
    if ([e isKindOfClass:[GCControllerDirectionPad class]])
      for (GCControllerElement *part in [(id)e _apxParts]) if ([part isKindOfClass:kind]) [all addObject:part];
  }
  return all;
}
- (NSDictionary *)elements { return [_named copy] ?: @{}; }
- (NSDictionary *)buttons { return [self _apxNamed:[GCControllerButtonInput class]]; }
- (NSDictionary *)axes { return [self _apxNamed:[GCControllerAxisInput class]]; }
- (NSDictionary *)dpads { return [self _apxNamed:[GCControllerDirectionPad class]]; }
- (NSDictionary *)touchpads { return [self _apxNamed:[GCControllerTouchpad class]]; }
- (NSSet *)allElements { return [self _apxAll:[GCControllerElement class]]; }
- (NSSet *)allButtons { return [self _apxAll:[GCControllerButtonInput class]]; }
- (NSSet *)allAxes { return [self _apxAll:[GCControllerAxisInput class]]; }
- (NSSet *)allDpads { return [self _apxAll:[GCControllerDirectionPad class]]; }
- (NSSet *)allTouchpads { return [self _apxAll:[GCControllerTouchpad class]]; }
- (GCControllerElement *)objectForKeyedSubscript:(NSString *)key { return key ? _named[key] : nil; }
- (instancetype)capture {
  GCPhysicalInputProfile *p = [self.class _apxOf:_device full:_full];
  p->_free = YES;
  [p setStateFromPhysicalInput:self];
  p->_lastEventTimestamp = _lastEventTimestamp;
  return p;
}
- (void)setStateFromPhysicalInput:(GCPhysicalInputProfile *)other {
  if (!_free) return;
  for (NSString *name in _named) {
    GCControllerElement *from = other->_named[name];
    if ([from isKindOfClass:_named[name].class] || [_named[name] isKindOfClass:from.class]) [_named[name] _apxPut:[from _apxState]];
  }
}
- (BOOL)hasRemappedElements { return NO; }
- (NSString *)mappedElementAliasForPhysicalInputName:(NSString *)name { return name; }
- (NSSet<NSString *> *)mappedPhysicalInputNamesForElementAlias:(NSString *)alias { return [NSSet setWithObject:alias]; }
@end

@implementation GCExtendedGamepad
- (GCController *)controller { return (GCController *)self.device; }
- (Class)_apxTrigger { return [GCControllerButtonInput class]; }
- (void)_apxBuild {
  _buttonA = BUTTON(GCInputButtonA);
  _buttonB = BUTTON(GCInputButtonB);
  _buttonX = BUTTON(GCInputButtonX);
  _buttonY = BUTTON(GCInputButtonY);
  _leftShoulder = BUTTON(GCInputLeftShoulder);
  _rightShoulder = BUTTON(GCInputRightShoulder);
  _leftTrigger = (id)ApxGCElement(self, [self _apxTrigger], GCInputLeftTrigger, YES);
  _rightTrigger = (id)ApxGCElement(self, [self _apxTrigger], GCInputRightTrigger, YES);
  _buttonMenu = BUTTON(GCInputButtonMenu);
  _buttonOptions = BUTTON(GCInputButtonOptions);
  _buttonHome = BUTTON(GCInputButtonHome);
  _dpad = PAD(GCInputDirectionPad, NO);
  _leftThumbstick = PAD(GCInputLeftThumbstick, YES);
  _rightThumbstick = PAD(GCInputRightThumbstick, YES);
  _leftThumbstickButton = BUTTON(GCInputLeftThumbstickButton);
  _rightThumbstickButton = BUTTON(GCInputRightThumbstickButton);
}
- (void)_apxTell:(GCControllerElement *)element {
  [super _apxTell:element];
  if (_valueChangedHandler) _valueChangedHandler(self, element);
}
- (void)setStateFromExtendedGamepad:(GCExtendedGamepad *)other { [self setStateFromPhysicalInput:other]; }
@end
@implementation GCDualShockGamepad
- (void)_apxBuild {
  [super _apxBuild];
  _touchpadButton = BUTTON(GCInputDualShockTouchpadButton);
  _touchpadPrimary = PAD(GCInputDualShockTouchpadOne, YES);
  _touchpadSecondary = PAD(GCInputDualShockTouchpadTwo, YES);
}
@end
@implementation GCDualSenseGamepad
@dynamic leftTrigger, rightTrigger;
- (Class)_apxTrigger { return [GCDualSenseAdaptiveTrigger class]; }
- (void)_apxBuild {
  [super _apxBuild];
  _touchpadButton = BUTTON(GCInputDualShockTouchpadButton);
  _touchpadPrimary = PAD(GCInputDualShockTouchpadOne, YES);
  _touchpadSecondary = PAD(GCInputDualShockTouchpadTwo, YES);
}
@end
@implementation GCXboxGamepad
- (void)_apxBuild {
  [super _apxBuild];
  if (!_full) return;
  _paddleButton1 = BUTTON(GCInputXboxPaddleOne);
  _paddleButton2 = BUTTON(GCInputXboxPaddleTwo);
  _paddleButton3 = BUTTON(GCInputXboxPaddleThree);
  _paddleButton4 = BUTTON(GCInputXboxPaddleFour);
  _buttonShare = BUTTON(GCInputButtonShare);
}
@end
@implementation GCMicroGamepad
- (GCController *)controller { return (GCController *)self.device; }
- (void)_apxBuild {
  _buttonA = BUTTON(GCInputMicroGamepadButtonA);
  _buttonX = BUTTON(GCInputMicroGamepadButtonX);
  _buttonMenu = BUTTON(GCInputMicroGamepadButtonMenu);
  _dpad = PAD(GCInputMicroGamepadDpad, YES);
}
- (void)_apxTell:(GCControllerElement *)element {
  [super _apxTell:element];
  if (_valueChangedHandler) _valueChangedHandler(self, element);
}
- (void)setStateFromMicroGamepad:(GCMicroGamepad *)other { [self setStateFromPhysicalInput:other]; }
@end
@implementation GCDirectionalGamepad
@end
@implementation GCGamepad
- (GCController *)controller { return (GCController *)self.device; }
- (void)_apxBuild {
  _buttonA = BUTTON(GCInputButtonA);
  _buttonB = BUTTON(GCInputButtonB);
  _buttonX = BUTTON(GCInputButtonX);
  _buttonY = BUTTON(GCInputButtonY);
  _leftShoulder = BUTTON(GCInputLeftShoulder);
  _rightShoulder = BUTTON(GCInputRightShoulder);
  _dpad = PAD(GCInputDirectionPad, NO);
}
- (void)_apxTell:(GCControllerElement *)element {
  [super _apxTell:element];
  if (_valueChangedHandler) _valueChangedHandler(self, element);
}
@end

@implementation GCKeyboardInput {
  NSMutableDictionary<NSNumber *, GCControllerButtonInput *> *_byCode;
}
- (void)_apxBuild {
  _byCode = [NSMutableDictionary dictionary];
#define K(code, name, usage) _byCode[@(usage)] = BUTTON(GCKey##name);
  APX_GC_KEYS(K)
}
- (void)_apxTell:(GCControllerElement *)element {
  [super _apxTell:element];
  GCControllerButtonInput *key = (id)element;
  if (_keyChangedHandler) _keyChangedHandler(self, key, (GCKeyCode)[[_byCode allKeysForObject:key].firstObject integerValue], key.pressed);
}
- (BOOL)isAnyKeyPressed {
  for (GCControllerButtonInput *b in _byCode.objectEnumerator) if (b.pressed) return YES;
  return NO;
}
- (GCControllerButtonInput *)buttonForKeyCode:(GCKeyCode)code { return _byCode[@(code)]; }
@end
@implementation GCMouseInput
- (void)_apxBuild {
  _leftButton = BUTTON(@"Left Button");
  _rightButton = BUTTON(@"Right Button");
  _middleButton = BUTTON(@"Middle Button");
  _scroll = (GCDeviceCursor *)ApxGCElement(self, [GCDeviceCursor class], @"Scroll", YES);
}
- (NSArray<GCControllerButtonInput *> *)auxiliaryButtons { return nil; }
@end
