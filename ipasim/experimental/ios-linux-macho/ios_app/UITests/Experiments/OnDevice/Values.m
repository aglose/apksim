// The numbers and strings behind the names that Apple's documentation gives without them, as Xcode compiles them and Apple's simulator has them;
// and what Apple's does with a few mistakes. `build.py --experiment --record DEVICE` runs this as a UI test of the fixture and prints the "value" lines.
// The names are those of the documentation, in alphabetical order. Missing are those that Xcode refuses in a bundle for the simulator: the
// volume buttons, the gestures of a watch, and resources and audits of macOS.
#import <XCTest/XCTest.h>
#import <objc/runtime.h>

static NSString *spelled(NSString *s) {  // in ASCII
  NSMutableString *out = [NSMutableString stringWithString:@"\""];
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    [out appendFormat:c < 32 || c > 126 ? @"\\u%04x" : @"%c", c];
  }
  return [out stringByAppendingString:@"\""];
}

@interface ValuesTests : XCTestCase
@end
@implementation ValuesTests
- (void)testEnumerators {
#define N(name) printf("value %s = %lld\n", #name, (long long)name);
  N(XCTAttachmentLifetimeDeleteOnSuccess)
  N(XCTAttachmentLifetimeKeepAlways)
  N(XCTImageQualityLow)
  N(XCTImageQualityMedium)
  N(XCTImageQualityOriginal)
  N(XCTIssueTypeAssertionFailure)
  N(XCTIssueTypePerformanceRegression)
  N(XCTIssueTypeSystem)
  N(XCTIssueTypeThrownError)
  N(XCTIssueTypeUncaughtException)
  N(XCTIssueTypeUnmatchedExpectedFailure)
  N(XCTWaiterResultCompleted)
  N(XCTWaiterResultIncorrectOrder)
  N(XCTWaiterResultInterrupted)
  N(XCTWaiterResultInvertedFulfillment)
  N(XCTWaiterResultTimedOut)
  N(XCTestErrorCodeFailureWhileWaiting)
  N(XCTestErrorCodeTimeoutWhileWaiting)
  N(XCUIAccessibilityAuditTypeAll)
  N(XCUIAccessibilityAuditTypeContrast)
  N(XCUIAccessibilityAuditTypeDynamicType)
  N(XCUIAccessibilityAuditTypeElementDetection)
  N(XCUIAccessibilityAuditTypeHitRegion)
  N(XCUIAccessibilityAuditTypeSufficientElementDescription)
  N(XCUIAccessibilityAuditTypeTextClipped)
  N(XCUIAccessibilityAuditTypeTrait)
  N(XCUIApplicationStateNotRunning)
  N(XCUIApplicationStateRunningBackground)
  N(XCUIApplicationStateRunningBackgroundSuspended)
  N(XCUIApplicationStateRunningForeground)
  N(XCUIApplicationStateUnknown)
  N(XCUIDeviceAppearanceDark)
  N(XCUIDeviceAppearanceLight)
  N(XCUIDeviceAppearanceUnspecified)
  N(XCUIDeviceButtonAction)
  N(XCUIDeviceButtonCamera)
  N(XCUIDeviceButtonHome)
  N(XCUIElementTypeActivityIndicator)
  N(XCUIElementTypeAlert)
  N(XCUIElementTypeAny)
  N(XCUIElementTypeApplication)
  N(XCUIElementTypeBrowser)
  N(XCUIElementTypeButton)
  N(XCUIElementTypeCell)
  N(XCUIElementTypeCheckBox)
  N(XCUIElementTypeCollectionView)
  N(XCUIElementTypeColorWell)
  N(XCUIElementTypeComboBox)
  N(XCUIElementTypeDatePicker)
  N(XCUIElementTypeDecrementArrow)
  N(XCUIElementTypeDialog)
  N(XCUIElementTypeDisclosureTriangle)
  N(XCUIElementTypeDockItem)
  N(XCUIElementTypeDrawer)
  N(XCUIElementTypeGrid)
  N(XCUIElementTypeGroup)
  N(XCUIElementTypeHandle)
  N(XCUIElementTypeHelpTag)
  N(XCUIElementTypeIcon)
  N(XCUIElementTypeImage)
  N(XCUIElementTypeIncrementArrow)
  N(XCUIElementTypeKey)
  N(XCUIElementTypeKeyboard)
  N(XCUIElementTypeLayoutArea)
  N(XCUIElementTypeLayoutItem)
  N(XCUIElementTypeLevelIndicator)
  N(XCUIElementTypeLink)
  N(XCUIElementTypeMap)
  N(XCUIElementTypeMatte)
  N(XCUIElementTypeMenu)
  N(XCUIElementTypeMenuBar)
  N(XCUIElementTypeMenuBarItem)
  N(XCUIElementTypeMenuButton)
  N(XCUIElementTypeMenuItem)
  N(XCUIElementTypeNavigationBar)
  N(XCUIElementTypeOther)
  N(XCUIElementTypeOutline)
  N(XCUIElementTypeOutlineRow)
  N(XCUIElementTypePageIndicator)
  N(XCUIElementTypePicker)
  N(XCUIElementTypePickerWheel)
  N(XCUIElementTypePopUpButton)
  N(XCUIElementTypePopover)
  N(XCUIElementTypeProgressIndicator)
  N(XCUIElementTypeRadioButton)
  N(XCUIElementTypeRadioGroup)
  N(XCUIElementTypeRatingIndicator)
  N(XCUIElementTypeRelevanceIndicator)
  N(XCUIElementTypeRuler)
  N(XCUIElementTypeRulerMarker)
  N(XCUIElementTypeScrollBar)
  N(XCUIElementTypeScrollView)
  N(XCUIElementTypeSearchField)
  N(XCUIElementTypeSecureTextField)
  N(XCUIElementTypeSegmentedControl)
  N(XCUIElementTypeSheet)
  N(XCUIElementTypeSlider)
  N(XCUIElementTypeSplitGroup)
  N(XCUIElementTypeSplitter)
  N(XCUIElementTypeStaticText)
  N(XCUIElementTypeStatusBar)
  N(XCUIElementTypeStatusItem)
  N(XCUIElementTypeStepper)
  N(XCUIElementTypeSwitch)
  N(XCUIElementTypeTab)
  N(XCUIElementTypeTabBar)
  N(XCUIElementTypeTabGroup)
  N(XCUIElementTypeTable)
  N(XCUIElementTypeTableColumn)
  N(XCUIElementTypeTableRow)
  N(XCUIElementTypeTextField)
  N(XCUIElementTypeTextView)
  N(XCUIElementTypeTimeline)
  N(XCUIElementTypeToggle)
  N(XCUIElementTypeToolbar)
  N(XCUIElementTypeToolbarButton)
  N(XCUIElementTypeTouchBar)
  N(XCUIElementTypeValueIndicator)
  N(XCUIElementTypeWebView)
  N(XCUIElementTypeWindow)
  N(XCUIKeyModifierAlphaShift)
  N(XCUIKeyModifierAlternate)
  N(XCUIKeyModifierCapsLock)
  N(XCUIKeyModifierCommand)
  N(XCUIKeyModifierControl)
  N(XCUIKeyModifierFunction)
  N(XCUIKeyModifierNone)
  N(XCUIKeyModifierOption)
  N(XCUIKeyModifierShift)
  N(XCUIProtectedResourceBluetooth)
  N(XCUIProtectedResourceCalendar)
  N(XCUIProtectedResourceCamera)
  N(XCUIProtectedResourceContacts)
  N(XCUIProtectedResourceFocus)
  N(XCUIProtectedResourceHealth)
  N(XCUIProtectedResourceHomeKit)
  N(XCUIProtectedResourceKeyboardNetwork)
  N(XCUIProtectedResourceLocalNetwork)
  N(XCUIProtectedResourceLocation)
  N(XCUIProtectedResourceMediaLibrary)
  N(XCUIProtectedResourceMicrophone)
  N(XCUIProtectedResourcePhotos)
  N(XCUIProtectedResourceReminders)
  N(XCUIProtectedResourceUserTracking)
  N(XCUIUserInterfaceSizeClassCompact)
  N(XCUIUserInterfaceSizeClassRegular)
  N(XCUIUserInterfaceSizeClassUnspecified)
}
- (void)testConstants {
#define S(name) printf("value %s = %s\n", #name, spelled(name).UTF8String);
#define F(name) printf("value %s = %g\n", #name, (double)name);
  S(XCUIElementAttributeNameChildren)
  S(XCUIElementAttributeNameElementType)
  S(XCUIElementAttributeNameEnabled)
  S(XCUIElementAttributeNameFrame)
  S(XCUIElementAttributeNameHasFocus)
  S(XCUIElementAttributeNameHorizontalSizeClass)
  S(XCUIElementAttributeNameIdentifier)
  S(XCUIElementAttributeNameLabel)
  S(XCUIElementAttributeNamePlaceholderValue)
  S(XCUIElementAttributeNameSelected)
  S(XCUIElementAttributeNameTitle)
  S(XCUIElementAttributeNameValue)
  S(XCUIElementAttributeNameVerticalSizeClass)
  F(XCUIGestureVelocityDefault)
  F(XCUIGestureVelocityFast)
  F(XCUIGestureVelocitySlow)
  S(XCUIKeyboardKeyDelete)
  S(XCUIKeyboardKeyDownArrow)
  S(XCUIKeyboardKeyEnd)
  S(XCUIKeyboardKeyEnter)
  S(XCUIKeyboardKeyEscape)
  S(XCUIKeyboardKeyForwardDelete)
  S(XCUIKeyboardKeyHome)
  S(XCUIKeyboardKeyLeftArrow)
  S(XCUIKeyboardKeyPageDown)
  S(XCUIKeyboardKeyPageUp)
  S(XCUIKeyboardKeyReturn)
  S(XCUIKeyboardKeyRightArrow)
  S(XCUIKeyboardKeySpace)
  S(XCUIKeyboardKeyTab)
  S(XCUIKeyboardKeyUpArrow)
  S(XCTestErrorDomain)
}
static void tell(const char *what, NSError *e) { printf("value %s: domain %s, code %ld: %s\n", what, e.domain.UTF8String, (long)e.code, e.localizedDescription.UTF8String); }
- (void)testMistakes {
  XCUIApplication *app = [XCUIApplication new];
  NSError *error = nil;
  if (![app snapshotWithError:&error]) tell("snapshot() before launch()", error);
  [app launch];
  error = nil;
  if (![app.buttons[@"No Such Button"] snapshotWithError:&error]) tell("snapshot() of nothing", error);
  error = nil;
  if (![app.buttons[@"Twin"] snapshotWithError:&error]) tell("snapshot() of two", error);
  printf("value keys of dictionaryRepresentation: %s\n", [[[[app.staticTexts[@"status"] snapshotWithError:NULL].dictionaryRepresentation.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "] UTF8String]);
  printf("value frame keys: %s\n", [[[[[app.staticTexts[@"status"] snapshotWithError:NULL].dictionaryRepresentation objectForKey:@"frame"] allKeys] componentsJoinedByString:@" "] UTF8String]);
  @try { XCTSkip(@"sample"); }
  @catch (NSException *e) { printf("value skip: %s named %s\n", class_getName(object_getClass(e)), e.name.UTF8String); }
  @try { (void)[app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"hittable == YES"]].count; }
  @catch (NSException *e) { printf("value hittable in a predicate: %s named %s: %s\n", class_getName(object_getClass(e)), e.name.UTF8String, e.reason.UTF8String); }
  XCUIDevice *device = XCUIDevice.sharedDevice;
  printf("value orientation until it is set = %ld\n", (long)device.orientation);
  XCTAttachment *a = [XCTAttachment attachmentWithString:@"x"], *b = [XCTAttachment attachmentWithScreenshot:app.screenshot quality:XCTImageQualityLow];
  printf("value attachments: %s %s, lifetime %ld\n", a.uniformTypeIdentifier.UTF8String, b.uniformTypeIdentifier.UTF8String, (long)a.lifetime);
}
@end

// UNDOCUMENTED. An attribute a client asks for through KVC. Check the containing app too.
@interface FocusTests : XCTestCase
@end
@implementation FocusTests
- (void)testFocus {
  XCUIApplication *app = [XCUIApplication new];
  [app launch];
  [app.tabBars.buttons[@"Form"] tap];
  XCUIElement *name = app.textFields[@"name"], *password = app.secureTextFields[@"Password"];
  void (^look)(const char *) = ^(const char *step) {
    printf("value focus %s: name %d password %d app %d\n", step, [[name valueForKey:@"hasKeyboardFocus"] boolValue],
           [[password valueForKey:@"hasKeyboardFocus"] boolValue], [[app valueForKey:@"hasKeyboardFocus"] boolValue]);
  };
  look("before");
  [name tap];
  look("name");
  [password tap];
  look("password");
  [password typeText:@"x\n"];
  look("return");
  [app.tabBars.buttons[@"Home"] tap];
  [app.buttons[@"More Controls"] tap];
  XCUIElement *text = app.textViews[@"letter"];
  printf("value focus letter before: %d\n", [[text valueForKey:@"hasKeyboardFocus"] boolValue]);
  [text tap];
  printf("value focus letter after: %d\n", [[text valueForKey:@"hasKeyboardFocus"] boolValue]);
}
@end
