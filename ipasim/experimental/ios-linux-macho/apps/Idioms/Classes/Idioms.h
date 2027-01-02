#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#define SCREEN_WIDTH ([UIScreen mainScreen].bounds.size.width)
#define SCREEN_HEIGHT ([UIScreen mainScreen].bounds.size.height)
#define IS_IPHONE_X ([UIApplication sharedApplication].statusBarFrame.size.height > 20)
#define RGB(r, g, b) [UIColor colorWithRed:(r) / 255.0 green:(g) / 255.0 blue:(b) / 255.0 alpha:1.0]
#define kThemeColor RGB(220, 60, 40)

void swizzle(Class c, SEL old, SEL new);
int guardsTaken(void);
UIImage *imageOfColor(UIColor *color, CGSize size);
UIImage *disc(UIColor *color, CGFloat size);

// A table of names and what became of them.
@interface ResultsViewController : UITableViewController
- (void)show:(NSString *)name as:(id)value;
- (void)show:(NSString *)name of:(id (^)(void))block;  // the value, or the name of the exception
@end
@interface KeysViewController : ResultsViewController
@end
@interface GuardsViewController : ResultsViewController
@end
@interface SwizzlesViewController : ResultsViewController
@end
@interface AlertsViewController : UITableViewController
@end
@interface FadeViewController : UITableViewController
@end
@interface WindowsViewController : UIViewController
@end
@interface FieldsViewController : UIViewController
@end
@interface PagesViewController : UIViewController
@end
@interface CellsViewController : UITableViewController
@end
@interface OldListViewController : UIViewController
@end
@interface BannerViewController : UIViewController
@end
@interface DrawerViewController : UIViewController
@end
@interface OldViewController : UIViewController
@end
@interface MoreViewController : UIViewController
@end
@interface FormViewController : UIViewController
@end
@interface MenuViewController : UITableViewController
@end
@interface IdiomTabBarController : UITabBarController
@end
@interface IdiomNavigationController : UINavigationController
@end
