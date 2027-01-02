#ifndef APX_UIACCESSIBILITY_H
#define APX_UIACCESSIBILITY_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIAccessibilityConstants.h>
#import <UIKit/UIGeometry.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@class UIBezierPath, UIAccessibilityCustomAction;
typedef NS_ENUM(NSInteger, UIAccessibilityNavigationStyle) {
  UIAccessibilityNavigationStyleAutomatic,
  UIAccessibilityNavigationStyleSeparate,
  UIAccessibilityNavigationStyleCombined
};
typedef NS_ENUM(NSInteger, UIAccessibilityContainerType) {
  UIAccessibilityContainerTypeNone, UIAccessibilityContainerTypeDataTable, UIAccessibilityContainerTypeList,
  UIAccessibilityContainerTypeLandmark, UIAccessibilityContainerTypeSemanticGroup
};
typedef NS_ENUM(NSInteger, UIAccessibilityScrollDirection) {
  UIAccessibilityScrollDirectionRight = 1, UIAccessibilityScrollDirectionLeft, UIAccessibilityScrollDirectionUp,
  UIAccessibilityScrollDirectionDown, UIAccessibilityScrollDirectionNext, UIAccessibilityScrollDirectionPrevious
};
UIKIT_EXTERN CGRect UIAccessibilityConvertFrameToScreenCoordinates(CGRect rect, UIView *view)
    NS_SWIFT_NAME(UIAccessibility.convertToScreenCoordinates(_:in:));
UIKIT_EXTERN UIBezierPath *UIAccessibilityConvertPathToScreenCoordinates(UIBezierPath *path, UIView *view)
    NS_SWIFT_NAME(UIAccessibility.convertToScreenCoordinates(_:in:));
@interface NSObject (UIAccessibility)
@property(nonatomic) BOOL isAccessibilityElement;
@property(nonatomic, copy, nullable) NSString *accessibilityLabel;
@property(nonatomic, copy, nullable) NSAttributedString *accessibilityAttributedLabel;
@property(nonatomic, copy, nullable) NSString *accessibilityHint;
@property(nonatomic, copy, nullable) NSAttributedString *accessibilityAttributedHint;
@property(nonatomic, copy, nullable) NSString *accessibilityValue;
@property(nonatomic, copy, nullable) NSAttributedString *accessibilityAttributedValue;
@property(nonatomic) UIAccessibilityTraits accessibilityTraits;
@property(nonatomic) CGRect accessibilityFrame;
@property(nonatomic, copy, nullable) UIBezierPath *accessibilityPath;
@property(nonatomic) CGPoint accessibilityActivationPoint;
@property(nonatomic, strong, nullable) NSString *accessibilityLanguage;
@property(nonatomic) BOOL accessibilityElementsHidden;
@property(nonatomic) BOOL accessibilityViewIsModal;
@property(nonatomic) BOOL shouldGroupAccessibilityChildren;
@property(nonatomic) UIAccessibilityNavigationStyle accessibilityNavigationStyle;
@property(nonatomic) BOOL accessibilityRespondsToUserInteraction;
@property(nonatomic, strong, null_resettable) NSArray<NSString *> *accessibilityUserInputLabels;
@property(nonatomic, copy, nullable) UIAccessibilityTextualContext accessibilityTextualContext;
@end
@interface NSObject (UIAccessibilityContainer)
- (NSInteger)accessibilityElementCount;
- (nullable id)accessibilityElementAtIndex:(NSInteger)index;
- (NSInteger)indexOfAccessibilityElement:(id)element;
@property(nonatomic, strong, nullable) NSArray *accessibilityElements;
@property(nonatomic, strong, nullable) NSArray *automationElements;
@property(nonatomic) UIAccessibilityContainerType accessibilityContainerType;
@end
@interface NSObject (UIAccessibilityFocus)
- (void)accessibilityElementDidBecomeFocused;
- (void)accessibilityElementDidLoseFocus;
- (BOOL)accessibilityElementIsFocused;
@end
@interface NSObject (UIAccessibilityAction)
- (BOOL)accessibilityActivate;
- (void)accessibilityIncrement;
- (void)accessibilityDecrement;
- (BOOL)accessibilityScroll:(UIAccessibilityScrollDirection)direction;
- (BOOL)accessibilityZoomInAtPoint:(CGPoint)point;
- (BOOL)accessibilityZoomOutAtPoint:(CGPoint)point;
- (BOOL)accessibilityPerformEscape;
- (BOOL)accessibilityPerformMagicTap;
@property(nonatomic, strong, nullable) NSArray<UIAccessibilityCustomAction *> *accessibilityCustomActions;
@end
@protocol UIAccessibilityIdentification <NSObject>
@property(nonatomic, copy, nullable) NSString *accessibilityIdentifier;
@end
@interface UIView (UIAccessibilityIdentification) <UIAccessibilityIdentification>
@property(nonatomic) BOOL accessibilityIgnoresInvertColors;
@end
typedef BOOL (^UIAccessibilityCustomActionHandler)(UIAccessibilityCustomAction *customAction);
NS_SWIFT_UI_ACTOR
@interface UIAccessibilityCustomAction : NSObject
- (instancetype)initWithName:(NSString *)name target:(nullable id)target selector:(SEL)selector;
- (instancetype)initWithName:(NSString *)name actionHandler:(nullable UIAccessibilityCustomActionHandler)actionHandler;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSAttributedString *attributedName;
@property(nonatomic, weak, nullable) id target;
@property(nonatomic, assign) SEL selector;
@property(nonatomic, copy, nullable) UIAccessibilityCustomActionHandler actionHandler;
@end
UIKIT_EXTERN void UIAccessibilityPostNotification(UIAccessibilityNotifications notification, id _Nullable argument)
    NS_SWIFT_NAME(UIAccessibility.post(notification:argument:));
UIKIT_EXTERN BOOL UIAccessibilityIsVoiceOverRunning(void) NS_SWIFT_NAME(getter:UIAccessibility.isVoiceOverRunning());
UIKIT_EXTERN BOOL UIAccessibilityIsMonoAudioEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isMonoAudioEnabled());
UIKIT_EXTERN BOOL UIAccessibilityIsClosedCaptioningEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isClosedCaptioningEnabled());
UIKIT_EXTERN BOOL UIAccessibilityIsInvertColorsEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isInvertColorsEnabled());
UIKIT_EXTERN BOOL UIAccessibilityIsGuidedAccessEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isGuidedAccessEnabled());
UIKIT_EXTERN BOOL UIAccessibilityIsBoldTextEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isBoldTextEnabled());
UIKIT_EXTERN BOOL UIAccessibilityButtonShapesEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.buttonShapesEnabled());
UIKIT_EXTERN BOOL UIAccessibilityIsGrayscaleEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isGrayscaleEnabled());
UIKIT_EXTERN BOOL UIAccessibilityIsReduceTransparencyEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isReduceTransparencyEnabled());
UIKIT_EXTERN BOOL UIAccessibilityIsReduceMotionEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isReduceMotionEnabled());
UIKIT_EXTERN BOOL UIAccessibilityPrefersCrossFadeTransitions(void) NS_SWIFT_NAME(getter:UIAccessibility.prefersCrossFadeTransitions());
UIKIT_EXTERN BOOL UIAccessibilityIsVideoAutoplayEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isVideoAutoplayEnabled());
UIKIT_EXTERN BOOL UIAccessibilityDarkerSystemColorsEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isDarkerSystemColorsEnabled());
UIKIT_EXTERN BOOL UIAccessibilityIsSwitchControlRunning(void) NS_SWIFT_NAME(getter:UIAccessibility.isSwitchControlRunning());
UIKIT_EXTERN BOOL UIAccessibilityIsSpeakSelectionEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isSpeakSelectionEnabled());
UIKIT_EXTERN BOOL UIAccessibilityIsSpeakScreenEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isSpeakScreenEnabled());
UIKIT_EXTERN BOOL UIAccessibilityIsShakeToUndoEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isShakeToUndoEnabled());
UIKIT_EXTERN BOOL UIAccessibilityIsAssistiveTouchRunning(void) NS_SWIFT_NAME(getter:UIAccessibility.isAssistiveTouchRunning());
UIKIT_EXTERN BOOL UIAccessibilityShouldDifferentiateWithoutColor(void)
    NS_SWIFT_NAME(getter:UIAccessibility.shouldDifferentiateWithoutColor());
UIKIT_EXTERN BOOL UIAccessibilityIsOnOffSwitchLabelsEnabled(void) NS_SWIFT_NAME(getter:UIAccessibility.isOnOffSwitchLabelsEnabled());
UIKIT_EXTERN id _Nullable UIAccessibilityFocusedElement(UIAccessibilityAssistiveTechnologyIdentifier _Nullable assistiveTechnologyIdentifier) NS_SWIFT_NAME(UIAccessibility.focusedElement(using:));
NS_ASSUME_NONNULL_END
#endif
