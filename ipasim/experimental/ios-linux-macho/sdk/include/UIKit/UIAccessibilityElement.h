#ifndef APX_UIACCESSIBILITYELEMENT_H
#define APX_UIACCESSIBILITYELEMENT_H
#import <UIKit/UIAccessibility.h>
#import <UIKit/UIResponder.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIAccessibilityElement : UIResponder <UIAccessibilityIdentification>
- (instancetype)initWithAccessibilityContainer:(id)container;
@property(nonatomic, weak, nullable) id accessibilityContainer;
@property(nonatomic) CGRect accessibilityFrameInContainerSpace;
@end
NS_ASSUME_NONNULL_END
#endif
