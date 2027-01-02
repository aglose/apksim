// The accessibility properties any object has, kept beside it. Nothing reads the screen aloud here; the control
// channel's `nodes` and `tap-text` read them.
#import "UIKitCore_Private.h"
#import <objc/message.h>
#import <objc/runtime.h>

UIAccessibilityTraits UIAccessibilityTraitNone = 0, UIAccessibilityTraitButton = 1 << 0,
                      UIAccessibilityTraitLink = 1 << 1, UIAccessibilityTraitImage = 1 << 2,
                      UIAccessibilityTraitSelected = 1 << 3, UIAccessibilityTraitPlaysSound = 1 << 4,
                      UIAccessibilityTraitKeyboardKey = 1 << 5, UIAccessibilityTraitStaticText = 1 << 6,
                      UIAccessibilityTraitSummaryElement = 1 << 7, UIAccessibilityTraitNotEnabled = 1 << 8,
                      UIAccessibilityTraitUpdatesFrequently = 1 << 9, UIAccessibilityTraitSearchField = 1 << 10,
                      UIAccessibilityTraitStartsMediaSession = 1 << 11, UIAccessibilityTraitAdjustable = 1 << 12,
                      UIAccessibilityTraitAllowsDirectInteraction = 1 << 13,
                      UIAccessibilityTraitCausesPageTurn = 1 << 14, UIAccessibilityTraitTabBar = 1 << 15,
                      UIAccessibilityTraitHeader = 1 << 16, UIAccessibilityTraitSupportsZoom = 1 << 17;
UIAccessibilityNotifications UIAccessibilityScreenChangedNotification = 1000,
                             UIAccessibilityLayoutChangedNotification = 1001,
                             UIAccessibilityAnnouncementNotification = 1008,
                             UIAccessibilityPageScrolledNotification = 1009,
                             UIAccessibilityPauseAssistiveTechnologyNotification = 1010,
                             UIAccessibilityResumeAssistiveTechnologyNotification = 1011;
#define NAME(n) NSNotificationName const n = @ #n
NAME(UIAccessibilityAnnouncementDidFinishNotification);
NAME(UIAccessibilityElementFocusedNotification);
NAME(UIAccessibilityVoiceOverStatusDidChangeNotification);
NAME(UIAccessibilityMonoAudioStatusDidChangeNotification);
NAME(UIAccessibilityClosedCaptioningStatusDidChangeNotification);
NAME(UIAccessibilityInvertColorsStatusDidChangeNotification);
NAME(UIAccessibilityGuidedAccessStatusDidChangeNotification);
NAME(UIAccessibilityBoldTextStatusDidChangeNotification);
NAME(UIAccessibilityGrayscaleStatusDidChangeNotification);
NAME(UIAccessibilityReduceTransparencyStatusDidChangeNotification);
NAME(UIAccessibilityReduceMotionStatusDidChangeNotification);
NAME(UIAccessibilityDarkerSystemColorsStatusDidChangeNotification);
NAME(UIAccessibilitySwitchControlStatusDidChangeNotification);
NAME(UIAccessibilitySpeakSelectionStatusDidChangeNotification);
NAME(UIAccessibilitySpeakScreenStatusDidChangeNotification);
NAME(UIAccessibilityShakeToUndoDidChangeNotification);
NAME(UIAccessibilityAssistiveTouchStatusDidChangeNotification);
NAME(UIAccessibilityButtonShapesEnabledStatusDidChangeNotification);
NAME(UIAccessibilityOnOffSwitchLabelsDidChangeNotification);
NAME(UIAccessibilityVideoAutoplayStatusDidChangeNotification);
NAME(UIAccessibilityPrefersCrossFadeTransitionsStatusDidChangeNotification);
#undef NAME
#define NAME(n) NSString *const n = @ #n
NAME(UIAccessibilityAnnouncementKeyStringValue);
NAME(UIAccessibilityAnnouncementKeyWasSuccessful);
NAME(UIAccessibilityFocusedElementKey);
NAME(UIAccessibilityUnfocusedElementKey);
NAME(UIAccessibilityAssistiveTechnologyKey);
NAME(UIAccessibilityNotificationVoiceOverIdentifier);
NAME(UIAccessibilityNotificationSwitchControlIdentifier);
NAME(UIAccessibilityTextualContextWordProcessing);
NAME(UIAccessibilityTextualContextNarrative);
NAME(UIAccessibilityTextualContextMessaging);
NAME(UIAccessibilityTextualContextSpreadsheet);
NAME(UIAccessibilityTextualContextFileSystem);
NAME(UIAccessibilityTextualContextSourceCode);
NAME(UIAccessibilityTextualContextConsole);
NAME(UIAccessibilitySpeechAttributePitch);
NAME(UIAccessibilitySpeechAttributeSpellOut);
NAME(UIAccessibilitySpeechAttributeLanguage);
NAME(UIAccessibilitySpeechAttributePunctuation);
NAME(UIAccessibilitySpeechAttributeQueueAnnouncement);
NAME(UIAccessibilityTextAttributeHeadingLevel);
NAME(UIAccessibilitySpeechAttributeIPANotation);
NAME(UIAccessibilitySpeechAttributeAnnouncementPriority);
NAME(UIAccessibilityTextAttributeCustom);
NAME(UIAccessibilityTextAttributeContext);
NAME(UIAccessibilityPriorityHigh);
NAME(UIAccessibilityPriorityDefault);
NAME(UIAccessibilityPriorityLow);

CGRect UIAccessibilityConvertFrameToScreenCoordinates(CGRect rect, UIView *view) {
  return [view convertRect:rect toCoordinateSpace:[UIScreen mainScreen].coordinateSpace];
}
UIBezierPath *UIAccessibilityConvertPathToScreenCoordinates(UIBezierPath *path, UIView *view) {
  CGPoint a = UIAccessibilityConvertFrameToScreenCoordinates(CGRectZero, view).origin;
  UIBezierPath *p = [path copy];
  [p applyTransform:CGAffineTransformMakeTranslation(a.x, a.y)];
  return p;
}
void UIAccessibilityPostNotification(UIAccessibilityNotifications notification, id argument) {
  if (notification == UIAccessibilityScreenChangedNotification || notification == UIAccessibilityLayoutChangedNotification)
    return ApxAccessibilityMoved(notification, argument);
  if (notification != UIAccessibilityAnnouncementNotification || !argument) return;
  id text = [argument isKindOfClass:[NSAttributedString class]] ? [argument string] : argument;
  dispatch_async(dispatch_get_main_queue(), ^{
    [[NSNotificationCenter defaultCenter]
        postNotificationName:UIAccessibilityAnnouncementDidFinishNotification
                      object:nil
                    userInfo:@{UIAccessibilityAnnouncementKeyStringValue : text,
                               UIAccessibilityAnnouncementKeyWasSuccessful : @YES}];
  });
}
void _ApxAccessibilityPost(int what, id argument) {
  UIAccessibilityNotifications all[] = {UIAccessibilityAnnouncementNotification, UIAccessibilityLayoutChangedNotification, UIAccessibilityScreenChangedNotification,
                                        UIAccessibilityPageScrolledNotification};
  if (what >= 0 && what < 4) UIAccessibilityPostNotification(all[what], argument);
}
// Everything is off, as on a phone out of its box. The control command `voiceover on` says that VoiceOver runs; nobody speaks, and VoiceOver.m
// has its cursor.
BOOL UIAccessibilityIsVoiceOverRunning(void) { return apx_param("voiceOver") != NULL; }
#define OFF(name) BOOL name(void) { return NO; }
OFF(UIAccessibilityIsMonoAudioEnabled)
OFF(UIAccessibilityIsClosedCaptioningEnabled)
OFF(UIAccessibilityIsInvertColorsEnabled)
OFF(UIAccessibilityIsGuidedAccessEnabled)
OFF(UIAccessibilityIsBoldTextEnabled)
OFF(UIAccessibilityButtonShapesEnabled)
OFF(UIAccessibilityIsGrayscaleEnabled)
OFF(UIAccessibilityIsReduceTransparencyEnabled)
OFF(UIAccessibilityIsReduceMotionEnabled)
OFF(UIAccessibilityPrefersCrossFadeTransitions)
OFF(UIAccessibilityDarkerSystemColorsEnabled)
OFF(UIAccessibilityIsSwitchControlRunning)
OFF(UIAccessibilityIsSpeakSelectionEnabled)
OFF(UIAccessibilityIsSpeakScreenEnabled)
OFF(UIAccessibilityIsAssistiveTouchRunning)
OFF(UIAccessibilityShouldDifferentiateWithoutColor)
OFF(UIAccessibilityIsOnOffSwitchLabelsEnabled)
BOOL UIAccessibilityIsVideoAutoplayEnabled(void) { return YES; }
BOOL UIAccessibilityIsShakeToUndoEnabled(void) { return YES; }

// ---- What an app set, per object ----
static const char kStore;
static id get(id object, NSString *key) {
  NSDictionary *d = objc_getAssociatedObject(object, &kStore);
  return d[key];
}
static void set(id object, NSString *key, id value) {
  NSMutableDictionary *d = objc_getAssociatedObject(object, &kStore);
  if (!d) {
    if (!value) return;
    d = [NSMutableDictionary dictionary];
    objc_setAssociatedObject(object, &kStore, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  d[key] = value;
}
static NSAttributedString *rich(NSString *s) { return s ? [[NSAttributedString alloc] initWithString:s] : nil; }

@implementation NSObject (UIAccessibility)
- (BOOL)isAccessibilityElement {
  NSNumber *n = get(self, @"element");
  if (n) return n.boolValue;
  return [self isKindOfClass:[UILabel class]] || [self isKindOfClass:[UIControl class]] ||
         [self isKindOfClass:[UIAccessibilityElement class]];
}
- (void)setIsAccessibilityElement:(BOOL)on {
  set(self, @"element", @(on));
}
- (NSString *)accessibilityLabel {
  id v = get(self, @"label");
  return [v isKindOfClass:[NSAttributedString class]] ? [v string] : v;
}
- (void)setAccessibilityLabel:(NSString *)label {
  set(self, @"label", [label copy]);
}
- (NSAttributedString *)accessibilityAttributedLabel {
  id v = get(self, @"label");
  return [v isKindOfClass:[NSAttributedString class]] ? v : rich(self.accessibilityLabel);
}
- (void)setAccessibilityAttributedLabel:(NSAttributedString *)label {
  set(self, @"label", [label copy]);
}
- (NSString *)accessibilityHint {
  id v = get(self, @"hint");
  return [v isKindOfClass:[NSAttributedString class]] ? [v string] : v;
}
- (void)setAccessibilityHint:(NSString *)hint {
  set(self, @"hint", [hint copy]);
}
- (NSAttributedString *)accessibilityAttributedHint {
  id v = get(self, @"hint");
  return [v isKindOfClass:[NSAttributedString class]] ? v : rich(self.accessibilityHint);
}
- (void)setAccessibilityAttributedHint:(NSAttributedString *)hint {
  set(self, @"hint", [hint copy]);
}
- (NSString *)accessibilityValue {
  id v = get(self, @"value");
  return [v isKindOfClass:[NSAttributedString class]] ? [v string] : v;
}
- (void)setAccessibilityValue:(NSString *)value {
  set(self, @"value", [value copy]);
}
- (NSAttributedString *)accessibilityAttributedValue {
  id v = get(self, @"value");
  return [v isKindOfClass:[NSAttributedString class]] ? v : rich(self.accessibilityValue);
}
- (void)setAccessibilityAttributedValue:(NSAttributedString *)value {
  set(self, @"value", [value copy]);
}
- (UIAccessibilityTraits)accessibilityTraits {
  return [get(self, @"traits") unsignedLongLongValue];
}
- (void)setAccessibilityTraits:(UIAccessibilityTraits)traits {
  set(self, @"traits", @(traits));
}
- (CGRect)accessibilityFrame {
  NSValue *v = get(self, @"frame");
  if (v) return v.CGRectValue;
  if (![self isKindOfClass:[UIView class]]) return CGRectZero;
  return UIAccessibilityConvertFrameToScreenCoordinates(((UIView *)self).bounds, (UIView *)self);
}
- (void)setAccessibilityFrame:(CGRect)frame {
  set(self, @"frame", [NSValue valueWithCGRect:frame]);
}
- (UIBezierPath *)accessibilityPath {
  return get(self, @"path");
}
- (void)setAccessibilityPath:(UIBezierPath *)path {
  set(self, @"path", [path copy]);
}
- (CGPoint)accessibilityActivationPoint {
  NSValue *v = get(self, @"point");
  if (v) return v.CGPointValue;
  CGRect f = self.accessibilityFrame;
  return CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
}
- (void)setAccessibilityActivationPoint:(CGPoint)point {
  set(self, @"point", [NSValue valueWithCGPoint:point]);
}
- (NSString *)accessibilityLanguage {
  return get(self, @"language");
}
- (void)setAccessibilityLanguage:(NSString *)language {
  set(self, @"language", language);
}
- (BOOL)accessibilityElementsHidden {
  return [get(self, @"hidden") boolValue];
}
- (void)setAccessibilityElementsHidden:(BOOL)on {
  set(self, @"hidden", @(on));
}
- (BOOL)accessibilityViewIsModal {
  return [get(self, @"modal") boolValue];
}
- (void)setAccessibilityViewIsModal:(BOOL)on {
  set(self, @"modal", @(on));
}
- (BOOL)shouldGroupAccessibilityChildren {
  return [get(self, @"group") boolValue];
}
- (void)setShouldGroupAccessibilityChildren:(BOOL)on {
  set(self, @"group", @(on));
}
- (UIAccessibilityNavigationStyle)accessibilityNavigationStyle {
  return [get(self, @"navigation") integerValue];
}
- (void)setAccessibilityNavigationStyle:(UIAccessibilityNavigationStyle)style {
  set(self, @"navigation", @(style));
}
- (BOOL)accessibilityRespondsToUserInteraction {
  NSNumber *n = get(self, @"responds");
  return n ? n.boolValue : [self isKindOfClass:[UIControl class]];
}
- (void)setAccessibilityRespondsToUserInteraction:(BOOL)on {
  set(self, @"responds", @(on));
}
- (NSArray<NSString *> *)accessibilityUserInputLabels {
  return get(self, @"input");
}
- (void)setAccessibilityUserInputLabels:(NSArray<NSString *> *)labels {
  set(self, @"input", labels);
}
- (NSString *)accessibilityTextualContext {
  return get(self, @"context");
}
- (void)setAccessibilityTextualContext:(NSString *)context {
  set(self, @"context", [context copy]);
}
@end

@implementation NSObject (UIAccessibilityContainer)
- (NSArray *)accessibilityElements {
  return get(self, @"elements");
}
- (void)setAccessibilityElements:(NSArray *)elements {
  set(self, @"elements", elements);
}
// Kept for the app. UNDOCUMENTED: what automation makes of them; the command `nodes` shows the accessibility elements.
- (NSArray *)automationElements {
  return get(self, @"automation");
}
- (void)setAutomationElements:(NSArray *)elements {
  set(self, @"automation", elements);
}
- (NSInteger)accessibilityElementCount {
  NSArray *all = self.accessibilityElements;
  return all ? (NSInteger)all.count : NSNotFound;
}
- (id)accessibilityElementAtIndex:(NSInteger)index {
  NSArray *all = self.accessibilityElements;
  return index >= 0 && index < (NSInteger)all.count ? all[index] : nil;
}
- (NSInteger)indexOfAccessibilityElement:(id)element {
  NSArray *all = self.accessibilityElements;
  return all && element ? (NSInteger)[all indexOfObject:element] : NSNotFound;
}
- (UIAccessibilityContainerType)accessibilityContainerType {
  return [get(self, @"container") integerValue];
}
- (void)setAccessibilityContainerType:(UIAccessibilityContainerType)type {
  set(self, @"container", @(type));
}
@end
@implementation NSObject (UIAccessibilityFocus)
- (void)accessibilityElementDidBecomeFocused {
}
- (void)accessibilityElementDidLoseFocus {
}
- (BOOL)accessibilityElementIsFocused {
  return ApxAccessibilityIsFocused(self);
}
@end
@implementation NSObject (UIAccessibilityAction)
- (BOOL)accessibilityActivate {
  return NO;
}
- (void)accessibilityIncrement {
}
- (void)accessibilityDecrement {
}
- (BOOL)accessibilityScroll:(UIAccessibilityScrollDirection)direction {
  return NO;
}
- (BOOL)accessibilityZoomInAtPoint:(CGPoint)point {
  return NO;
}
- (BOOL)accessibilityZoomOutAtPoint:(CGPoint)point {
  return NO;
}
- (BOOL)accessibilityPerformEscape {
  return NO;
}
- (BOOL)accessibilityPerformMagicTap {
  return NO;
}
- (NSArray<UIAccessibilityCustomAction *> *)accessibilityCustomActions {
  return get(self, @"actions");
}
- (void)setAccessibilityCustomActions:(NSArray<UIAccessibilityCustomAction *> *)actions {
  set(self, @"actions", actions);
}
@end
@implementation UIAccessibilityLocationDescriptor
- (instancetype)initWithAttributedName:(NSAttributedString *)name point:(CGPoint)point inView:(UIView *)view {
  if ((self = [super init])) _attributedName = [name copy], _point = point, _view = view;
  return self;
}
- (instancetype)initWithName:(NSString *)name point:(CGPoint)point inView:(UIView *)view {
  return [self initWithAttributedName:[[NSAttributedString alloc] initWithString:name ?: @""] point:point inView:view];
}
- (instancetype)initWithName:(NSString *)name view:(UIView *)view {
  return [self initWithName:name point:[view convertPoint:view.accessibilityActivationPoint fromCoordinateSpace:[UIScreen mainScreen].coordinateSpace] inView:view];
}
- (NSString *)name { return _attributedName.string; }
@end
@implementation NSObject (UIAccessibilityDragging)
- (NSArray<UIAccessibilityLocationDescriptor *> *)accessibilityDragSourceDescriptors { return get(self, @"drags"); }
- (void)setAccessibilityDragSourceDescriptors:(NSArray<UIAccessibilityLocationDescriptor *> *)all { set(self, @"drags", [all copy]); }
- (NSArray<UIAccessibilityLocationDescriptor *> *)accessibilityDropPointDescriptors { return get(self, @"drops"); }
- (void)setAccessibilityDropPointDescriptors:(NSArray<UIAccessibilityLocationDescriptor *> *)all { set(self, @"drops", [all copy]); }
@end
@implementation UIView (UIAccessibilityIdentification)
- (NSString *)accessibilityIdentifier {
  return get(self, @"identifier");
}
- (void)setAccessibilityIdentifier:(NSString *)identifier {
  set(self, @"identifier", [identifier copy]);
}
- (BOOL)accessibilityIgnoresInvertColors {
  return [get(self, @"colors") boolValue];
}
- (void)setAccessibilityIgnoresInvertColors:(BOOL)on {
  set(self, @"colors", @(on));
}
@end

@implementation UIAccessibilityElement {
  __weak id _container;
  CGRect _local;
  BOOL _hasLocal;
  NSString *_identifier;
}
@synthesize accessibilityContainer = _container, accessibilityIdentifier = _identifier;
- (instancetype)initWithAccessibilityContainer:(id)container {
  if ((self = [super init])) _container = container;
  return self;
}
- (CGRect)accessibilityFrameInContainerSpace {
  return _local;
}
- (void)setAccessibilityFrameInContainerSpace:(CGRect)frame {
  _local = frame;
  _hasLocal = YES;
}
- (CGRect)accessibilityFrame {
  id c = _container;
  if (_hasLocal && [c isKindOfClass:[UIView class]]) return UIAccessibilityConvertFrameToScreenCoordinates(_local, c);
  return [super accessibilityFrame];
}
@end

@implementation UIAccessibilityCustomAction {
  __weak id _target;
  NSString *_name;
}
@synthesize name = _name, attributedName = _rich, target = _target, selector = _selector, actionHandler = _handler;
- (instancetype)initWithName:(NSString *)name target:(id)target selector:(SEL)selector {
  if ((self = [super init])) {
    _name = [name copy];
    _target = target;
    _selector = selector;
  }
  return self;
}
- (instancetype)initWithName:(NSString *)name actionHandler:(UIAccessibilityCustomActionHandler)handler {
  if ((self = [super init])) {
    _name = [name copy];
    _handler = [handler copy];
  }
  return self;
}
@end

NSArray *ApxAccessibilityElementsOf(id container) {
  if (!container) return nil;
  NSArray *all = [container accessibilityElements];
  if (all.count) return all;
  NSInteger n = [container accessibilityElementCount];
  if (n <= 0 || n == NSNotFound || n > 2048) return nil;
  NSMutableArray *made = [NSMutableArray array];
  for (NSInteger i = 0; i < n; i++) {
    id e = [container accessibilityElementAtIndex:i];
    if (e) [made addObject:e];
  }
  return made;
}
