// The rectangle that a pointer draws around what is to be selected.
#ifndef APX_UIBANDSELECTIONINTERACTION_H
#define APX_UIBANDSELECTIONINTERACTION_H
#import <UIKit/UIInteraction.h>
#import <UIKit/UIKeyCommand.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIBandSelectionInteractionState) {
  UIBandSelectionInteractionStatePossible, UIBandSelectionInteractionStateBegan, UIBandSelectionInteractionStateSelecting,
  UIBandSelectionInteractionStateEnded
} NS_SWIFT_NAME(UIBandSelectionInteraction.State);
NS_SWIFT_UI_ACTOR
@interface UIBandSelectionInteraction : NSObject <UIInteraction>
- (instancetype)initWithSelectionHandler:(void (^)(UIBandSelectionInteraction *interaction))selectionHandler NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly) UIBandSelectionInteractionState state;
@property (nonatomic, readonly) CGRect selectionRect NS_REFINED_FOR_SWIFT;  // null while there is none
@property (nonatomic, readonly) UIKeyModifierFlags initialModifierFlags;
@property (nonatomic, copy, nullable) BOOL (^shouldBeginHandler)(UIBandSelectionInteraction *interaction, CGPoint point);
@end
NS_ASSUME_NONNULL_END
#endif
