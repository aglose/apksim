#ifndef APX_UISEARCHDISPLAYCONTROLLER_H
#define APX_UISEARCHDISPLAYCONTROLLER_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
#import <UIKit/UITableView.h>
NS_ASSUME_NONNULL_BEGIN
@class UISearchBar, UIViewController, UINavigationItem;
@protocol UISearchDisplayDelegate;

// Apps that are built with the SDK of iOS 13 or later get an exception when they make one: UISearchController is its successor.
NS_SWIFT_UI_ACTOR
@interface UISearchDisplayController : NSObject
- (instancetype)initWithSearchBar:(UISearchBar *)searchBar contentsController:(UIViewController *)viewController;
@property(nonatomic, weak, nullable) id<UISearchDisplayDelegate> delegate;
@property(nonatomic, getter=isActive) BOOL active;
- (void)setActive:(BOOL)visible animated:(BOOL)animated;
@property(nonatomic, readonly) UISearchBar *searchBar;
@property(nonatomic, readonly) UIViewController *searchContentsController;
@property(nonatomic, readonly) UITableView *searchResultsTableView;
@property(nonatomic, weak, nullable) id<UITableViewDataSource> searchResultsDataSource;
@property(nonatomic, weak, nullable) id<UITableViewDelegate> searchResultsDelegate;
@property(nonatomic, copy, nullable) NSString *searchResultsTitle;
@property(nonatomic) BOOL displaysSearchBarInNavigationBar;
@property(nonatomic, readonly, nullable) UINavigationItem *navigationItem;
@end

NS_SWIFT_UI_ACTOR
@protocol UISearchDisplayDelegate <NSObject>
@optional
- (void)searchDisplayControllerWillBeginSearch:(UISearchDisplayController *)controller;
- (void)searchDisplayControllerDidBeginSearch:(UISearchDisplayController *)controller;
- (void)searchDisplayControllerWillEndSearch:(UISearchDisplayController *)controller;
- (void)searchDisplayControllerDidEndSearch:(UISearchDisplayController *)controller;
- (void)searchDisplayController:(UISearchDisplayController *)controller didLoadSearchResultsTableView:(UITableView *)tableView;
- (void)searchDisplayController:(UISearchDisplayController *)controller
    willUnloadSearchResultsTableView:(UITableView *)tableView;
- (void)searchDisplayController:(UISearchDisplayController *)controller
    willShowSearchResultsTableView:(UITableView *)tableView;
- (void)searchDisplayController:(UISearchDisplayController *)controller didShowSearchResultsTableView:(UITableView *)tableView;
- (void)searchDisplayController:(UISearchDisplayController *)controller
    willHideSearchResultsTableView:(UITableView *)tableView;
- (void)searchDisplayController:(UISearchDisplayController *)controller didHideSearchResultsTableView:(UITableView *)tableView;
- (BOOL)searchDisplayController:(UISearchDisplayController *)controller shouldReloadTableForSearchString:(nullable NSString *)string;
- (BOOL)searchDisplayController:(UISearchDisplayController *)controller shouldReloadTableForSearchScope:(NSInteger)scope;
@end
NS_ASSUME_NONNULL_END
#endif
