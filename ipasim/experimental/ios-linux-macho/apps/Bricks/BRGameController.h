#import <UIKit/UIKit.h>
#include "BRWorld.h"

@class BRGameController, BRGameView, BRLevelPack;

@protocol BRGameControllerDelegate <NSObject>
/* The game is over or was given up. */
- (void)gameController:(BRGameController *)controller didEndWithScore:(NSInteger)score level:(NSUInteger)level;
@end

@interface BRGameController : UIViewController
{
  id<BRGameControllerDelegate> delegate;
  BRLevelPack *pack;
  BRWorld world;
  BRGameView *gameView;
  UILabel *scoreLabel, *levelLabel, *livesLabel, *messageLabel, *hintLabel;
  UIButton *pauseButton;
  UIView *pausePanel;
  CADisplayLink *link;
  CFTimeInterval lastFrame;
  UIImpactFeedbackGenerator *tick;
  NSInteger score, lives, demoBounces;
  NSUInteger level;
  BOOL demo, touching, over;
}

@property (nonatomic, assign) id<BRGameControllerDelegate> delegate;
@property (nonatomic, assign, getter=isDemo) BOOL demo;

- (id)initWithPack:(BRLevelPack *)aPack level:(NSUInteger)aLevel;

@end
