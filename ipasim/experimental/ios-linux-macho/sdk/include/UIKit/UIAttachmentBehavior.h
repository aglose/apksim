#ifndef APX_UIATTACHMENTBEHAVIOR_H
#define APX_UIATTACHMENTBEHAVIOR_H
#import <UIKit/UIDynamicBehavior.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIAttachmentBehaviorType) {
  UIAttachmentBehaviorTypeItems,
  UIAttachmentBehaviorTypeAnchor
} NS_SWIFT_NAME(UIAttachmentBehavior.AttachmentType);
NS_SWIFT_UI_ACTOR
@interface UIAttachmentBehavior : UIDynamicBehavior
- (instancetype)initWithItem:(id<UIDynamicItem>)item attachedToAnchor:(CGPoint)point;
- (instancetype)initWithItem:(id<UIDynamicItem>)item
            offsetFromCenter:(UIOffset)offset
            attachedToAnchor:(CGPoint)point NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithItem:(id<UIDynamicItem>)item1 attachedToItem:(id<UIDynamicItem>)item2;
- (instancetype)initWithItem:(id<UIDynamicItem>)item1
            offsetFromCenter:(UIOffset)offset1
              attachedToItem:(id<UIDynamicItem>)item2
            offsetFromCenter:(UIOffset)offset2 NS_DESIGNATED_INITIALIZER;
+ (instancetype)limitAttachmentWithItem:(id<UIDynamicItem>)item1
                       offsetFromCenter:(UIOffset)offset1
                         attachedToItem:(id<UIDynamicItem>)item2
                       offsetFromCenter:(UIOffset)offset2;
+ (instancetype)fixedAttachmentWithItem:(id<UIDynamicItem>)item1
                         attachedToItem:(id<UIDynamicItem>)item2
                       attachmentAnchor:(CGPoint)point;
+ (instancetype)pinAttachmentWithItem:(id<UIDynamicItem>)item1
                       attachedToItem:(id<UIDynamicItem>)item2
                     attachmentAnchor:(CGPoint)point;
@property(nonatomic, readonly, copy) NSArray<id<UIDynamicItem>> *items;
@property(readonly, nonatomic) UIAttachmentBehaviorType attachedBehaviorType;
@property(readwrite, nonatomic) CGPoint anchorPoint;
@property(readwrite, nonatomic) CGFloat length;
@property(readwrite, nonatomic) CGFloat damping;
@property(readwrite, nonatomic) CGFloat frequency;
@end
NS_ASSUME_NONNULL_END
#endif
