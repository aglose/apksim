#ifndef APX_UITABLEVIEWCONTROLLER_H
#define APX_UITABLEVIEWCONTROLLER_H
#import <UIKit/UIViewController.h>
#import <UIKit/UITableView.h>
#import <UIKit/UIRefreshControl.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UITableViewController : UIViewController <UITableViewDelegate, UITableViewDataSource>
- (instancetype)initWithStyle:(UITableViewStyle)style NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSString *)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@property(nonatomic, strong, null_resettable) UITableView *tableView;
@property (nonatomic) BOOL clearsSelectionOnViewWillAppear;
@property(nonatomic, strong, nullable) UIRefreshControl *refreshControl;
@end
NS_ASSUME_NONNULL_END
#endif
