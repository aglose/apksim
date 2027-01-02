#import "Check.h"

@interface Giver : UIViewController {
 @public
  int _asked;
  NSString *_name;
}
@end
@implementation Giver
- (UIDeferredMenuElementProvider *)providerForDeferredMenuElement:(UIDeferredMenuElement *)e {
  if (![e.identifier isEqualToString:@"places"]) return nil;
  _asked++;
  return [UIDeferredMenuElementProvider providerWithElementProvider:^(void (^done)(NSArray<UIMenuElement *> *)) {
    done(@[[UIAction actionWithTitle:self->_name image:nil identifier:nil handler:^(UIAction *a) {}]]);
  }];
}
@end

static UIButton *opens(UIViewController *in, NSString *title, UIMenu *menu, double y) {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setTitle:title forState:UIControlStateNormal];
  b.frame = CGRectMake(40, y, 200, 44), b.menu = menu, b.showsMenuAsPrimaryAction = YES;
  [in.view addSubview:b];
  return b;
}

void menus(void) {
  Giver *g = [Giver new];
  g->_name = @"Harbour";
  show(g);
  UIDeferredMenuElement *kept = [UIDeferredMenuElement elementUsingFocusWithIdentifier:@"places" shouldCacheItems:YES],
      *fresh = [UIDeferredMenuElement elementUsingFocusWithIdentifier:@"places" shouldCacheItems:NO], *nobody = [UIDeferredMenuElement elementUsingFocusWithIdentifier:@"none" shouldCacheItems:NO];
  SAME(kept.identifier, @"places");
  CHECK([UIDeferredMenuElement elementWithProvider:^(void (^d)(NSArray *)) {}].identifier.length);
  opens(g, @"Kept", [UIMenu menuWithChildren:@[kept, [UIAction actionWithTitle:@"First" image:nil identifier:nil handler:^(UIAction *a) {}]]], 200);
  opens(g, @"Fresh", [UIMenu menuWithChildren:@[fresh, nobody, [UIAction actionWithTitle:@"Second" image:nil identifier:nil handler:^(UIAction *a) {}]]], 260);
  for (int i = 0; i < 2; i++) {
    PLEASE(@"tap-text Kept");
    CHECK(waits(^BOOL { return sees(@"Harbour") && sees(@"First"); }) && g->_asked == 1);
    PLEASE(@"tap-text First");
    CHECK(waits(^BOOL { return !sees(@"First"); }));
    g->_name = @"Mill";
  }
  PLEASE(@"tap-text Fresh");
  CHECK(waits(^BOOL { return sees(@"Mill") && sees(@"Second"); }) && g->_asked == 2);
  PLEASE(@"tap-text Second");
  CHECK(waits(^BOOL { return !sees(@"Second"); }));

  // The main menu without what the app does not want.
  UIMainMenuSystemConfiguration *c = [UIMainMenuSystemConfiguration new];
  CHECK(!c.printingPreference && !c.findingConfiguration.style);
  __block NSMutableArray *had;
  __block BOOL refuses = NO;
  void (^look)(id<UIMenuBuilder>) = ^(id<UIMenuBuilder> b) {
    had = [NSMutableArray new];
    for (UIMenuIdentifier i in @[UIMenuPrint, UIMenuFind, UIMenuReplace, UIMenuFormat, UIMenuSidebar, UIMenuToolbar, UIMenuNewScene, UIMenuDocument, UIMenuFile]) if ([b menuForIdentifier:i]) [had addObject:i];
    @try {
      [UIMainMenuSystem.sharedSystem setBuildConfiguration:c buildHandler:nil];
    } @catch (NSException *e) { refuses = [e.name isEqualToString:NSInternalInconsistencyException]; }
  };
  [UIMainMenuSystem.sharedSystem setBuildConfiguration:c buildHandler:look];
  CHECK(waits(^BOOL { return had != nil; }) && had.count == 9 && refuses);
  had = nil;
  c.printingPreference = c.textFormattingPreference = c.sidebarPreference = c.newScenePreference = UIMenuSystemElementGroupPreferenceRemoved;
  c.findingConfiguration.style = UIMenuSystemFindElementGroupConfigurationStyleSearch, c.documentPreference = UIMenuSystemElementGroupPreferenceIncluded;
  [UIMainMenuSystem.sharedSystem setNeedsRebuild];
  CHECK(waits(^BOOL { return had != nil; }) && had.count == 9);  // it has a copy
  had = nil;
  [UIMainMenuSystem.sharedSystem setBuildConfiguration:c buildHandler:look];
  CHECK(waits(^BOOL { return had != nil; }));
  SAME(had, (@[UIMenuFind, UIMenuToolbar, UIMenuDocument, UIMenuFile]));
  [UIMainMenuSystem.sharedSystem setBuildConfiguration:[UIMainMenuSystemConfiguration new] buildHandler:nil];
}

@interface Rows : UITableViewController
@end
@implementation Rows
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 60; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = [NSString stringWithFormat:@"Row %ld", (long)p.row];
  return c;
}
@end

void bars(void) {
  Rows *rows = [Rows new];
  rows.title = @"Rows";
  UINavigationController *nav = (UINavigationController *)show([[UINavigationController alloc] initWithRootViewController:rows]);
  UINavigationBar *bar = nav.navigationBar;
  UIScrollView *s = rows.tableView;
  BOOL (^away)(void) = ^BOOL { return CGRectGetMaxY(bar.frame) <= 0; };
  double full = s.adjustedContentInset.top;
  CHECK(!away() && rows.navigationItem.navigationBarMinimization.minimizationBehavior == UIBarMinimizationBehaviorAutomatic);
  #define UP PLEASE(@"swipe 200 600 200 400 300")
  #define DOWN PLEASE(@"swipe 200 400 200 600 300")
  __block double at;
  BOOL (^rests)(void) = ^BOOL {  // the finger is off, and nothing moves any more
    double was = at;
    at = s.contentOffset.y;
    return !s.tracking && !s.decelerating && was == at;
  };
  UP;
  CHECK(waits(^BOOL { return s.contentOffset.y > 50; }) && waits(rests) && !away());  // nothing by itself

  UIBarMinimization *m = [UIBarMinimization new];
  m.minimizationBehavior = UIBarMinimizationBehaviorOnScrollDown;
  rows.navigationItem.navigationBarMinimization = m;
  m.minimizationBehavior = UIBarMinimizationBehaviorNever;  // the item has a copy
  UP;
  CHECK(waits(away) && waits(rests) && !nav.navigationBarHidden && s.adjustedContentInset.top < full - 40 && bar.accessibilityElementsHidden);
  DOWN;
  CHECK(waits(^BOOL { return !away(); }) && waits(rests));
  NEAR(s.adjustedContentInset.top, full, .5);

  // It comes back only at the top, and the content keeps its place.
  rows.navigationItem.navigationBarMinimization.restorationBehavior = UIBarMinimizationRestorationBehaviorAtScrollEdge;
  rows.navigationItem.navigationBarMinimization.safeAreaAdjustment = UIBarMinimizationSafeAreaAdjustmentDisabled;
  UP;
  CHECK(waits(away) && waits(rests));
  NEAR(s.adjustedContentInset.top, full, .5);
  double before = s.contentOffset.y;
  PLEASE(@"swipe 200 400 200 440 300");
  CHECK(waits(^BOOL { return s.contentOffset.y < before - 20; }) && waits(rests) && away());
  for (int i = 0; i < 8 && away(); i++) {
    double from = s.contentOffset.y;
    DOWN;
    waits(^BOOL { return s.contentOffset.y != from || !away(); }), waits(rests);
  }
  CHECK(!away() && s.contentOffset.y <= -full + 1);

  // The app wants the bar to stay: it is there without another swipe, and does not go when it may again.
  UP;
  CHECK(waits(away) && waits(rests));
  UIBarMinimization *may = [rows.navigationItem.navigationBarMinimization copy];
  rows.navigationItem.navigationBarMinimization = [UIBarMinimization new];
  [window() layoutIfNeeded];
  CHECK(!away() && bar.userInteractionEnabled && !bar.accessibilityElementsHidden);
  rows.navigationItem.navigationBarMinimization = may;
  [window() layoutIfNeeded];
  CHECK(!away());

  // Another page has its bar.
  UP;
  CHECK(waits(away) && waits(rests));
  [nav pushViewController:[UIViewController new] animated:NO];
  [window() layoutIfNeeded];
  CHECK(!away());
  UIBarMinimization *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:UIBarMinimization.class
                                                             fromData:[NSKeyedArchiver archivedDataWithRootObject:rows.navigationItem.navigationBarMinimization requiringSecureCoding:YES error:nil] error:nil];
  CHECK(kept.minimizationBehavior == UIBarMinimizationBehaviorOnScrollDown && kept.restorationBehavior == UIBarMinimizationRestorationBehaviorAtScrollEdge);
}
