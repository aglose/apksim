#ifndef APX_UISEARCHCONTROLLER_H
#define APX_UISEARCHCONTROLLER_H
#import <UIKit/UIViewController.h>
#import <UIKit/UISearchBar.h>
NS_ASSUME_NONNULL_BEGIN
@class UISearchController;
NS_SWIFT_UI_ACTOR
@protocol UISearchControllerDelegate <NSObject>
@optional
- (void)willPresentSearchController:(UISearchController *)searchController;
- (void)didPresentSearchController:(UISearchController *)searchController;
- (void)willDismissSearchController:(UISearchController *)searchController;
- (void)didDismissSearchController:(UISearchController *)searchController;
- (void)presentSearchController:(UISearchController *)searchController;
@end
NS_SWIFT_UI_ACTOR
@protocol UISearchResultsUpdating <NSObject>
@required
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController;
@optional
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
                      selectingSearchSuggestion:(id<UISearchSuggestion>)searchSuggestion NS_SWIFT_NAME(updateSearchResults(for:selecting:));
@end
NS_SWIFT_UI_ACTOR
@interface UISearchController : UIViewController
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithSearchResultsController:(nullable UIViewController *)searchResultsController NS_DESIGNATED_INITIALIZER;
@property (nonatomic, weak, nullable) id<UISearchResultsUpdating> searchResultsUpdater;
@property (nonatomic, getter=isActive) BOOL active;
@property (nonatomic, weak, nullable) id<UISearchControllerDelegate> delegate;
@property (nonatomic) BOOL dimsBackgroundDuringPresentation;
@property (nonatomic) BOOL obscuresBackgroundDuringPresentation;
@property (nonatomic) BOOL hidesNavigationBarDuringPresentation;
@property(nonatomic, readonly, nullable) UIViewController *searchResultsController;
@property (nonatomic, readonly) UISearchBar *searchBar;
@property (nonatomic) BOOL automaticallyShowsSearchResultsController;
@property (nonatomic) BOOL showsSearchResultsController;
@property (nonatomic) BOOL automaticallyShowsCancelButton;
@property (nonatomic) BOOL automaticallyShowsScopeBar;
@property (nonatomic, copy, nullable) NSArray<id<UISearchSuggestion>> *searchSuggestions;
@property (nonatomic) BOOL ignoresSearchSuggestionsForSearchBarPlacementStacked;
@end
// Shows a search controller as a part of another controller: its bar at the top and its results below.
NS_SWIFT_UI_ACTOR
@interface UISearchContainerViewController : UIViewController
- (instancetype)initWithSearchController:(UISearchController *)searchController;
@property (nonatomic, strong, readonly) UISearchController *searchController;
@end
NS_ASSUME_NONNULL_END
#endif
