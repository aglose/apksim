// The devices, and the control command `gamepad`.
#import "GC_Private.h"

static NSMutableArray<GCController *> *gControllers;
static GCController *gCurrent;
static GCKeyboard *gKeyboard;
static GCMouse *gMouse;
static BOOL gBackground;
#define DEVICES @synchronized([GCController class])

static void post(NSString *name, id object) { [NSNotificationCenter.defaultCenter postNotificationName:name object:object]; }

void ApxGCChange(GCControllerElement *e, NSArray<NSNumber *> *state) {
  GCPhysicalInputProfile *p = e->_profile;
  id<GCDevice> device = p.device;
  if (!device) return;
  dispatch_async(device.handlerQueue, ^{
    NSArray *before = [e _apxState];
    [e _apxPut:state];
    if ([[e _apxState] isEqual:before]) return;
    p->_lastEventTimestamp = NSProcessInfo.processInfo.systemUptime;
    [e _apxTell:before];
    [p _apxTell:e];
    if (![(id)device isKindOfClass:[GCController class]]) return;
    GCController *c = (id)device;
    [c.input _apxChanged:e];
    if ([e->_name isEqualToString:GCInputButtonMenu] && ((GCControllerButtonInput *)e).pressed && c.controllerPausedHandler) c.controllerPausedHandler(c);
  });
}

@interface GCDeviceBattery ()
- (instancetype)initApxLevel:(float)level state:(GCDeviceBatteryState)state;
@end
@implementation GCDeviceBattery
- (instancetype)initApxLevel:(float)level state:(GCDeviceBatteryState)state {
  if ((self = [super init])) {
    _batteryLevel = level;
    _batteryState = state;
  }
  return self;
}
@end
@implementation GCDeviceHaptics
- (CHHapticEngine *)createEngineWithLocality:(GCHapticsLocality)locality { return nil; }
- (NSSet<NSString *> *)supportedLocalities { return [NSSet set]; }
@end
@implementation GCColor
- (instancetype)initWithRed:(float)red green:(float)green blue:(float)blue {
  if ((self = [super init])) {
    _red = red;
    _green = green;
    _blue = blue;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeFloat:_red forKey:@"red"];
  [coder encodeFloat:_green forKey:@"green"];
  [coder encodeFloat:_blue forKey:@"blue"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithRed:[coder decodeFloatForKey:@"red"] green:[coder decodeFloatForKey:@"green"] blue:[coder decodeFloatForKey:@"blue"]];
}
@end
@implementation GCDeviceLight
@end

@interface GCMotion () {
 @package
  __weak GCController *_controller;
  BOOL _free;
}
- (void)_apxCopy:(GCMotion *)other;
@end
@implementation GCMotion
- (instancetype)init {
  if ((self = [super init])) {
    _attitude = (GCQuaternion){0, 0, 0, 1};
    _gravity = (GCAcceleration){0, -1, 0};  // UNDOCUMENTED: of a controller that lies there
    _sensorsActive = YES;
  }
  return self;
}
- (BOOL)hasAttitude { return YES; }
- (BOOL)hasRotationRate { return YES; }
- (BOOL)hasAttitudeAndRotationRate { return YES; }
- (BOOL)hasGravityAndUserAcceleration { return YES; }
- (BOOL)sensorsRequireManualActivation { return NO; }
- (GCAcceleration)acceleration {
  return (GCAcceleration){_gravity.x + _userAcceleration.x, _gravity.y + _userAcceleration.y, _gravity.z + _userAcceleration.z};
}
- (void)_apxCopy:(GCMotion *)other {
  _attitude = other->_attitude;
  _rotationRate = other->_rotationRate;
  _gravity = other->_gravity;
  _userAcceleration = other->_userAcceleration;
}
- (void)setStateFromMotion:(GCMotion *)motion { if (_free) [self _apxCopy:motion]; }
- (void)setAttitude:(GCQuaternion)attitude { if (_free) _attitude = attitude; }
- (void)setRotationRate:(GCRotationRate)rate { if (_free) _rotationRate = rate; }
- (void)setGravity:(GCAcceleration)gravity { if (_free) _gravity = gravity; }
- (void)setUserAcceleration:(GCAcceleration)acceleration { if (_free) _userAcceleration = acceleration; }
- (void)setAcceleration:(GCAcceleration)all {  // the gravity stays
  if (_free) _userAcceleration = (GCAcceleration){all.x - _gravity.x, all.y - _gravity.y, all.z - _gravity.z};
}
@end

@implementation GCController {
  NSString *_category, *_vendor;
  GCMotion *_motion;
}
@synthesize handlerQueue = _handlerQueue, physicalInputProfile = _physicalInputProfile;
- (instancetype)initApxProfile:(GCPhysicalInputProfile *)profile category:(NSString *)category vendor:(NSString *)vendor {
  if (!(self = [super init])) return nil;
  _physicalInputProfile = profile;
  profile->_device = self;
  _category = category;
  _vendor = vendor;
  _handlerQueue = dispatch_get_main_queue();
  _input = [[GCControllerLiveInput alloc] initApxProfile:profile];
  _battery = [[GCDeviceBattery alloc] initApxLevel:1 state:GCDeviceBatteryStateDischarging];
  if ([category isEqual:GCProductCategoryDualShock4] || [category isEqual:GCProductCategoryDualSense]) {
    _light = [GCDeviceLight new];
    _light.color = [[GCColor alloc] initWithRed:0 green:0 blue:1];
    _motion = [GCMotion new];
    _motion->_controller = self;
  }
  return self;
}
+ (NSArray<GCController *> *)controllers {
  DEVICES { return [gControllers copy] ?: @[]; }
}
+ (GCController *)current {
  DEVICES { return gCurrent; }
}
+ (BOOL)shouldMonitorBackgroundEvents { return gBackground; }
+ (void)setShouldMonitorBackgroundEvents:(BOOL)should { gBackground = should; }
+ (void)startWirelessControllerDiscoveryWithCompletionHandler:(void (^)(void))completion {
  if (completion) ApxOnMain(completion);  // there is nothing to pair with
}
+ (void)stopWirelessControllerDiscovery {}
- (void)_apxUsed {
  GCController *before;
  DEVICES {
    if (gCurrent == self) return;
    before = gCurrent;
    gCurrent = self;
  }
  if (before) post(GCControllerDidStopBeingCurrentNotification, before);
  post(GCControllerDidBecomeCurrentNotification, self);
}
void ApxGCConnect(GCController *c, BOOL connect) {
  if (connect) {
    DEVICES {
      if (!gControllers) gControllers = [NSMutableArray array];
      [gControllers addObject:c];
    }
    post(GCControllerDidConnectNotification, c);
    [c _apxUsed];
    return;
  }
  BOOL current;
  DEVICES {
    if (![gControllers containsObject:c]) return;
    [gControllers removeObject:c];
    current = gCurrent == c;
    if (current) gCurrent = nil;
  }
  if (current) post(GCControllerDidStopBeingCurrentNotification, c);
  post(GCControllerDidDisconnectNotification, c);
}
- (NSString *)vendorName { return _vendor; }
- (NSString *)productCategory { return _category; }
- (BOOL)isAttachedToDevice { return NO; }
- (GCExtendedGamepad *)extendedGamepad { return [_physicalInputProfile isKindOfClass:[GCExtendedGamepad class]] ? (id)_physicalInputProfile : nil; }
- (GCMicroGamepad *)microGamepad { return [_physicalInputProfile isKindOfClass:[GCMicroGamepad class]] ? (id)_physicalInputProfile : nil; }
- (GCGamepad *)gamepad { return nil; }  // nobody has the kind without thumbsticks
- (GCMotion *)motion { return _motion; }
- (GCDeviceHaptics *)haptics { return nil; }
- (void)_apxBattery:(GCDeviceBattery *)battery { _battery = battery; }
+ (GCController *)_apxSnapshot:(GCPhysicalInputProfile *)profile of:(GCController *)c {
  profile->_free = YES;
  GCController *s = [[GCController alloc] initApxProfile:profile category:c ? c->_category : GCProductCategoryMFi vendor:c ? c->_vendor : nil];
  s->_snapshot = YES;
  if (c) {
    s->_playerIndex = c->_playerIndex;
    s->_battery = c->_battery;
  }
  if (!c || c->_motion) {
    if (!s->_motion) s->_motion = [GCMotion new];
    s->_motion->_controller = s;
    s->_motion->_free = YES;
    if (c) [s->_motion _apxCopy:c->_motion];
  }
  return s;
}
+ (GCController *)controllerWithExtendedGamepad { return [self _apxSnapshot:[GCExtendedGamepad _apxOf:nil full:NO] of:nil]; }
+ (GCController *)controllerWithMicroGamepad { return [self _apxSnapshot:[GCMicroGamepad _apxOf:nil full:NO] of:nil]; }
- (GCController *)capture { return [GCController _apxSnapshot:[_physicalInputProfile capture] of:self]; }
@end

@implementation GCKeyboard {
  GCKeyboardInput *_input;
}
@synthesize handlerQueue = _handlerQueue;
- (instancetype)init {
  if ((self = [super init])) {
    _handlerQueue = dispatch_get_main_queue();
    _input = [GCKeyboardInput _apxOf:self full:NO];
  }
  return self;
}
+ (GCKeyboard *)coalescedKeyboard {
  DEVICES { return gKeyboard; }
}
- (GCKeyboardInput *)keyboardInput { return _input; }
- (GCPhysicalInputProfile *)physicalInputProfile { return _input; }
- (NSString *)vendorName { return @"Keyboard"; }
- (NSString *)productCategory { return GCProductCategoryKeyboard; }
@end
@implementation GCMouse {
  GCMouseInput *_input;
}
@synthesize handlerQueue = _handlerQueue;
- (instancetype)init {
  if ((self = [super init])) {
    _handlerQueue = dispatch_get_main_queue();
    _input = [GCMouseInput _apxOf:self full:NO];
  }
  return self;
}
+ (NSArray<GCMouse *> *)mice {
  DEVICES { return gMouse ? @[ gMouse ] : @[]; }
}
+ (GCMouse *)current {
  DEVICES { return gMouse; }
}
- (GCMouseInput *)mouseInput { return _input; }
- (GCPhysicalInputProfile *)physicalInputProfile { return _input; }
- (NSString *)vendorName { return @"Mouse"; }
- (NSString *)productCategory { return GCProductCategoryMouse; }
@end

@implementation GCEventViewController
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nib bundle:bundle])) _controllerUserInteractionEnabled = NO;
  return self;
}
@end
@implementation GCEventInteraction
- (instancetype)init { return [super init]; }
@end
@implementation GCGameControllerActivationContext
@end

// ---- The command ----
static NSString *plain(NSString *s) { return [[s.lowercaseString componentsSeparatedByString:@" "] componentsJoinedByString:@""]; }
// "Button A", "a", "lefttrigger", "l2".
static GCControllerElement *element(GCPhysicalInputProfile *p, NSString *name) {
  NSString *n = plain(name);
  n = @{@"dpad" : @"directionpad", @"l1" : @"leftshoulder", @"r1" : @"rightshoulder", @"l2" : @"lefttrigger", @"r2" : @"righttrigger",
        @"l3" : @"leftthumbstickbutton", @"r3" : @"rightthumbstickbutton", @"leftstick" : @"leftthumbstick", @"rightstick" : @"rightthumbstick"}[n] ?: n;
  for (GCControllerElement *e in p->_top) {
    NSString *own = plain(e->_name);
    if ([own isEqual:n] || [own isEqual:[@"button" stringByAppendingString:n]] || [own isEqual:[n stringByAppendingString:@"button"]]) return e;
  }
  return nil;
}
static NSString *set(GCPhysicalInputProfile *p, NSString *name, NSArray<NSString *> *values) {
  GCControllerElement *e = element(p, name);
  if (!e) return [NSString stringWithFormat:@"error: there is no element %@: %@", name, [[p->_top valueForKey:@"name"] componentsJoinedByString:@", "]];
  BOOL pad = [e isKindOfClass:[GCControllerDirectionPad class]];
  if (values.count != (pad ? 2 : 1)) return [NSString stringWithFormat:@"error: %@ needs %s", e->_name, pad ? "X and Y" : "a value"];
  NSMutableArray *state = [NSMutableArray array];
  for (NSString *v in values) {
    double n;
    if (!ApxNumber(v, &n)) return [NSString stringWithFormat:@"error: %@ is no number", v];
    [state addObject:@((float)n)];
  }
  ApxGCChange(e, state);
  return @"ok";
}
static NSString *press(GCPhysicalInputProfile *p, NSString *name) {
  NSString *reply = set(p, name, @[ @"1" ]);
  return [reply isEqual:@"ok"] ? set(p, name, @[ @"0" ]) : reply;
}
static BOOL vector(id v, NSUInteger n, double *to) {
  if (![v isKindOfClass:[NSArray class]] || [v count] != n) return NO;
  for (NSUInteger i = 0; i < n; i++) {
    if (![v[i] isKindOfClass:[NSNumber class]]) return NO;
    to[i] = [v[i] doubleValue];
  }
  return YES;
}
static NSString *move(GCController *c, const char *json) {
  NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:strlen(json)] options:0 error:NULL];
  GCMotion *m = c.motion;
  if (!m) return @"error: this controller has no motion sensors: connect a dualshock or dualsense";
  GCMotion *new = [GCMotion new];
  new->_free = YES;
  [new _apxCopy:m];
  double v[4];
  if (![d isKindOfClass:[NSDictionary class]]) return @"error: gamepad motion {\"attitude\": [x, y, z, w], \"rotationRate\": [x, y, z], \"gravity\": …, \"userAcceleration\": …}";
  if (vector(d[@"attitude"], 4, v)) new.attitude = (GCQuaternion){v[0], v[1], v[2], v[3]};
  if (vector(d[@"rotationRate"], 3, v)) new.rotationRate = (GCRotationRate){v[0], v[1], v[2]};
  if (vector(d[@"gravity"], 3, v)) new.gravity = (GCAcceleration){v[0], v[1], v[2]};
  if (vector(d[@"userAcceleration"], 3, v)) new.userAcceleration = (GCAcceleration){v[0], v[1], v[2]};
  dispatch_async(c.handlerQueue, ^{
    if (!m.sensorsActive) return;
    [m _apxCopy:new];
    if (m.valueChangedHandler) m.valueChangedHandler(m);
  });
  return @"ok";
}
static NSString *connect(NSArray<NSString *> *w) {
  NSString *kind = w.count > 1 ? w[1].lowercaseString : @"extended";
  NSDictionary *kinds = @{@"extended" : @[ [GCExtendedGamepad class], GCProductCategoryMFi, @"Gamepad" ],
                          @"micro" : @[ [GCMicroGamepad class], GCProductCategorySiriRemote2ndGen, @"Remote" ],
                          @"xbox" : @[ [GCXboxGamepad class], GCProductCategoryXboxOne, @"Xbox Wireless Controller" ],
                          @"elite" : @[ [GCXboxGamepad class], GCProductCategoryXboxOne, @"Xbox Elite Wireless Controller" ],
                          @"dualshock" : @[ [GCDualShockGamepad class], GCProductCategoryDualShock4, @"DUALSHOCK 4 Wireless Controller" ],
                          @"dualsense" : @[ [GCDualSenseGamepad class], GCProductCategoryDualSense, @"DualSense Wireless Controller" ]};
  NSArray *k = kinds[kind];
  if (!k) return @"error: gamepad connect extended|micro|xbox|elite|dualshock|dualsense [NAME]";
  if (GCController.controllers.count >= 8) return @"error: eight controllers are enough";
  GCPhysicalInputProfile *p = [k[0] _apxOf:nil full:[kind isEqual:@"elite"]];
  NSString *name = w.count > 2 ? [[w subarrayWithRange:NSMakeRange(2, w.count - 2)] componentsJoinedByString:@" "] : k[2];
  ApxGCConnect([[GCController alloc] initApxProfile:p category:k[1] vendor:name], YES);
  return @"ok";
}
static NSString *keyboard(NSArray<NSString *> *w) {
  NSString *verb = w.count > 1 ? w[1].lowercaseString : @"";
  BOOL on = [verb isEqual:@"connect"];
  if (on || [verb isEqual:@"disconnect"]) {
    GCKeyboard *k = GCKeyboard.coalescedKeyboard;
    if (on == (k != nil)) return @"ok";
    if (on) k = [GCKeyboard new];
    DEVICES { gKeyboard = on ? k : nil; }
    post(on ? GCKeyboardDidConnectNotification : GCKeyboardDidDisconnectNotification, k);
    return @"ok";
  }
  GCPhysicalInputProfile *p = GCKeyboard.coalescedKeyboard.keyboardInput;
  if (!p) return @"error: gamepad keyboard connect";
  if (w.count == 3 && [verb isEqual:@"press"]) return press(p, w[2]);
  if (w.count == 3 && ([verb isEqual:@"down"] || [verb isEqual:@"up"])) return set(p, w[2], @[ [verb isEqual:@"down"] ? @"1" : @"0" ]);
  return @"error: gamepad keyboard connect|disconnect|press KEY|down KEY|up KEY";
}
static NSString *mouse(NSArray<NSString *> *w) {
  NSString *verb = w.count > 1 ? w[1].lowercaseString : @"";
  BOOL on = [verb isEqual:@"connect"];
  if (on || [verb isEqual:@"disconnect"]) {
    GCMouse *m = GCMouse.current;
    if (on == (m != nil)) return @"ok";
    if (on) m = [GCMouse new];
    else post(GCMouseDidStopBeingCurrentNotification, m);
    DEVICES { gMouse = on ? m : nil; }
    post(on ? GCMouseDidConnectNotification : GCMouseDidDisconnectNotification, m);
    if (on) post(GCMouseDidBecomeCurrentNotification, m);
    return @"ok";
  }
  GCMouse *m = GCMouse.current;
  if (!m) return @"error: gamepad mouse connect";
  if (w.count == 4 && [verb isEqual:@"move"]) {
    double x, y;
    if (!ApxNumber(w[2], &x) || !ApxNumber(w[3], &y)) return @"error: gamepad mouse move DX DY, two numbers";
    dispatch_async(m.handlerQueue, ^{ if (m.mouseInput.mouseMovedHandler) m.mouseInput.mouseMovedHandler(m.mouseInput, (float)x, (float)y); });
    return @"ok";
  }
  if (w.count == 4 && [verb isEqual:@"scroll"]) {  // a movement, so the wheel is at rest again after it
    NSString *reply = set(m.mouseInput, @"Scroll", @[ w[2], w[3] ]);
    return ![reply isEqual:@"ok"] ? reply : set(m.mouseInput, @"Scroll", @[ @"0", @"0" ]);
  }
  if (w.count == 3 && [verb isEqual:@"press"]) return press(m.mouseInput, w[2]);
  if (w.count == 3 && ([verb isEqual:@"down"] || [verb isEqual:@"up"])) return set(m.mouseInput, w[2], @[ [verb isEqual:@"down"] ? @"1" : @"0" ]);
  return @"error: gamepad mouse connect|disconnect|move DX DY|scroll X Y|press left|right|middle|down BUTTON|up BUTTON";
}
static NSString *run(NSArray<NSString *> *w, const char *raw) {
  NSString *verb = w.firstObject.lowercaseString ?: @"list";
  if ([verb isEqual:@"connect"]) return connect(w);
  if ([verb isEqual:@"keyboard"]) return keyboard(w);
  if ([verb isEqual:@"mouse"]) return mouse(w);
  NSArray<GCController *> *all = GCController.controllers;
  if ([verb isEqual:@"list"]) {
    NSMutableArray *lines = [NSMutableArray array];
    for (GCController *c in all) {
      NSMutableString *s = [NSMutableString stringWithFormat:@"%@ \"%@\" player %ld%@", c.productCategory, c.vendorName, (long)c.playerIndex, c == GCController.current ? @" current" : @""];
      if (c.light) [s appendFormat:@" light %g,%g,%g", c.light.color.red, c.light.color.green, c.light.color.blue];
      for (GCControllerElement *e in c.physicalInputProfile->_top)
        if ([[e _apxState] indexOfObjectPassingTest:^BOOL(NSNumber *v, NSUInteger i, BOOL *stop) { return v.floatValue != 0; }] != NSNotFound)
          [s appendFormat:@" [%@ %@]", e->_name, [[e _apxState] componentsJoinedByString:@" "]];
      [lines addObject:s];
    }
    return lines.count ? [lines componentsJoinedByString:@"; "] : @"no controllers";
  }
  GCController *c = GCController.current ?: all.lastObject;
  if (([verb isEqual:@"use"] || [verb isEqual:@"disconnect"]) && w.count > 1) {
    long n;
    if (!ApxInteger(w[1], 1, (long)all.count, &n)) return @"error: there is no such controller";
    c = all[n - 1];
  }
  if (!c) return @"error: no controller is connected: gamepad connect";
  if ([verb isEqual:@"disconnect"]) {
    ApxGCConnect(c, NO);
    return @"ok";
  }
  if ([verb isEqual:@"use"]) {
    [c _apxUsed];
    return @"ok";
  }
  if ([verb isEqual:@"set"] && w.count > 2) return set(c.physicalInputProfile, w[1], [w subarrayWithRange:NSMakeRange(2, w.count - 2)]);
  if ([verb isEqual:@"press"] && w.count == 2) return press(c.physicalInputProfile, w[1]);
  if ([verb isEqual:@"motion"]) return move(c, raw);
  if ([verb isEqual:@"battery"] && w.count == 3) {
    NSUInteger state = [@[ @"unknown", @"discharging", @"charging", @"full" ] indexOfObject:w[2].lowercaseString];
    double level;
    if (state == NSNotFound || !ApxNumber(w[1], &level)) return @"error: gamepad battery LEVEL discharging|charging|full|unknown";
    [c _apxBattery:[[GCDeviceBattery alloc] initApxLevel:(float)MIN(MAX(level, 0), 1) state:(GCDeviceBatteryState)state]];
    return @"ok";
  }
  return @"error: gamepad connect [KIND [NAME]]|disconnect [N]|use N|list|set ELEMENT VALUE [Y]|press ELEMENT|motion JSON|battery LEVEL STATE|keyboard …|mouse …";
}
// Of `gamepad`. `raw` is what follows the first word after it, for JSON. The caller frees the answer.
char *ApxGamepadCommand(int argc, char **argv, const char *raw) {
  NSMutableArray *words = [NSMutableArray array];
  for (int i = 1; i < argc; i++) [words addObject:@(argv[i]) ?: @""];
  return strdup(run(words, raw).UTF8String);
}
