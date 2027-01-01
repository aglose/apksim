#import <UIKit/UIKit.h>

@class TGGame, TGGameStore;

@interface TGGameViewController : UIViewController

- (instancetype)initWithGame:(TGGame *)game store:(TGGameStore *)store NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
- (instancetype)initWithNibName:(NSString *)nibName bundle:(NSBundle *)bundle NS_UNAVAILABLE;

@end
