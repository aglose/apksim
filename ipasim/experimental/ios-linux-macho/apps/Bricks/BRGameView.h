#import <UIKit/UIKit.h>
#include "BRWorld.h"

@class BRLevelPack;

/* Draws a world the controller owns. Only what moved is drawn again. */
@interface BRGameView : UIView
{
  BRWorld *world;
  BRLevelPack *pack;
  CGGradientRef background;
  CGRect ballDrawn, paddleDrawn;
}

@property (nonatomic, assign) BRWorld *world;

- (id)initWithFrame:(CGRect)frame pack:(BRLevelPack *)aPack;
/* Marks the places the ball, the paddle and the hit bricks were and are. */
- (void)worldMoved;
- (float)fieldXForPoint:(CGPoint)point;

@end
