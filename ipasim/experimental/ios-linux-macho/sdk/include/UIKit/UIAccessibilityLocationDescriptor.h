#ifndef APX_UIACCESSIBILITYLOCATIONDESCRIPTOR_H
#define APX_UIACCESSIBILITYLOCATIONDESCRIPTOR_H
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
// A place in a view and its name, from which something can be dragged or where it can be dropped. The command `voiceover drag` does it.
NS_SWIFT_UI_ACTOR
@interface UIAccessibilityLocationDescriptor : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithName:(NSString *)name view:(UIView *)view;
- (instancetype)initWithName:(NSString *)name point:(CGPoint)point inView:(UIView *)view NS_SWIFT_NAME(init(name:point:in:));
- (instancetype)initWithAttributedName:(NSAttributedString *)attributedName point:(CGPoint)point inView:(UIView *)view NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(attributedName:point:in:));
@property (nonatomic, readonly, weak, nullable) UIView *view;
@property (nonatomic, readonly) CGPoint point;
@property (nonatomic, readonly, strong) NSString *name;
@property (nonatomic, readonly, strong) NSAttributedString *attributedName;
@end
@interface NSObject (UIAccessibilityDragging)
@property (nonatomic, copy, nullable) NSArray<UIAccessibilityLocationDescriptor *> *accessibilityDragSourceDescriptors, *accessibilityDropPointDescriptors;
@end
NS_ASSUME_NONNULL_END
#endif
