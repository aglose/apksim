// Game controllers, a keyboard and a mouse.
#import <GameController/GameController.h>
#import "Radios.h"

static void watch(NSString *name, NSString *shown) {
  [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
    say(@"%@ %@", shown, [n.object vendorName]);
  }];
}
static GCVirtualController *gScreen;
void pads(void) {
  watch(GCControllerDidConnectNotification, @"connected");
  watch(GCControllerDidDisconnectNotification, @"gone");
  watch(GCControllerDidBecomeCurrentNotification, @"current");
  watch(GCKeyboardDidConnectNotification, @"typing on");
  watch(GCMouseDidConnectNotification, @"pointing with");
  on(@"pads", ^(NSString *a) {
    for (GCController *c in GCController.controllers)
      say(@"pad %@ extended=%d micro=%d elements=%lu battery=%g %ld motion=%d", c.productCategory, c.extendedGamepad != nil, c.microGamepad != nil,
          (unsigned long)c.physicalInputProfile.elements.count, c.battery.batteryLevel, (long)c.battery.batteryState, c.motion != nil);
    if (!GCController.controllers.count) say(@"no pad");
  });
  on(@"made", ^(NSString *a) {  // by the app itself
    GCController *e = [GCController controllerWithExtendedGamepad], *m = [GCController controllerWithMicroGamepad];
    [e.extendedGamepad.buttonX setValue:1];
    [m.microGamepad.dpad setValueForXAxis:0 yAxis:-1];
    say(@"made %d %d X=%d down=%d vendor=%@ motion=%d", e.snapshot, m.snapshot, e.extendedGamepad.buttonX.pressed, m.microGamepad.dpad.down.pressed, e.vendorName, e.motion != nil);
  });
  on(@"play", ^(NSString *a) {
    GCController *c = GCController.current;
    c.playerIndex = GCControllerPlayerIndex2;
    c.light.color = [[GCColor alloc] initWithRed:1 green:0 blue:0];
    GCExtendedGamepad *g = c.extendedGamepad;
    g.valueChangedHandler = ^(GCExtendedGamepad *of, GCControllerElement *e) { say(@"changed %@", e.localizedName); };
    g.buttonA.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL down) { say(@"A %g %d", v, down); };
    g.rightTrigger.valueChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL down) { say(@"trigger %g %d", v, down); };
    g.leftThumbstick.valueChangedHandler = ^(GCControllerDirectionPad *p, float x, float y) {
      say(@"stick %g %g left=%g up=%d", x, y, p.left.value, p.up.pressed);
    };
    g.dpad.right.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL down) { say(@"right %d in %@", down, b.collection.localizedName); };
    c.motion.valueChangedHandler = ^(GCMotion *m) { say(@"motion %g %g", m.attitude.x, m.acceleration.y); };
    if ([g isKindOfClass:[GCDualSenseGamepad class]]) {
      GCDualSenseAdaptiveTrigger *t = ((GCDualSenseGamepad *)g).rightTrigger;
      [t setModeWeaponWithStartPosition:0.2 endPosition:0.6 resistiveStrength:1];
      say(@"weapon %d %d", (int)t.mode, (int)t.status);
    }
  });
  on(@"modern", ^(NSString *a) {
    GCControllerLiveInput *in = GCController.current.input;
    in.inputStateQueueDepth = 3;
    in.elementValueDidChangeHandler = ^(id<GCDevicePhysicalInput> i, id<GCPhysicalInputElement> e) { say(@"element %@", e.localizedName); };
    in.dpads[GCInputLeftThumbstick].xyAxes.valueDidChangeHandler = ^(id<GCPhysicalInputElement> e, id<GCAxis2DInput> i, GCPoint2 p) { say(@"axes %@", NSStringFromGCPoint2(p)); };
    in.buttons[GCInputButtonB].pressedInput.pressedDidChangeHandler = ^(id<GCPhysicalInputElement> e, id<GCPressedStateInput> i, BOOL down) { say(@"B %d", down); };
    say(@"modern %lu %lu", (unsigned long)in.buttons.count, (unsigned long)in.dpads.count);
  });
  on(@"states", ^(NSString *a) {
    GCControllerInputState<GCDevicePhysicalInputStateDiff> *s;
    while ((s = [GCController.current.input nextInputState])) {
      id<GCPhysicalInputElement> e = [s changedElements].nextObject;
      say(@"state %@ B=%d", e.localizedName, s.buttons[GCInputButtonB].pressedInput.pressed);
    }
  });
  on(@"snapshot", ^(NSString *a) {
    GCController *c = GCController.current, *s = [c capture];
    [c.extendedGamepad.buttonA setValue:1];
    [s.extendedGamepad.buttonB setValue:1];
    [s.extendedGamepad.dpad setValueForXAxis:-1 yAxis:0.5];
    say(@"snapshot %d live=%d stick=%g B=%d left=%d", s.snapshot, c.extendedGamepad.buttonA.pressed, s.extendedGamepad.leftThumbstick.xAxis.value,
        s.extendedGamepad.buttonB.pressed, s.extendedGamepad.dpad.left.pressed);
  });
  on(@"keys", ^(NSString *a) {
    GCKeyboard.coalescedKeyboard.keyboardInput.keyChangedHandler = ^(GCKeyboardInput *k, GCControllerButtonInput *b, GCKeyCode code, BOOL down) {
      say(@"key %ld %d any=%d", (long)code, down, k.anyKeyPressed);
    };
    GCMouse.current.mouseInput.mouseMovedHandler = ^(GCMouseInput *m, float x, float y) { say(@"moved %g %g", x, y); };
    GCMouse.current.mouseInput.leftButton.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL down) { say(@"click %d", down); };
    say(@"space is %ld", (long)GCKeyCodeSpacebar);
  });
  on(@"virtual", ^(NSString *a) {
    if (gScreen) {
      [gScreen disconnect];
      gScreen = nil;
      return;
    }
    GCVirtualControllerConfiguration *c = [GCVirtualControllerConfiguration new];
    c.elements = [NSSet setWithObjects:GCInputLeftThumbstick, GCInputButtonA, nil];
    gScreen = [GCVirtualController virtualControllerWithConfiguration:c];
    [gScreen connectWithReplyHandler:^(NSError *e) {
      say(@"virtual %@", why(e));
      gScreen.controller.extendedGamepad.buttonA.pressedChangedHandler = ^(GCControllerButtonInput *b, float v, BOOL down) { say(@"on screen %d", down); };
    }];
  });
}
