#ifndef APX_UITARGETEDPREVIEW_H
#define APX_UITARGETEDPREVIEW_H
#import <UIKit/UIBezierPath.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIPreviewParameters : NSObject <NSCopying>
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithTextLineRects:(NSArray<NSValue *> *)textLineRects NS_DESIGNATED_INITIALIZER;
@property (nonatomic, copy, nullable) UIBezierPath *visiblePath, *shadowPath;
@property (nonatomic, copy, null_resettable) UIColor *backgroundColor;
@end
NS_SWIFT_UI_ACTOR
@interface UIPreviewTarget : NSObject <NSCopying>
- (instancetype)initWithContainer:(UIView *)container center:(CGPoint)center transform:(CGAffineTransform)transform NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithContainer:(UIView *)container center:(CGPoint)center;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) UIView *container;
@property (nonatomic, readonly) CGPoint center;
@property (nonatomic, readonly) CGAffineTransform transform;
@end
NS_SWIFT_UI_ACTOR
@interface UITargetedPreview : NSObject <NSCopying>
- (instancetype)initWithView:(UIView *)view parameters:(__kindof UIPreviewParameters *)parameters target:(__kindof UIPreviewTarget *)target NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithView:(UIView *)view parameters:(__kindof UIPreviewParameters *)parameters;
- (instancetype)initWithView:(UIView *)view;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) __kindof UIPreviewTarget *target;
@property (nonatomic, readonly) UIView *view;
@property (nonatomic, readonly, copy) __kindof UIPreviewParameters *parameters;
@property (nonatomic, readonly) CGSize size;
- (__kindof UITargetedPreview *)retargetedPreviewWithTarget:(__kindof UIPreviewTarget *)newTarget;
@end
NS_ASSUME_NONNULL_END
#endif
