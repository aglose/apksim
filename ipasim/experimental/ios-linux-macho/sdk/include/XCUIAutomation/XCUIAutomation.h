// Sources and reproducible measurements: frameworks/System/XCTest/EVIDENCE.md.
#ifndef APX_XCUI_AUTOMATION_H
#define APX_XCUI_AUTOMATION_H
#import <CoreLocation/CoreLocation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN
@class XCUICoordinate, XCUIElement, XCUIElementQuery, XCUIScreenshot;
@class XCUIAccessibilityAuditIssue, XCUILocation, XCUISiriService, XCUISystem;

typedef NS_ENUM(NSUInteger, XCUIElementType) {
  XCUIElementTypeActivityIndicator = 36, XCUIElementTypeAlert = 7, XCUIElementTypeAny = 0, XCUIElementTypeApplication = 2,
  XCUIElementTypeBrowser = 31, XCUIElementTypeButton = 9, XCUIElementTypeCell = 75, XCUIElementTypeCheckBox = 12,
  XCUIElementTypeCollectionView = 32, XCUIElementTypeColorWell = 67, XCUIElementTypeComboBox = 15, XCUIElementTypeDatePicker = 51,
  XCUIElementTypeDecrementArrow = 60, XCUIElementTypeDialog = 8, XCUIElementTypeDisclosureTriangle = 13,
  XCUIElementTypeDockItem = 70, XCUIElementTypeDrawer = 6, XCUIElementTypeGrid = 73, XCUIElementTypeGroup = 3,
  XCUIElementTypeHandle = 78, XCUIElementTypeHelpTag = 68, XCUIElementTypeIcon = 44, XCUIElementTypeImage = 43,
  XCUIElementTypeIncrementArrow = 59, XCUIElementTypeKey = 20, XCUIElementTypeKeyboard = 19, XCUIElementTypeLayoutArea = 76,
  XCUIElementTypeLayoutItem = 77, XCUIElementTypeLevelIndicator = 74, XCUIElementTypeLink = 42, XCUIElementTypeMap = 57,
  XCUIElementTypeMatte = 69, XCUIElementTypeMenu = 53, XCUIElementTypeMenuBar = 55, XCUIElementTypeMenuBarItem = 56,
  XCUIElementTypeMenuButton = 16, XCUIElementTypeMenuItem = 54, XCUIElementTypeNavigationBar = 21, XCUIElementTypeOther = 1,
  XCUIElementTypeOutline = 29, XCUIElementTypeOutlineRow = 30, XCUIElementTypePageIndicator = 34, XCUIElementTypePicker = 38,
  XCUIElementTypePickerWheel = 39, XCUIElementTypePopUpButton = 14, XCUIElementTypePopover = 18,
  XCUIElementTypeProgressIndicator = 35, XCUIElementTypeRadioButton = 10, XCUIElementTypeRadioGroup = 11,
  XCUIElementTypeRatingIndicator = 62, XCUIElementTypeRelevanceIndicator = 66, XCUIElementTypeRuler = 71,
  XCUIElementTypeRulerMarker = 72, XCUIElementTypeScrollBar = 47, XCUIElementTypeScrollView = 46, XCUIElementTypeSearchField = 45,
  XCUIElementTypeSecureTextField = 50, XCUIElementTypeSegmentedControl = 37, XCUIElementTypeSheet = 5, XCUIElementTypeSlider = 33,
  XCUIElementTypeSplitGroup = 64, XCUIElementTypeSplitter = 65, XCUIElementTypeStaticText = 48, XCUIElementTypeStatusBar = 25,
  XCUIElementTypeStatusItem = 82, XCUIElementTypeStepper = 79, XCUIElementTypeSwitch = 40, XCUIElementTypeTab = 80,
  XCUIElementTypeTabBar = 22, XCUIElementTypeTabGroup = 23, XCUIElementTypeTable = 26, XCUIElementTypeTableColumn = 28,
  XCUIElementTypeTableRow = 27, XCUIElementTypeTextField = 49, XCUIElementTypeTextView = 52, XCUIElementTypeTimeline = 61,
  XCUIElementTypeToggle = 41, XCUIElementTypeToolbar = 24, XCUIElementTypeToolbarButton = 17, XCUIElementTypeTouchBar = 81,
  XCUIElementTypeValueIndicator = 63, XCUIElementTypeWebView = 58, XCUIElementTypeWindow = 4,
} NS_SWIFT_NAME(XCUIElement.ElementType);

typedef NS_ENUM(NSInteger, XCUIUserInterfaceSizeClass) {
  XCUIUserInterfaceSizeClassCompact = 1, XCUIUserInterfaceSizeClassRegular = 2, XCUIUserInterfaceSizeClassUnspecified = 0,
} NS_SWIFT_NAME(XCUIElement.SizeClass);

typedef NS_ENUM(NSUInteger, XCUIApplicationState) {
  XCUIApplicationStateNotRunning = 1, XCUIApplicationStateRunningBackground = 3,
  XCUIApplicationStateRunningBackgroundSuspended = 2, XCUIApplicationStateRunningForeground = 4, XCUIApplicationStateUnknown = 0,
} NS_SWIFT_NAME(XCUIApplication.State);

typedef NS_ENUM(NSInteger, XCUIProtectedResource) {
  XCUIProtectedResourceBluetooth = -1073741824, XCUIProtectedResourceCalendar = 2, XCUIProtectedResourceCamera = 6,
  XCUIProtectedResourceContacts = 1, XCUIProtectedResourceFocus = 9, XCUIProtectedResourceHealth = -1073741827,
  XCUIProtectedResourceHomeKit = 8, XCUIProtectedResourceKeyboardNetwork = -1073741825,
  XCUIProtectedResourceLocalNetwork = -1073741829, XCUIProtectedResourceLocation = -1073741826,
  XCUIProtectedResourceMediaLibrary = 7, XCUIProtectedResourceMicrophone = 5, XCUIProtectedResourcePhotos = 4,
  XCUIProtectedResourceReminders = 3, XCUIProtectedResourceUserTracking = -1073741828,
};

typedef NS_ENUM(NSInteger, XCUIDeviceAppearance) {
  XCUIDeviceAppearanceDark = 2, XCUIDeviceAppearanceLight = 1, XCUIDeviceAppearanceUnspecified = 0,
} NS_SWIFT_NAME(XCUIDevice.Appearance);

typedef NS_ENUM(NSInteger, XCUIDeviceButton) {
  XCUIDeviceButtonAction = 4, XCUIDeviceButtonCamera = 5, XCUIDeviceButtonHome = 1,
} NS_SWIFT_NAME(XCUIDevice.Button);

typedef NS_OPTIONS(uint64_t, XCUIAccessibilityAuditType) {
  XCUIAccessibilityAuditTypeAll = UINT64_MAX, XCUIAccessibilityAuditTypeContrast = 1,
  XCUIAccessibilityAuditTypeDynamicType = 65536, XCUIAccessibilityAuditTypeElementDetection = 2,
  XCUIAccessibilityAuditTypeHitRegion = 4, XCUIAccessibilityAuditTypeSufficientElementDescription = 8,
  XCUIAccessibilityAuditTypeTextClipped = 131072, XCUIAccessibilityAuditTypeTrait = 262144,
};

typedef NS_OPTIONS(NSUInteger, XCUIKeyModifierFlags) {
  XCUIKeyModifierAlphaShift = 1, XCUIKeyModifierAlternate = 8, XCUIKeyModifierCapsLock = 1, XCUIKeyModifierCommand = 16,
  XCUIKeyModifierControl = 4, XCUIKeyModifierFunction = 32, XCUIKeyModifierNone = 0, XCUIKeyModifierOption = 8,
  XCUIKeyModifierShift = 2,
} NS_SWIFT_NAME(XCUIElement.KeyModifierFlags);

typedef NSString *XCUIElementAttributeName NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(XCUIElement.AttributeName);
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNameChildren;
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNameElementType;
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNameEnabled;
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNameFrame;
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNameHasFocus;
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNameHorizontalSizeClass;
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNameIdentifier;
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNameLabel;
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNamePlaceholderValue;
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNameSelected;
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNameTitle;
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNameValue;
FOUNDATION_EXPORT XCUIElementAttributeName const XCUIElementAttributeNameVerticalSizeClass;

typedef CGFloat XCUIGestureVelocity NS_TYPED_EXTENSIBLE_ENUM;
FOUNDATION_EXPORT XCUIGestureVelocity const XCUIGestureVelocityDefault;
FOUNDATION_EXPORT XCUIGestureVelocity const XCUIGestureVelocityFast;
FOUNDATION_EXPORT XCUIGestureVelocity const XCUIGestureVelocitySlow;

typedef NSString *XCUIKeyboardKey NS_TYPED_EXTENSIBLE_ENUM;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyDelete;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyDownArrow;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyEnd;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyEnter;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyEscape;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyForwardDelete;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyHome;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyLeftArrow;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyPageDown;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyPageUp;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyReturn;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyRightArrow;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeySpace;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyTab;
FOUNDATION_EXPORT XCUIKeyboardKey const XCUIKeyboardKeyUpArrow;

// Query shorthands shared by elements and queries.
#define APX_XCUI_QUERIES(X) \
  X(activityIndicators, ActivityIndicator) \
  X(alerts, Alert) \
  X(browsers, Browser) \
  X(buttons, Button) \
  X(cells, Cell) \
  X(checkBoxes, CheckBox) \
  X(collectionViews, CollectionView) \
  X(colorWells, ColorWell) \
  X(comboBoxes, ComboBox) \
  X(datePickers, DatePicker) \
  X(decrementArrows, DecrementArrow) \
  X(dialogs, Dialog) \
  X(disclosureTriangles, DisclosureTriangle) \
  X(dockItems, DockItem) \
  X(drawers, Drawer) \
  X(grids, Grid) \
  X(groups, Group) \
  X(handles, Handle) \
  X(helpTags, HelpTag) \
  X(icons, Icon) \
  X(images, Image) \
  X(incrementArrows, IncrementArrow) \
  X(keys, Key) \
  X(keyboards, Keyboard) \
  X(layoutAreas, LayoutArea) \
  X(layoutItems, LayoutItem) \
  X(levelIndicators, LevelIndicator) \
  X(links, Link) \
  X(maps, Map) \
  X(mattes, Matte) \
  X(menus, Menu) \
  X(menuBars, MenuBar) \
  X(menuBarItems, MenuBarItem) \
  X(menuButtons, MenuButton) \
  X(menuItems, MenuItem) \
  X(navigationBars, NavigationBar) \
  X(otherElements, Other) \
  X(outlines, Outline) \
  X(outlineRows, OutlineRow) \
  X(pageIndicators, PageIndicator) \
  X(pickers, Picker) \
  X(pickerWheels, PickerWheel) \
  X(popUpButtons, PopUpButton) \
  X(popovers, Popover) \
  X(progressIndicators, ProgressIndicator) \
  X(radioButtons, RadioButton) \
  X(radioGroups, RadioGroup) \
  X(ratingIndicators, RatingIndicator) \
  X(relevanceIndicators, RelevanceIndicator) \
  X(rulers, Ruler) \
  X(rulerMarkers, RulerMarker) \
  X(scrollBars, ScrollBar) \
  X(scrollViews, ScrollView) \
  X(searchFields, SearchField) \
  X(secureTextFields, SecureTextField) \
  X(segmentedControls, SegmentedControl) \
  X(sheets, Sheet) \
  X(sliders, Slider) \
  X(splitGroups, SplitGroup) \
  X(splitters, Splitter) \
  X(staticTexts, StaticText) \
  X(statusBars, StatusBar) \
  X(statusItems, StatusItem) \
  X(steppers, Stepper) \
  X(switches, Switch) \
  X(tabs, Tab) \
  X(tabBars, TabBar) \
  X(tabGroups, TabGroup) \
  X(tables, Table) \
  X(tableColumns, TableColumn) \
  X(tableRows, TableRow) \
  X(textFields, TextField) \
  X(textViews, TextView) \
  X(timelines, Timeline) \
  X(toggles, Toggle) \
  X(toolbars, Toolbar) \
  X(toolbarButtons, ToolbarButton) \
  X(touchBars, TouchBar) \
  X(valueIndicators, ValueIndicator) \
  X(webViews, WebView) \
  X(windows, Window)

@protocol XCUIElementTypeQueryProvider <NSObject>
@property(readonly, strong) XCUIElement *firstMatch;
@property(readonly, strong) XCUIElementQuery *disclosedChildRows;
#define APX_QUERY_PROPERTY(name, type) @property(readonly, strong) XCUIElementQuery *name;
APX_XCUI_QUERIES(APX_QUERY_PROPERTY)
#undef APX_QUERY_PROPERTY
@end

@protocol XCUIElementAttributes <NSObject>
@property(readonly) XCUIElementType elementType;
@property(readonly, getter=isEnabled) BOOL enabled;
@property(readonly) CGRect frame;
@property(readonly) BOOL hasFocus;
@property(readonly) XCUIUserInterfaceSizeClass horizontalSizeClass, verticalSizeClass;
@property(readonly, copy) NSString *identifier, *label, *title;
@property(readonly, copy, nullable) NSString *placeholderValue;
@property(readonly, getter=isSelected) BOOL selected;
@property(readonly, strong, nullable) id value;
@end

@protocol XCUIElementSnapshot <XCUIElementAttributes>
@property(readonly, copy) NSArray<id<XCUIElementSnapshot>> *children;
@property(readonly, copy) NSDictionary<XCUIElementAttributeName, id> *dictionaryRepresentation;
@end
@protocol XCUIElementSnapshotProviding <NSObject>
- (nullable id<XCUIElementSnapshot>)snapshotWithError:(NSError **)error;
@end

@interface XCUIElementQuery : NSObject <XCUIElementTypeQueryProvider>
@property(readonly, copy) NSArray<XCUIElement *> *allElementsBoundByAccessibilityElement, *allElementsBoundByIndex;
@property(readonly) NSUInteger count;
@property(readonly, strong) XCUIElement *element;
- (XCUIElement *)elementAtIndex:(NSUInteger)index NS_SWIFT_NAME(element(at:));
- (XCUIElement *)elementBoundByIndex:(NSUInteger)index NS_SWIFT_NAME(element(boundBy:));
- (XCUIElement *)elementMatchingPredicate:(NSPredicate *)predicate NS_SWIFT_NAME(element(matching:));
- (XCUIElement *)elementMatchingType:(XCUIElementType)type identifier:(nullable NSString *)name NS_SWIFT_NAME(element(matching:identifier:));
- (XCUIElement *)objectForKeyedSubscript:(NSString *)identifier;

- (XCUIElementQuery *)childrenMatchingType:(XCUIElementType)type NS_SWIFT_NAME(children(matching:));
- (XCUIElementQuery *)containingPredicate:(NSPredicate *)predicate NS_SWIFT_NAME(containing(_:));
- (XCUIElementQuery *)containingType:(XCUIElementType)type identifier:(nullable NSString *)name NS_SWIFT_NAME(containing(_:identifier:));
- (XCUIElementQuery *)descendantsMatchingType:(XCUIElementType)type NS_SWIFT_NAME(descendants(matching:));
- (XCUIElementQuery *)matchingIdentifier:(NSString *)identifier NS_SWIFT_NAME(matching(identifier:));
- (XCUIElementQuery *)matchingPredicate:(NSPredicate *)predicate NS_SWIFT_NAME(matching(_:));
- (XCUIElementQuery *)matchingType:(XCUIElementType)type identifier:(nullable NSString *)name NS_SWIFT_NAME(matching(_:identifier:));
@end

@protocol XCUIScreenshotProviding <NSObject>
- (XCUIScreenshot *)screenshot;
@end
@interface XCUIScreenshot : NSObject
@property(readonly, strong) UIImage *image;
@property(readonly, copy) NSData *PNGRepresentation;
@end
@interface XCUIScreen : NSObject <XCUIScreenshotProviding>
@property(class, readonly, strong) XCUIScreen *mainScreen NS_SWIFT_NAME(main);
@property(class, readonly, copy) NSArray<XCUIScreen *> *screens;
@end

@interface XCUIElement : NSObject <XCUIElementAttributes, XCUIElementTypeQueryProvider, XCUIElementSnapshotProviding>
@property(readonly) BOOL exists;
@property(readonly, getter=isHittable) BOOL hittable;
@property(readonly) CGFloat normalizedSliderPosition;
- (XCUIElementQuery *)childrenMatchingType:(XCUIElementType)type NS_SWIFT_NAME(children(matching:));
- (XCUIElementQuery *)descendantsMatchingType:(XCUIElementType)type NS_SWIFT_NAME(descendants(matching:));
- (BOOL)waitForExistenceWithTimeout:(NSTimeInterval)timeout NS_SWIFT_NAME(waitForExistence(timeout:));
- (BOOL)waitForNonExistenceWithTimeout:(NSTimeInterval)timeout NS_SWIFT_NAME(waitForNonExistence(timeout:));
@end
@interface XCUIElement (ApxPictures) <XCUIScreenshotProviding>
@end

@interface XCUIElement (ApxEvents)
- (void)adjustToNormalizedSliderPosition:(CGFloat)position NS_SWIFT_NAME(adjust(toNormalizedSliderPosition:));
- (void)adjustToPickerWheelValue:(NSString *)value NS_SWIFT_NAME(adjust(toPickerWheelValue:));
- (XCUICoordinate *)coordinateWithNormalizedOffset:(CGVector)offset;
- (void)doubleTap;
- (void)pinchWithScale:(CGFloat)scale velocity:(CGFloat)velocity;
- (void)pressForDuration:(NSTimeInterval)duration;
- (void)pressForDuration:(NSTimeInterval)duration thenDragToElement:(XCUIElement *)target NS_SWIFT_NAME(press(forDuration:thenDragTo:));
- (void)pressForDuration:(NSTimeInterval)duration thenDragToElement:(XCUIElement *)target
            withVelocity:(XCUIGestureVelocity)velocity thenHoldForDuration:(NSTimeInterval)hold
    NS_SWIFT_NAME(press(forDuration:thenDragTo:withVelocity:thenHoldForDuration:));
- (void)rotate:(CGFloat)rotation withVelocity:(CGFloat)velocity;
- (void)swipeDown;
- (void)swipeDownWithVelocity:(XCUIGestureVelocity)velocity NS_SWIFT_NAME(swipeDown(velocity:));
- (void)swipeLeft;
- (void)swipeLeftWithVelocity:(XCUIGestureVelocity)velocity NS_SWIFT_NAME(swipeLeft(velocity:));
- (void)swipeRight;
- (void)swipeRightWithVelocity:(XCUIGestureVelocity)velocity NS_SWIFT_NAME(swipeRight(velocity:));
- (void)swipeUp;
- (void)swipeUpWithVelocity:(XCUIGestureVelocity)velocity NS_SWIFT_NAME(swipeUp(velocity:));
- (void)tap;
- (void)tapWithNumberOfTaps:(NSUInteger)taps numberOfTouches:(NSUInteger)touches;
- (void)twoFingerTap;
- (void)typeKey:(NSString *)key modifierFlags:(XCUIKeyModifierFlags)flags;
- (void)typeText:(NSString *)text;

+ (void)performWithKeyModifiers:(XCUIKeyModifierFlags)flags block:(void (NS_NOESCAPE ^)(void))block;
- (void)click;
- (void)clickForDuration:(NSTimeInterval)duration thenDragToElement:(XCUIElement *)target;
- (void)clickForDuration:(NSTimeInterval)duration thenDragToElement:(XCUIElement *)target
            withVelocity:(XCUIGestureVelocity)velocity thenHoldForDuration:(NSTimeInterval)hold;
- (void)doubleClick;
- (void)hover;
- (void)rightClick;
- (void)scrollByDeltaX:(CGFloat)x deltaY:(CGFloat)y;
@end

@interface XCUICoordinate : NSObject <NSCopying>
@property(readonly, strong) XCUIElement *referencedElement;
@property(readonly) CGPoint screenPoint;
- (XCUICoordinate *)coordinateWithOffset:(CGVector)offset NS_SWIFT_NAME(withOffset(_:));
- (void)doubleTap;
- (void)pressForDuration:(NSTimeInterval)duration;
- (void)pressForDuration:(NSTimeInterval)duration thenDragToCoordinate:(XCUICoordinate *)target NS_SWIFT_NAME(press(forDuration:thenDragTo:));
- (void)pressForDuration:(NSTimeInterval)duration thenDragToCoordinate:(XCUICoordinate *)target
            withVelocity:(XCUIGestureVelocity)velocity thenHoldForDuration:(NSTimeInterval)hold
    NS_SWIFT_NAME(press(forDuration:thenDragTo:withVelocity:thenHoldForDuration:));
- (void)tap;
- (void)click;
- (void)clickForDuration:(NSTimeInterval)duration thenDragToCoordinate:(XCUICoordinate *)target;
- (void)doubleClick;
- (void)hover;
- (void)rightClick;
- (void)scrollByDeltaX:(CGFloat)x deltaY:(CGFloat)y;
@end

@interface XCUIAccessibilityAuditIssue : NSObject
@property(readonly) XCUIAccessibilityAuditType auditType;
@property(readonly, copy) NSString *compactDescription;
@property(readonly, copy) NSString *detailedDescription;
@property(readonly, strong, nullable) XCUIElement *element;
@end

@interface XCUIApplication : XCUIElement
+ (instancetype)new;
- (instancetype)init;
- (instancetype)initWithBundleIdentifier:(NSString *)identifier;
@property(copy) NSArray<NSString *> *launchArguments;
@property(copy) NSDictionary<NSString *, NSString *> *launchEnvironment;
@property(readonly) XCUIApplicationState state;
- (void)activate;
- (void)launch;
- (void)openURL:(NSURL *)url NS_SWIFT_NAME(open(_:));
- (BOOL)performAccessibilityAuditWithAuditTypes:(XCUIAccessibilityAuditType)types
                                  issueHandler:(nullable BOOL (NS_NOESCAPE ^)(XCUIAccessibilityAuditIssue *))handler error:(NSError **)error
    NS_SWIFT_NAME(_apxPerformAccessibilityAudit(_:issueHandler:));
- (void)resetAuthorizationStatusForResource:(XCUIProtectedResource)resource NS_SWIFT_NAME(resetAuthorizationStatus(for:));
- (void)terminate;
- (BOOL)waitForState:(XCUIApplicationState)state timeout:(NSTimeInterval)timeout NS_SWIFT_NAME(wait(for:timeout:));
@end

@interface XCUILocation : NSObject
- (instancetype)initWithLocation:(CLLocation *)location;
@property(readonly, copy) CLLocation *location;
@property(readonly, copy) NSString *debugDescription;
@end

@interface XCUIDevice : NSObject
@property(class, readonly, strong) XCUIDevice *sharedDevice NS_SWIFT_NAME(shared);
@property XCUIDeviceAppearance appearance;
@property(strong, nullable) XCUILocation *location;
@property UIDeviceOrientation orientation;
@property(readonly, strong) XCUISiriService *siriService;
@property(readonly) BOOL supportsPointerInteraction;
@property(readonly, strong) XCUISystem *system;
- (BOOL)hasHardwareButton:(XCUIDeviceButton)button;
- (void)pressButton:(XCUIDeviceButton)button NS_SWIFT_NAME(press(_:));
@end

NS_ASSUME_NONNULL_END
#endif
