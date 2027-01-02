#import "../controls/SearchBar_Private.h"
#import "Tabs_Private.h"

@interface UISearchContainerViewController ()
- (CGRect)_apxArea;
@end
static CGRect areaOf(UIViewController *host) {  // where results lie
  return [host isKindOfClass:[UISearchContainerViewController class]] ? [(UISearchContainerViewController *)host _apxArea] : host.view.bounds;
}
@interface UISearchController () <ApxSearchBarOwner, UITableViewDataSource, UITableViewDelegate>
@end
// The search bar works where it is (a navigation bar, a table's header); results lie over the controller that searches.
@implementation UISearchController {
  UISearchBar *_bar;
  UIViewController *_results;
  UIView *_shade;
  UITableView *_suggested;
  __weak UIViewController *_host;
  void (^_left)(void);
}
- (void (^)(void))_apxLeft { return _left; }
- (void)set_apxLeft:(void (^)(void))left { _left = [left copy]; }
- (instancetype)initWithSearchResultsController:(UIViewController *)results {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _results = results;
    _obscuresBackgroundDuringPresentation = results != nil;
    _hidesNavigationBarDuringPresentation = YES;
    _automaticallyShowsCancelButton = _automaticallyShowsScopeBar = _automaticallyShowsSearchResultsController = YES;
    _bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, UIScreen.mainScreen.bounds.size.width, 56)];
    _bar._apxOwner = self;
  }
  return self;
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  return [self initWithSearchResultsController:nil];
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
- (UISearchBar *)searchBar { return _bar; }
- (UIViewController *)searchResultsController { return _results; }
- (BOOL)dimsBackgroundDuringPresentation { return _obscuresBackgroundDuringPresentation; }
- (void)setDimsBackgroundDuringPresentation:(BOOL)dims { _obscuresBackgroundDuringPresentation = dims; }
- (void)setActive:(BOOL)active {
  if (active == _active) return;
  if (active) [self _apxActivate];
  else [self _apxDeactivate];
}
- (UIViewController *)_apxFindHost {
  for (UIResponder *r = _bar; r; r = r.nextResponder)
    if ([r isKindOfClass:[UIViewController class]]) {
      if ([r isKindOfClass:[UINavigationController class]]) return ((UINavigationController *)r).topViewController;
      return (UIViewController *)r;
    }
  return nil;
}
- (void)_apxActivate {
  _active = YES;
  _host = [self _apxFindHost];
  id<UISearchControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(willPresentSearchController:)]) [d willPresentSearchController:self];
  if (_automaticallyShowsCancelButton) [_bar setShowsCancelButton:YES animated:YES];
  if (_automaticallyShowsScopeBar && _bar.scopeButtonTitles.count) _bar.showsScopeBar = YES;
  [_host.navigationController _apxRelayout:YES];
  [self _apxUpdate];
  dispatch_async(dispatch_get_main_queue(), ^{
    if (self->_active && [d respondsToSelector:@selector(didPresentSearchController:)])
      [d didPresentSearchController:self];
  });
}
- (void)_apxDeactivate {
  _active = NO;
  id<UISearchControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(willDismissSearchController:)]) [d willDismissSearchController:self];
  if (_automaticallyShowsCancelButton) [_bar setShowsCancelButton:NO animated:YES];
  if (_automaticallyShowsScopeBar) _bar.showsScopeBar = NO;
  [_host.navigationController _apxRelayout:YES];
  if (_bar.text.length) _bar.text = @"";
  [_bar resignFirstResponder];
  [self _apxUpdate];
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!self->_active && [d respondsToSelector:@selector(didDismissSearchController:)])
      [d didDismissSearchController:self];
    void (^left)(void) = self->_active ? nil : self->_left;
    if (left) self->_left = nil, left();
  });
}
- (void)setShowsSearchResultsController:(BOOL)shows {
  _showsSearchResultsController = shows;
  _automaticallyShowsSearchResultsController = NO;
  [self _apxShowResults];
}
// Suggestions are the search field's, whoever sets them. They lie over the results as long as there are any.
- (NSArray<id<UISearchSuggestion>> *)searchSuggestions { return _bar.searchTextField.searchSuggestions; }
- (void)setSearchSuggestions:(NSArray<id<UISearchSuggestion>> *)all { _bar.searchTextField.searchSuggestions = all; }
- (void)_apxSuggestionsChanged {
  [self _apxShowResults];
  [_suggested reloadData];
}
- (void)_apxShowSuggestions {
  UIView *over = _host.viewIfLoaded;
  if (!_active || !over || !self.searchSuggestions.count) {
    [_suggested removeFromSuperview], _suggested = nil;
    return;
  }
  if (_suggested) return [over bringSubviewToFront:_suggested];
  _suggested = [[UITableView alloc] initWithFrame:areaOf(_host) style:UITableViewStylePlain];
  _suggested.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _suggested.dataSource = self, _suggested.delegate = self;
  [over addSubview:_suggested];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)self.searchSuggestions.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"s"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"s"];
  id<UISearchSuggestion> s = self.searchSuggestions[(NSUInteger)path.row];
  if (s.localizedAttributedSuggestion) cell.textLabel.attributedText = s.localizedAttributedSuggestion;
  else cell.textLabel.text = s.localizedSuggestion;
  cell.imageView.image = s.iconImage;
  cell.accessibilityLabel = s.localizedDescription ?: s.localizedSuggestion;  // the description is for those who hear it
  return cell;
}
// UNDOCUMENTED: without the method that takes a suggestion, its words are searched for.
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
  [table deselectRowAtIndexPath:path animated:NO];
  id<UISearchSuggestion> s = self.searchSuggestions[(NSUInteger)path.row];
  id<UISearchResultsUpdating> updater = _searchResultsUpdater;
  if ([updater respondsToSelector:@selector(updateSearchResultsForSearchController:selectingSearchSuggestion:)]) {
    [updater updateSearchResultsForSearchController:self selectingSearchSuggestion:s];
  } else {
    _bar.text = s.localizedSuggestion;
    [self _apxUpdate];
  }
}
- (void)_apxShowResults {
  [self _apxPlaceResults];
  [self _apxShowSuggestions];
}
- (void)_apxPlaceResults {
  UIViewController *host = _host;
  BOOL wanted = _active && _results &&
                (_automaticallyShowsSearchResultsController ? _bar.text.length > 0 : _showsSearchResultsController);
  UIView *over = host.viewIfLoaded;
  if (wanted && over && _results.parentViewController != host) {
    [host _apxAddChild:_results];
    _results.view.frame = areaOf(host);
    _results.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [over addSubview:_results.view];
    [_results didMoveToParentViewController:host];
  } else if (!wanted && _results.parentViewController) {
    [_results willMoveToParentViewController:nil];
    [_results.viewIfLoaded removeFromSuperview];
    [_results _apxLeaveParent];
  }
  BOOL shade = _active && _obscuresBackgroundDuringPresentation && !wanted && over;
  if (shade && !_shade.superview) {
    _shade = [[UIView alloc] initWithFrame:areaOf(host)];
    _shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.1];
    _shade.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_shade addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                         action:@selector(_apxTappedShade)]];
    [over addSubview:_shade];
  } else if (!shade) {
    [_shade removeFromSuperview];
    _shade = nil;
  }
}
- (void)_apxTappedShade { self.active = NO; }
- (void)_apxUpdate {
  [_searchResultsUpdater updateSearchResultsForSearchController:self];
  [self _apxShowResults];
}
- (void)_apxSearchBarBegan:(UISearchBar *)bar { self.active = YES; }
- (void)_apxSearchBarChanged:(UISearchBar *)bar {
  if (_active) [self _apxUpdate];
}
- (void)_apxSearchBarCancelled:(UISearchBar *)bar { self.active = NO; }
@end

// It presents the search as long as it is shown itself. UNDOCUMENTED: that the bar does not take the keyboard by itself, as that is tvOS's, which this class is for.
@implementation UISearchContainerViewController
- (instancetype)initWithSearchController:(UISearchController *)search {
  if (!search) [NSException raise:NSInvalidArgumentException format:@"*** -[UISearchContainerViewController initWithSearchController:]: searchController is nil"];
  if ((self = [super initWithNibName:nil bundle:nil])) _searchController = search;
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  if (_searchController) [self.view addSubview:_searchController.searchBar];
}
- (CGRect)_apxArea {
  CGRect b = self.view.bounds;
  double top = self.view.safeAreaInsets.top + 56;
  return CGRectMake(b.origin.x, b.origin.y + top, b.size.width, fmax(0, b.size.height - top));
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  UIEdgeInsets safe = self.view.safeAreaInsets;
  UISearchBar *bar = _searchController.searchBar;
  if (bar.superview == self.view) bar.frame = CGRectMake(safe.left, safe.top, self.view.bounds.size.width - safe.left - safe.right, 56);
  for (UIView *v in self.view.subviews) if (v != bar) v.frame = [self _apxArea];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  _searchController.active = YES;
}
- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated];
  _searchController.active = NO;
}
@end

// The time before UISearchController. iOS has refused it to apps built with the SDK of iOS 13 or later, and one from a
// storyboard as well.
@implementation UISearchDisplayController
- (instancetype)init {
  [NSException raise:NSGenericException
              format:@"UISearchDisplayController is no longer supported when linking against this version of iOS. Please "
                     @"migrate your application to UISearchController."];
  return nil;
}
- (instancetype)initWithSearchBar:(UISearchBar *)searchBar contentsController:(UIViewController *)viewController {
  return [self init];
}
- (void)setActive:(BOOL)active animated:(BOOL)animated { self.active = active; }
@end
