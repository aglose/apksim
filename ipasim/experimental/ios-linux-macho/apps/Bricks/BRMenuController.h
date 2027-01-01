#import <UIKit/UIKit.h>
#import "BRGameController.h"

/* NSUserDefaults: the five best games, best first; each a dictionary of "score", "level" and "date". */
extern NSString * const BRScoresKey;

@interface BRMenuController : UIViewController <BRGameControllerDelegate>
{
  UILabel *titleLabel;
  NSArray *buttons, *scoreLabels;
  UIButton *soundButton;
}
@end
