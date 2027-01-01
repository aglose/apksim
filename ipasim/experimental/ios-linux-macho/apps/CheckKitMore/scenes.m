#import "more.h"

// ---- Traits that few apps ask for ----
@interface TraitsPage : Page
@end
@implementation TraitsPage
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  UITraitCollection *none = [UITraitCollection new], *here = self.view.traitCollection;
  CHECK(none.imageDynamicRange == UIImageDynamicRangeUnspecified && here.imageDynamicRange == UIImageDynamicRangeStandard, "the range of pictures");
  CHECK(none.sceneCaptureState == UISceneCaptureStateUnspecified && here.sceneCaptureState == UISceneCaptureStateInactive, "nobody records");
  CHECK(!here.systemPrefersReducedResourceUsage && !here.resolvesNaturalAlignmentWithBaseWritingDirection, "off at first");
  UITraitCollection *list = [UITraitCollection traitCollectionWithListEnvironment:UIListEnvironmentSidebar];
  UITraitCollection *both = [UITraitCollection traitCollectionWithTraitsFromCollections:@[ here, list ]];
  CHECK(both.listEnvironment == UIListEnvironmentSidebar && both.userInterfaceStyle == here.userInterfaceStyle, "one of a list");
  CHECK([both containsTraitsInCollection:list] && ![here containsTraitsInCollection:list], "it has it");
  __block int changes = 0;
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 200, 40, 40)];
  [self.view addSubview:v];
  [v registerForTraitChanges:@[ UITraitListEnvironment.class ] withHandler:^(id<UITraitEnvironment> e, UITraitCollection *was) {
    changes++;
    CHECK(was.listEnvironment == UIListEnvironmentUnspecified && e.traitCollection.listEnvironment == UIListEnvironmentPlain, "a change is told");
  }];
  v.traitOverrides.listEnvironment = UIListEnvironmentPlain;
  [v updateTraitsIfNeeded];
  CHECK(changes == 1, "told once (%d)", changes);
  UISplitViewController *split = [[UISplitViewController alloc] initWithStyle:UISplitViewControllerStyleDoubleColumn];
  UIViewController *a = [UIViewController new], *b = [UIViewController new];
  [split setViewController:a forColumn:UISplitViewControllerColumnPrimary];
  [split setViewController:b forColumn:UISplitViewControllerColumnSecondary];
  [self addChildViewController:split];
  split.view.frame = self.view.bounds;
  [self.view addSubview:split.view];
  [split didMoveToParentViewController:self];
  after(0.3, ^{
    UISplitViewControllerLayoutEnvironment want = split.collapsed ? UISplitViewControllerLayoutEnvironmentCollapsed : UISplitViewControllerLayoutEnvironmentExpanded;
    UIViewController *shown = split.collapsed && !b.viewIfLoaded.window ? a : b;
    CHECK(shown.traitCollection.splitViewControllerLayoutEnvironment == want, "within a split view (%d)", split.collapsed);
    CHECK(self.view.traitCollection.splitViewControllerLayoutEnvironment == UISplitViewControllerLayoutEnvironmentNone, "and around it");
    // What the app says about a column stays, and goes over what the split view says, when that changes sides and back.
    UITraitCollection *large = [UITraitCollection traitCollectionWithPreferredContentSizeCategory:UIContentSizeCategoryAccessibilityLarge];
    NSArray<UIViewController *> *columns = [split.childViewControllers copy];
    for (UIViewController *c in columns) [split setOverrideTraitCollection:large forChildViewController:c];
    UIUserInterfaceSizeClass now = split.traitCollection.horizontalSizeClass, other = split.collapsed ? UIUserInterfaceSizeClassRegular : UIUserInterfaceSizeClassCompact;
    void (^look)(const char *) = ^(const char *when) {
      for (UIViewController *c in columns)
        CHECK(c.parentViewController == split && c.traitCollection.splitViewControllerLayoutEnvironment == want &&
              [c.traitCollection.preferredContentSizeCategory isEqual:UIContentSizeCategoryAccessibilityLarge] &&
              [split overrideTraitCollectionForChildViewController:c] == large, "a column has both, %s", when);
    };
    look("at once");
    BOOL was = split.collapsed;
    [self setOverrideTraitCollection:[UITraitCollection traitCollectionWithHorizontalSizeClass:other] forChildViewController:split];
    after(0.4, ^{
      CHECK(split.collapsed != was, "the other way");
      [self setOverrideTraitCollection:[UITraitCollection traitCollectionWithHorizontalSizeClass:now] forChildViewController:split];
      after(0.4, ^{
        CHECK(split.collapsed == was && columns.count, "back again");
        look("back again");
        say(@"done Traits");
      });
    });
  });
}
@end

// ---- The scene, and requests for more of them ----
@interface ScenePage : Page <UIWindowSceneDelegate>
@end
@implementation ScenePage {
  BOOL _locked;
}
- (BOOL)prefersInterfaceOrientationLocked { return _locked; }
- (void)viewDidLoad {
  [super viewDidLoad];
  [self button:@"Lock" at:CGRectMake(20, 120, 100, 40) does:^{
    self->_locked = !self->_locked;
    [self setNeedsUpdateOfPrefersInterfaceOrientationLocked];
  }];
  UIWindowSceneActivationAction *plain = [UIWindowSceneActivationAction actionWithIdentifier:nil alternateAction:nil configurationProvider:^UIWindowSceneActivationConfiguration *(id a) { return nil; }];
  CHECK(plain.title.length, "it has a title of its own");
  plain.title = @"Not here";
  UIWindowSceneActivationAction *other = [UIWindowSceneActivationAction actionWithIdentifier:nil
      alternateAction:[UIAction actionWithTitle:@"Open Here" image:nil identifier:nil handler:^(UIAction *a) { say(@"opened here"); }]
      configurationProvider:^UIWindowSceneActivationConfiguration *(id a) { return nil; }];
  UIButton *menu = [self button:@"Menu" at:CGRectMake(140, 120, 100, 40) does:^{}];
  menu.menu = [UIMenu menuWithChildren:@[ plain, other ]];
  menu.showsMenuAsPrimaryAction = YES;
  UIView *pad = [[UIView alloc] initWithFrame:CGRectMake(20, 200, 300, 150)];
  pad.backgroundColor = UIColor.systemTealColor;
  [self.view addSubview:pad];
  [pad addInteraction:[[UIWindowSceneActivationInteraction alloc] initWithConfigurationProvider:^UIWindowSceneActivationConfiguration *(UIWindowSceneActivationInteraction *i, CGPoint at) {
    say(@"asked for a scene at %d", CGRectContainsPoint(pad.bounds, at));
    return [[UIWindowSceneActivationConfiguration alloc] initWithUserActivity:[[NSUserActivity alloc] initWithActivityType:@"check.scene"]];
  } errorHandler:^(NSError *e) { say(@"no scene: %@ %ld", e.domain, (long)e.code); }]];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  UIWindowScene *s = self.view.window.windowScene;
  if (s.delegate == self) return;
  s.delegate = self;
  UIWindowSceneGeometry *g = s.effectiveGeometry;
  CHECK(CGRectEqualToRect(g.systemFrame, UIScreen.mainScreen.bounds) && g.interfaceOrientation == s.interfaceOrientation && !g.interfaceOrientationLocked, "its geometry");
  CHECK([g isEqual:s.effectiveGeometry] && !s.windowingBehaviors && !s.systemProtectionManager.userAuthenticationEnabled, "what a phone has not");
  [s requestGeometryUpdateWithPreferences:[[UIWindowSceneGeometryPreferencesMac alloc] initWithSystemFrame:CGRectMake(0, 0, 9, 9)]
                             errorHandler:^(NSError *e) { CHECK(e.code == UISceneErrorCodeGeometryRequestUnsupported, "no window of a Mac"); }];
  UIApplication *app = UIApplication.sharedApplication;
  UISceneSessionActivationRequest *r = [UISceneSessionActivationRequest request];
  UIWindowSceneActivationRequestOptions *o = [UIWindowSceneActivationRequestOptions new];
  o.placement = [UIWindowSceneProminentPlacement prominentPlacement];
  o.requestingScene = s;
  r.options = o;
  CHECK(((UIWindowSceneActivationRequestOptions *)r.options).placement == o.placement && r.options.requestingScene == s, "options");
  [app activateSceneSessionForRequest:r errorHandler:^(NSError *e) { CHECK(e.code == UISceneErrorCodeMultipleScenesNotSupported, "one scene"); }];
  UISceneSessionActivationRequest *mine = [UISceneSessionActivationRequest requestWithSession:s.session];
  mine.userActivity = [[NSUserActivity alloc] initWithActivityType:@"check.mine"];
  [app activateSceneSessionForRequest:mine errorHandler:^(NSError *e) { CHECK(NO, "its own scene"); }];
  UISceneAccessoryRegistration *screen = [self registerSceneAccessory:[UISceneAccessory externalNonInteractiveSceneAccessoryWithConfiguration:s.session.configuration]];
  CHECK(!screen.available && screen.enabled, "no other screen");
}
- (void)scene:(UIScene *)scene continueUserActivity:(NSUserActivity *)a { say(@"goes on with %@", a.activityType); }
- (void)windowScene:(UIWindowScene *)s didUpdateEffectiveGeometry:(UIWindowSceneGeometry *)was {
  UIWindowSceneGeometry *g = s.effectiveGeometry;
  say(@"geometry %gx%g locked %d, was %gx%g locked %d", g.systemFrame.size.width, g.systemFrame.size.height, g.interfaceOrientationLocked,
      was.systemFrame.size.width, was.systemFrame.size.height, was.interfaceOrientationLocked);
}
@end

// ---- What a device without it says ----
@interface AbsentPage : Page <UICloudSharingControllerDelegate>
@end
@implementation AbsentPage {
  BOOL _shared;
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (_shared) return;
  _shared = YES;
  UIWritingToolsCoordinator *w = [[UIWritingToolsCoordinator alloc] initWithDelegate:nil];
  w.preferredBehavior = UIWritingToolsBehaviorComplete;
  CHECK(!UIWritingToolsCoordinator.isWritingToolsAvailable && w.behavior == UIWritingToolsBehaviorNone && w.state == UIWritingToolsCoordinatorStateInactive, "no writing tools");
  UITextView *text = [UITextView new];
  CHECK(text.writingToolsBehavior == UIWritingToolsBehaviorDefault && !text.writingToolsActive, "as a text view is");
  text.writingToolsBehavior = UIWritingToolsBehaviorNone;
  UIMailConversationContext *mail = [UIMailConversationContext new];
  UIMailConversationEntry *e = [UIMailConversationEntry new];
  e.text = @"Hello";
  mail.entries = @[ e ];
  text.conversationContext = mail;
  CHECK(text.writingToolsBehavior == UIWritingToolsBehaviorNone && [text.conversationContext.entries.firstObject.text isEqual:@"Hello"], "kept");
  UIMutableApplicationShortcutItem *m = [[UIMutableApplicationShortcutItem alloc] initWithType:@"a" localizedTitle:@"One"];
  UIApplicationShortcutItem *was = [m copy];
  m.localizedTitle = @"Two";
  CHECK([was.localizedTitle isEqual:@"One"] && [m.localizedTitle isEqual:@"Two"], "a copy stays as it was");
  UIEventAttribution *a = [[UIEventAttribution alloc] initWithSourceIdentifier:7 destinationURL:[NSURL URLWithString:@"https://example.com"] sourceDescription:@"x" purchaser:@"y"];
  CHECK(a.sourceIdentifier == 7 && !a.reportEndpoint, "an attribution");
  [self.view addInteraction:[[UIHingeInteraction alloc] initWithUpdateHandler:^(UIHingeInteraction *i, UIHingeInteractionUpdate *u) {
    if (u.hinge) say(@"hinge %.2f %ld", u.hinge.angle, (long)u.hinge.status);
    else say(@"no hinge");
  }]];
  UICloudSharingController *c = [[UICloudSharingController alloc] initWithPreparationHandler:^(UICloudSharingController *s, void (^done)(CKShare *, CKContainer *, NSError *)) { CHECK(NO, "nothing to prepare"); }];
  c.delegate = self;
  after(0.3, ^{ [self presentViewController:c animated:YES completion:nil]; });
}
- (NSString *)itemTitleForCloudSharingController:(UICloudSharingController *)c { return @"My List"; }
- (void)cloudSharingController:(UICloudSharingController *)c failedToSaveShareWithError:(NSError *)error { say(@"not shared: %@", error.domain); }
@end
