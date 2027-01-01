#import <UIKit/UIKit.h>

@class ExpenseStore;

@interface BudgetAppDelegate : NSObject <UIApplicationDelegate>
{
	UIWindow *window;
	UINavigationController *navigationController;
	ExpenseStore *store;
}

@property (nonatomic, retain) UIWindow *window;

@end
