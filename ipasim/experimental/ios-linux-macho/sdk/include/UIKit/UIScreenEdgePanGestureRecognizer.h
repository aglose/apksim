#ifndef APX_UISCREENEDGEPANGESTURERECOGNIZER_H
#define APX_UISCREENEDGEPANGESTURERECOGNIZER_H
#import <UIKit/UIPanGestureRecognizer.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIScreenEdgePanGestureRecognizer : UIPanGestureRecognizer
@property(readwrite, nonatomic, assign) UIRectEdge edges;
@end
NS_ASSUME_NONNULL_END
#endif
