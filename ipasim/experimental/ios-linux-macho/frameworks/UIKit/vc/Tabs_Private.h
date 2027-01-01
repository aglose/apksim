// Tabs as objects, the bar at the top of an iPad's screen, and the sidebar it turns into (iOS 18).
#import "../controls/Bars_Private.h"
#import "VC_Private.h"

@interface UITab () {
 @public
  __weak UITabBarController *_owner;
  __weak UITabGroup *_group;
  int _hides;  // -1: as `hiddenByDefault` says
  NSArray<UIViewController *> *_own, *_pushed;  // in a group's navigation controller: what it shows itself, and what the app has pushed on top
}
- (UITabBarItem *)_apxItem;         // what a bar shows for it
- (void)_apxSetOwner:(UITabBarController *)owner group:(UITabGroup *)group;
- (NSArray<UITab *> *)_apxAll;      // it, and all below it
- (NSArray<UITab *> *)_apxShown;    // its children that are not hidden, in the order the user gave them
- (BOOL)_apxIsOut;                  // hidden, or in a group that is
- (BOOL)_apxHasController;
- (UIViewController *)_apxMade;     // nil before it is needed
- (BOOL)_apxLeads:(UITab *)other;   // it is that one, or above it
- (UITab *)_apxTarget;              // what the user gets to who picks it: of a group, one of its children maybe
- (NSArray<UIViewController *> *)_apxStack:(UITabGroup *)from;  // for a navigation controller that shows the levels of a group
@end
@interface UITabGroup () {
 @public
  __weak UITab *_picked;
  int _open;  // in the sidebar; -1: as `collapsedByDefault` says
  NSArray<UIViewController *> *_built;  // what its navigation controller had when it was last set up, without what the app has pushed
  __weak UITab *_builtFor;
}
@end

// A tab bar in one row with the navigation bar.
@interface ApxTopTabs : UIView
@property(nonatomic, weak) UITabBarController *owner;
@property(nonatomic) BOOL hasButton, isEditing;
@property(nonatomic) double most;  // how wide it gets
- (void)showItems:(NSArray<UITabBarItem *> *)items pinned:(NSArray<UITabBarItem *> *)pinned chosen:(UITabBarItem *)chosen prominent:(UITabBarItem *)prominent;
- (UIView *)viewOf:(UITabBarItem *)item;
- (CGRect)plate;  // in its own coordinates
@end

@interface UITabBarControllerSidebar () {
 @public
  int _hides;  // -1: as the screen is
}
@property(nonatomic, copy) NSArray<UIBarButtonItem *> *_apxBarItems;  // SwiftUI's `contentToolbar`
@property(nonatomic, weak) UITabBarController *_apxOwner;
- (instancetype)_apxInitWithOwner:(UITabBarController *)owner __attribute__((objc_method_family(init)));
@end
@interface UITabSidebarItemRequest ()
- (instancetype)_apxInitWithTab:(UITab *)tab action:(UIAction *)action __attribute__((objc_method_family(init)));
@end

// The sidebar on the screen.
@interface ApxTabSidebarView : UIView
@property(nonatomic, weak) UITabBarController *owner;
@property(nonatomic) BOOL isEditing;
- (void)refresh;  // the tabs changed
- (void)choose:(UITab *)tab;
- (void)reconfigure:(UITab *)tab;
- (UIView *)viewOf:(UITab *)tab;
- (void)scrollTo:(UITabBarControllerSidebarScrollTarget)target tab:(UITab *)tab animated:(BOOL)animated;
@end

@interface UITabBarController (ApxTabs)
- (void)_apxTabsChanged;  // coalesced: the next layout sees to it
- (void)_apxPick:(UITab *)tab;  // by the user
- (void)_apxPickItem:(UITabBarItem *)item;
- (void)_apxToggleSidebar;
- (BOOL)_apxCanHaveSide;
- (BOOL)_apxShowsSide;
- (void)_apxSetSideHidden:(BOOL)hidden animated:(BOOL)animated;
- (void)_apxSetEditing:(BOOL)editing;
- (void)_apxHide:(UITab *)tab hidden:(BOOL)hidden;  // these three: by the user
- (void)_apxOrder:(UITabGroup *)group as:(NSArray<NSString *> *)identifiers;
- (void)_apxBarHas:(NSArray<NSString *> *)identifiers;
- (NSArray<UITab *> *)_apxBarTabs;  // those between the fixed and the pinned ones
- (BOOL)_apxInBar:(UITab *)tab;
- (UITab *)_apxTabOf:(UITabBarItem *)item;
- (UIDropOperation)_apxDrop:(id<UIDropSession>)session on:(UITab *)tab ask:(BOOL)ask;
// SwiftUI's, which reaches them by their names:
@property(nonatomic) BOOL _apxFlat;          // the tabs of a section stand by themselves in a bar at the bottom
@property(nonatomic) BOOL _apxKeepsNothing;  // the app keeps what the user changes
@property(nonatomic, copy) NSArray<NSString *> *_apxBarSeen;   // the tabs that there were when it was made
@property(nonatomic, copy) NSArray<NSString *> *_apxBarNames;  // the user's own choice for the bar at the top; nil: none
- (UIView *)_apxViewOfTab:(UITab *)tab;      // the one that stands for it on the screen now
@end
// Where a bar of tabs lies over the navigation bar's row, in the coordinates of that bar; null without one.
CGRect apx_tabs_over(UIView *bar);
@interface UISearchController (ApxTabs)
@property(nonatomic, copy) void (^_apxLeft)(void);  // once, when the user is done with it
@end
