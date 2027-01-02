#import <UIKit/UIKit.h>

@class TGBoard, TGMoveResult;

@interface TGBoardView : UIView

/// Shows a position at once, without animation.
- (void)showBoard:(TGBoard *)board;
/// Animates a move: tiles slide, equal ones pop, the new one grows. A move still running is finished first.
- (void)animateMove:(TGMoveResult *)move onBoard:(TGBoard *)board completion:(void (^)(BOOL finished))completion;

@end
