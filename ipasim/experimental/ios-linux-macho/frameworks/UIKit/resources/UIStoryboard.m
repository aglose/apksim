// Storyboards: a folder with a nib for each scene and one for its view, and the segues between scenes.
#import "NibDecoder_Private.h"
#import "../vc/VC_Private.h"
#import "apx.h"
#import <objc/message.h>
#import <objc/runtime.h>

@implementation ApxScene
@end
// The File's Owner of a scene's nib.
@interface ApxSceneOwner : NSObject
@property(nonatomic, strong) UIViewController *sceneViewController;
@property(nonatomic, strong) UIStoryboard *storyboard;
@end
@implementation ApxSceneOwner
@end

@implementation UIStoryboard
+ (UIStoryboard *)storyboardWithName:(NSString *)name bundle:(NSBundle *)bundle {
  bundle = bundle ?: [NSBundle mainBundle];
  NSString *folder = name.length ? [bundle pathForResource:name ofType:@"storyboardc"] : nil;
  NSDictionary *info =
      folder ? [NSDictionary dictionaryWithContentsOfFile:[folder stringByAppendingPathComponent:@"Info.plist"]] : nil;
  if (!folder)
    [NSException raise:NSInvalidArgumentException
                format:@"Could not find a storyboard named '%@' in bundle %@", name, bundle];
  UIStoryboard *s = [[UIStoryboard alloc] init];
  s->_name = [name copy];
  s->_bundle = bundle;
  s->_folder = [folder copy];
  id nibs = info[@"UIViewControllerIdentifiersToNibNames"], entry = info[@"UIStoryboardDesignatedEntryPointIdentifier"];
  s->_nibs = [nibs isKindOfClass:[NSDictionary class]] ? nibs : @{};
  s->_entry = [entry isKindOfClass:[NSString class]] ? entry : nil;
  s->_loaded = [NSMutableDictionary dictionary];
  return s;
}
- (NSString *)description { return [NSString stringWithFormat:@"<UIStoryboard: %p; name = %@>", self, _name]; }
- (UINib *)_apxNib:(NSString *)name {
  UINib *nib = name ? _loaded[name] : nil;
  if (nib || !name) return nib;
  nib = [UINib _apxNibAtPath:apx_nib_path(name, _bundle, _folder) bundle:_bundle table:_name];
  if (nib) _loaded[name] = nib;
  return nib;
}
- (UIViewController *)_apxController:(NSString *)identifier creator:(UIStoryboardViewControllerCreator)creator {
  NSString *name = identifier ? _nibs[identifier] : nil;
  if (![name isKindOfClass:[NSString class]])
    [NSException raise:NSInvalidArgumentException
                format:@"Storyboard (%@) doesn't contain a view controller with identifier '%@'", self, identifier];
  ApxSceneOwner *owner = [[ApxSceneOwner alloc] init];
  UINib *nib = [self _apxNib:name];
  if (!nib)
    [NSException raise:NSInternalInconsistencyException
                format:@"Could not load NIB in bundle: '%@' with name '%@' and directory '%@'", _bundle, name,
                       _folder.lastPathComponent];
  [nib _apxInstantiate:owner externals:nil storyboard:self creator:creator];
  return owner.sceneViewController;
}
- (UIViewController *)instantiateInitialViewController {
  return [self instantiateInitialViewControllerWithCreator:nil];
}
- (UIViewController *)instantiateInitialViewControllerWithCreator:(UIStoryboardViewControllerCreator)block {
  return _entry ? [self _apxController:_entry creator:block] : nil;
}
- (UIViewController *)instantiateViewControllerWithIdentifier:(NSString *)identifier {
  return [self _apxController:identifier creator:nil];
}
- (UIViewController *)instantiateViewControllerWithIdentifier:(NSString *)identifier
                                                      creator:(UIStoryboardViewControllerCreator)block {
  return [self _apxController:identifier creator:block];
}
@end

// A reference to a scene of another storyboard. No nib at hand had one: its strings are told apart by their keys.
@interface UIStoryboardViewControllerPlaceholder : NSObject <NSCoding>
@end
@implementation UIStoryboardViewControllerPlaceholder
- (instancetype)initWithCoder:(NSCoder *)c {
  __block NSString *name = nil, *scene = nil, *bundle = nil;
  if ([c isKindOfClass:[ApxNibDecoder class]])
    [(ApxNibDecoder *)c eachObject:^(NSString *key, id value) {
      if (![value isKindOfClass:[NSString class]]) return;
      if ([key containsString:@"Bundle"]) bundle = value;
      else if ([key containsString:@"StoryboardName"]) name = value;
      else if ([key containsString:@"Referenced"]) scene = value;
    }];
  NSBundle *from = bundle ? [NSBundle bundleWithIdentifier:bundle] : nil;
  if (!from && [c isKindOfClass:[ApxNibDecoder class]]) from = ((ApxNibDecoder *)c)->_bundle;
  if (!name) return nil;
  UIStoryboard *other = [UIStoryboard storyboardWithName:name bundle:from];
  return (id)(scene ? [other instantiateViewControllerWithIdentifier:scene] : [other instantiateInitialViewController]);
}
- (void)encodeWithCoder:(NSCoder *)c {}
@end

// ---- Controllers ----
static ApxScene *scene_of(UIViewController *vc) {
  id s = vc->_storyboardSource;
  return [s isKindOfClass:[ApxScene class]] ? s : nil;
}
static void decode_settings(UIViewController *vc, NSCoder *c) {
  if ([c containsValueForKey:@"UIKeyEdgesForExtendedLayout"])
    vc.edgesForExtendedLayout = [c decodeIntegerForKey:@"UIKeyEdgesForExtendedLayout"];
  if ([c containsValueForKey:@"UIKeyExtendedLayoutIncludesOpaqueBars"])
    vc.extendedLayoutIncludesOpaqueBars = [c decodeBoolForKey:@"UIKeyExtendedLayoutIncludesOpaqueBars"];
  if ([c containsValueForKey:@"UIKeyAutomaticallyAdjustsScrollViewInsets"])
    vc.automaticallyAdjustsScrollViewInsets = [c decodeBoolForKey:@"UIKeyAutomaticallyAdjustsScrollViewInsets"];
  if ([c decodeBoolForKey:@"UIDefinesPresentationContext"]) vc.definesPresentationContext = YES;
  if ([c decodeBoolForKey:@"UIProvidesPresentationContextTransitionStyle"])
    vc.providesPresentationContextTransitionStyle = YES;
  if ([c containsValueForKey:@"UIPreferredContentSize"])
    vc.preferredContentSize = [c decodeCGSizeForKey:@"UIPreferredContentSize"];
  else if ([c containsValueForKey:@"UIContentSizeForViewInPopover"])
    vc.preferredContentSize = [c decodeCGSizeForKey:@"UIContentSizeForViewInPopover"];
  NSString *restore = [c decodeObjectForKey:@"UIRestorationIdentifier"];
  if (restore) vc.restorationIdentifier = restore;
}
void apx_nib_decode_controller(UIViewController *vc, NSCoder *c) {
  if (![c isKindOfClass:[ApxNibDecoder class]]) return decode_settings(vc, c);
  ApxNibDecoder *d = (ApxNibDecoder *)c;
  [d currentObjectIs:vc];
  vc->_storyboard = d->_storyboard;
  vc->_bundle = d->_bundle;
  ApxScene *scene = [[ApxScene alloc] init];
  vc->_storyboardSource = scene;
  NSDictionary *table = [c decodeObjectForKey:@"UIExternalObjectsTableForViewLoading"];
  NSMutableDictionary *others = [NSMutableDictionary dictionary];
  NSMutableArray *own = [NSMutableArray array];
  for (NSString *name in table) {
    if (table[name] == vc) [own addObject:name];
    else others[name] = table[name];
  }
  scene->_externals = others;
  scene->_selfNames = own;
  scene->_segues = [c decodeObjectForKey:@"UIStoryboardSegueTemplates"];
  scene->_identifier = [c decodeObjectForKey:@"UIStoryboardIdentifier"];
  scene->_kept = [c decodeObjectForKey:@"UITopLevelObjectsToKeepAliveFromStoryboard"];
  if ([vc isKindOfClass:[UITableViewController class]])
    [d eachObject:^(NSString *key, id value) {
      if ([value conformsToProtocol:@protocol(ApxStaticTable)]) scene->_table = value;
    }];
  decode_settings(vc, c);
}
id<ApxStaticTable> apx_static_table(UIViewController *vc) {
  ApxScene *s = scene_of(vc);
  return s ? s->_table : nil;
}

BOOL apx_load_controller_nib(UIViewController *vc) {
  ApxScene *scene = scene_of(vc);
  UINib *nib = nil;
  NSString *name = vc->_nib;
  NSBundle *bundle = vc->_bundle ?: [NSBundle mainBundle];
  if (vc->_storyboard && scene) {
    nib = [vc->_storyboard _apxNib:name];
    if (!nib && !name) return NO;
  } else if (name) {
    nib = [UINib nibWithNibName:name bundle:bundle];
  } else {
    // "SomeViewController" has its view in SomeView.nib or SomeViewController.nib.
    Class c = [vc class];
    if (c == [UIViewController class]) return NO;
    NSString *own = NSStringFromClass(c);
    NSRange dot = [own rangeOfString:@"." options:NSBackwardsSearch];
    if (dot.length) own = [own substringFromIndex:NSMaxRange(dot)];
    NSBundle *home = [NSBundle bundleForClass:c];
    for (NSBundle *b in home && home != bundle ? @[ bundle, home ] : @[ bundle ]) {
      NSString *shorter = [own hasSuffix:@"Controller"] ? [own substringToIndex:own.length - 10] : nil;
      for (NSString *n in shorter.length ? @[ shorter, own ] : @[ own ]) {
        NSString *path = apx_nib_path(n, b, nil);
        if (!path) continue;
        vc->_nib = name = n;
        vc->_bundle = b;
        nib = [UINib _apxNibAtPath:path bundle:b table:n];
        break;
      }
      if (nib) break;
    }
    if (!nib) return NO;
  }
  if (!nib)
    [NSException raise:NSInternalInconsistencyException
                format:@"Could not load NIB in bundle: '%@' with name '%@'", bundle, name];
  NSMutableDictionary *externals = [NSMutableDictionary dictionaryWithDictionary:scene ? scene->_externals : @{}];
  if (scene) for (NSString *n in scene->_selfNames) externals[n] = vc;
  NSArray *top = [nib _apxInstantiate:vc externals:externals storyboard:vc->_storyboard creator:nil];
  // A nib with nothing but a view, not connected to anything, is the view.
  if (!vc->_view && top.count == 1 && [top.firstObject isKindOfClass:[UIView class]] && !name)
    vc.view = top.firstObject;
  if (!vc->_view) return YES;
  if (scene) for (UIStoryboardSegueTemplate *t in scene->_segues) if (t->_onLoad) [t perform:nil];
  return YES;
}

@implementation UITableViewController (ApxStatic)
static BOOL only_static(SEL s) {
  return s == @selector(tableView:heightForRowAtIndexPath:) || s == @selector(tableView:titleForHeaderInSection:) ||
         s == @selector(tableView:titleForFooterInSection:) ||
         s == @selector(tableView:indentationLevelForRowAtIndexPath:);
}
// Apps call super for these when their table is static. A table with rows of its own must not think they are answered.
- (BOOL)respondsToSelector:(SEL)s {
  if (only_static(s) && !apx_static_table(self) &&
      class_getMethodImplementation([self class], s) == class_getMethodImplementation([UITableViewController class], s))
    return NO;
  return [super respondsToSelector:s];
}
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)path {
  id<ApxStaticTable> t = apx_static_table(self);
  double h = t ? [t heightAt:path] : UITableViewAutomaticDimension;
  return h == UITableViewAutomaticDimension ? table.rowHeight : h;
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
  return [apx_static_table(self) titleOfSection:section footer:NO];
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
  return [apx_static_table(self) titleOfSection:section footer:YES];
}
- (NSInteger)tableView:(UITableView *)table indentationLevelForRowAtIndexPath:(NSIndexPath *)path {
  return [apx_static_table(self) cellAt:path].indentationLevel;
}
@end

// ---- Segues ----
@implementation UIStoryboardSegue {
  void (^_handler)(void);
}
@synthesize identifier = _identifier, sourceViewController = _source, destinationViewController = _destination;
+ (instancetype)segueWithIdentifier:(NSString *)identifier source:(UIViewController *)source
                        destination:(UIViewController *)destination performHandler:(void (^)(void))handler {
  UIStoryboardSegue *s = [[self alloc] initWithIdentifier:identifier source:source destination:destination];
  if (s) s->_handler = [handler copy];
  return s;
}
- (instancetype)initWithIdentifier:(NSString *)identifier source:(UIViewController *)source
                       destination:(UIViewController *)destination {
  if ((self = [super init])) {
    _identifier = [identifier copy];
    _source = source;
    _destination = destination;
  }
  return self;
}
- (void)_apxHandler:(void (^)(void))handler { _handler = [handler copy]; }
- (BOOL)_apxIsPlain {  // -perform is not the app's
  return
      [self methodForSelector:@selector(perform)] == [UIStoryboardSegue instanceMethodForSelector:@selector(perform)];
}
- (void)perform {
  if (_handler) _handler();
  else apx_gap([NSString stringWithFormat:@"-[%@ perform] without a handler", [self class]].UTF8String);
}
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p; identifier = %@; source = %@; destination = %@>", [self class], self,
                                    _identifier, _source, _destination];
}
@end

@interface UIStoryboardSegueTemplate () {
 @package
  id _anchor;  // of a popover
  UIView *_container;
}
@end
@implementation UIStoryboardSegueTemplate {
  NSMutableDictionary *_outlets;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _identifier = [c decodeObjectForKey:@"UIIdentifier"];
    _className = [c decodeObjectForKey:@"UISegueClassName"];
    _destination = [c decodeObjectForKey:@"UIDestinationViewControllerIdentifier"];
    _container = [c decodeObjectForKey:@"UIContainerView"];
    _onLoad = [c decodeBoolForKey:@"UIPerformOnViewLoad"];
    if (![c isKindOfClass:[ApxNibDecoder class]]) return self;
    // The method that makes the destination (IBSegueAction): the one text that is a selector with arguments.
    [(ApxNibDecoder *)c eachObject:^(NSString *key, id value) {
      if ([value isKindOfClass:[NSString class]] && [value hasSuffix:@":"] && [key containsString:@"reat"])
        _creation = value;
    }];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {}
- (void)setViewController:(UIViewController *)vc { _viewController = vc; }
- (UIViewController *)viewController { return _viewController; }
- (void)setContainerView:(UIView *)v { _container = v; }
- (void)setAnchorView:(UIView *)v { _anchor = v; }
- (void)setAnchorBarButtonItem:(UIBarButtonItem *)i { _anchor = i; }
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {
  if (value) apx_gap([NSString stringWithFormat:@"storyboard: outlet %@ of a %@", key, [self class]].UTF8String);
}
- (void)perform:(id)sender {
  UIViewController *source = _viewController;
  if (source && [source shouldPerformSegueWithIdentifier:_identifier sender:sender]) [self _apxPerform:sender];
}
- (UIViewController *)_apxMakeDestination:(id)sender {
  UIViewController *source = _viewController;
  SEL make = _creation ? NSSelectorFromString(_creation) : NULL;
  if (!make || ![source respondsToSelector:make]) return [source->_storyboard _apxController:_destination creator:nil];
  NSUInteger arguments = [_creation componentsSeparatedByString:@":"].count - 1;
  NSString *identifier = _identifier;
  return [source->_storyboard _apxController:_destination creator:^UIViewController *(NSCoder *c) {
    if (arguments == 1) return ((id(*)(id, SEL, id))objc_msgSend)(source, make, c);
    if (arguments == 2) return ((id(*)(id, SEL, id, id))objc_msgSend)(source, make, c, sender);
    return ((id(*)(id, SEL, id, id, id))objc_msgSend)(source, make, c, sender, identifier);
  }];
}
- (void)_apxPerform:(id)sender {
  UIViewController *source = _viewController;
  if (!source || !source->_storyboard) return;
  UIViewController *to = [self _apxMakeDestination:sender];
  if (!to) return;
  Class c = _className ? NSClassFromString(_className) : Nil;
  if (_className && !c)
    apx_gap([NSString stringWithFormat:@"storyboard: there is no segue class %@", _className].UTF8String);
  if (![c isSubclassOfClass:[UIStoryboardSegue class]]) c = [UIStoryboardSegue class];
  UIStoryboardSegue *segue = [[c alloc] initWithIdentifier:_identifier source:source destination:to];
  [segue _apxHandler:^{ [self _apxShow:to from:source sender:sender]; }];
  [self _apxPrepare:to sender:sender];
  [source prepareForSegue:segue sender:sender];
  [segue perform];
}
- (void)_apxPrepare:(UIViewController *)to sender:(id)sender {}
- (void)_apxShow:(UIViewController *)to from:(UIViewController *)source sender:(id)sender {
  apx_gap([NSString stringWithFormat:@"storyboard: %@, shown as a presentation", [self class]].UTF8String);
  [source presentViewController:to animated:YES completion:nil];
}
@end

@interface UIStoryboardShowSegueTemplate : UIStoryboardSegueTemplate
@end
@implementation UIStoryboardShowSegueTemplate {
  NSString *_action;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _action = [c decodeObjectForKey:@"UIActionName"];
  return self;
}
- (void)_apxShow:(UIViewController *)to from:(UIViewController *)source sender:(id)sender {
  if ([_action isEqualToString:@"showDetailViewController:sender:"]) [source showDetailViewController:to sender:sender];
  else [source showViewController:to sender:sender];
}
@end

@interface UIStoryboardPushSegueTemplate : UIStoryboardSegueTemplate
@end
@implementation UIStoryboardPushSegueTemplate {
  BOOL _still;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c]))
    _still = [c containsValueForKey:@"UIAnimates"] && ![c decodeBoolForKey:@"UIAnimates"];
  return self;
}
- (void)_apxShow:(UIViewController *)to from:(UIViewController *)source sender:(id)sender {
  UINavigationController *n = source.navigationController;
  if (!n)
    [NSException raise:NSGenericException
                format:@"Push segues can only be used when the source controller is managed by an instance of "
                       @"UINavigationController."];
  [n pushViewController:to animated:!_still];
}
@end
@interface UIStoryboardReplaceSegueTemplate : UIStoryboardSegueTemplate
@end
@implementation UIStoryboardReplaceSegueTemplate
- (void)_apxShow:(UIViewController *)to from:(UIViewController *)source sender:(id)sender {
  [source showDetailViewController:to sender:sender];
}
@end

@interface UIStoryboardPresentationSegueTemplate : UIStoryboardSegueTemplate
@end
@implementation UIStoryboardPresentationSegueTemplate {
  BOOL _still, _hasStyle, _hasTransition;
 @package
  NSInteger _style, _transition;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _still = [c containsValueForKey:@"UIAnimates"] && ![c decodeBoolForKey:@"UIAnimates"];
    _hasStyle = [c containsValueForKey:@"UIModalPresentationStyle"] &&
                ![c decodeBoolForKey:@"UIUseDefaultModalPresentationStyle"];
    _hasTransition =
        [c containsValueForKey:@"UIModalTransitionStyle"] && ![c decodeBoolForKey:@"UIUseDefaultModalTransitionStyle"];
    _style = [c decodeIntegerForKey:@"UIModalPresentationStyle"];
    _transition = [c decodeIntegerForKey:@"UIModalTransitionStyle"];
  }
  return self;
}
- (void)_apxPrepare:(UIViewController *)to sender:(id)sender {
  if (_hasStyle) to.modalPresentationStyle = _style;
  if (_hasTransition) to.modalTransitionStyle = _transition;
}
- (void)_apxShow:(UIViewController *)to from:(UIViewController *)source sender:(id)sender {
  [source presentViewController:to animated:!_still completion:nil];
}
@end
@interface UIStoryboardModalSegueTemplate : UIStoryboardPresentationSegueTemplate
@end
@implementation UIStoryboardModalSegueTemplate
@end
@interface UIStoryboardPopoverPresentationSegueTemplate : UIStoryboardPresentationSegueTemplate
@end
@implementation UIStoryboardPopoverPresentationSegueTemplate {
  NSInteger _arrows;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c]))
    _arrows = [c containsValueForKey:@"UIPermittedArrowDirections"]
                  ? [c decodeIntegerForKey:@"UIPermittedArrowDirections"]
                  : UIPopoverArrowDirectionAny;
  return self;
}
- (void)_apxPrepare:(UIViewController *)to sender:(id)sender {
  to.modalPresentationStyle = UIModalPresentationPopover;
  UIPopoverPresentationController *p = to.popoverPresentationController;
  id from = _anchor ?: sender;
  p.permittedArrowDirections = _arrows;
  if ([from isKindOfClass:[UIBarButtonItem class]]) p.barButtonItem = from;
  if (![from isKindOfClass:[UIView class]]) return;
  p.sourceView = from;
  p.sourceRect = ((UIView *)from).bounds;
}
@end
@interface UIStoryboardPopoverSegueTemplate : UIStoryboardPopoverPresentationSegueTemplate
@end
@implementation UIStoryboardPopoverSegueTemplate
@end

@interface UIStoryboardEmbedSegueTemplate : UIStoryboardSegueTemplate
@end
@implementation UIStoryboardEmbedSegueTemplate
- (void)_apxShow:(UIViewController *)to from:(UIViewController *)source sender:(id)sender {
  UIView *in = _container;
  if (!in) return;
  [source addChildViewController:to];
  UIView *v = to.view;
  v.frame = in.bounds;
  v.translatesAutoresizingMaskIntoConstraints = YES;
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [in addSubview:v];
  [to didMoveToParentViewController:source];
}
@end

void apx_perform_segue(UIViewController *vc, NSString *identifier, id sender) {
  ApxScene *scene = scene_of(vc);
  if (scene && identifier)
    for (UIStoryboardSegueTemplate *t in scene->_segues)
      if ([t->_identifier isEqualToString:identifier]) return [t _apxPerform:sender];
  [NSException raise:NSInvalidArgumentException
              format:@"Receiver (%@) has no segue with identifier '%@'", vc, identifier];
}

// ---- Segues of cells ----
static char kSelection, kAccessory;
@implementation UIView (ApxCellSegues)
- (void)setSelectionSegueTemplate:(UIStoryboardSegueTemplate *)t {
  objc_setAssociatedObject(self, &kSelection, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (void)setAccessoryActionSegueTemplate:(UIStoryboardSegueTemplate *)t {
  objc_setAssociatedObject(self, &kAccessory, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (void)setAccessoryActionSegueTemplateStorage:(UIStoryboardSegueTemplate *)t {
  [self setAccessoryActionSegueTemplate:t];
}
@end
BOOL apx_cell_segue(UIView *cell, BOOL accessory) {
  UIStoryboardSegueTemplate *t = cell ? objc_getAssociatedObject(cell, accessory ? &kAccessory : &kSelection) : nil;
  [t perform:cell];
  return t != nil;
}

// ---- Unwinding ----
@implementation UIStoryboardUnwindSegueSource
@synthesize sourceViewController = _controller, unwindAction = _action, sender = _sender;
- (instancetype)_initApxWithController:(UIViewController *)vc action:(SEL)action sender:(id)sender {
  if ((self = [super init])) _controller = vc, _action = action, _sender = sender;
  return self;
}
@end
static BOOL inside(UIViewController *vc, UIViewController *container) {
  for (; vc; vc = vc.parentViewController) if (vc == container) return YES;
  return NO;
}
@implementation UIViewController (UIStoryboardUnwinding)
- (BOOL)canPerformUnwindSegueAction:(SEL)action fromViewController:(UIViewController *)from withSender:(id)sender {
  return from != self && [self respondsToSelector:action];
}
- (BOOL)canPerformUnwindSegueAction:(SEL)action fromViewController:(UIViewController *)from sender:(id)sender {
  return [self canPerformUnwindSegueAction:action fromViewController:from withSender:sender];
}
- (UIViewController *)childViewControllerContainingSegueSource:(UIStoryboardUnwindSegueSource *)source {
  for (UIViewController *top = source.sourceViewController; top;) {
    UIViewController *child = nil;
    for (UIViewController *vc = top; vc; vc = vc.parentViewController) {
      if (vc == self) return child;
      child = vc;
    }
    top = child.presentingViewController;
  }
  return nil;
}
- (NSArray<UIViewController *> *)allowedChildViewControllersForUnwindingFromSource:
    (UIStoryboardUnwindSegueSource *)source {
  UIViewController *from = [self childViewControllerContainingSegueSource:source];
  NSMutableArray *all = [NSMutableArray array];
  for (UIViewController *vc in self.childViewControllers.reverseObjectEnumerator) if (vc != from) [all addObject:vc];
  return all;
}
- (void)unwindForSegue:(UIStoryboardSegue *)segue towardsViewController:(UIViewController *)next {}
@end
@implementation UINavigationController (ApxUnwinding)
- (void)unwindForSegue:(UIStoryboardSegue *)segue towardsViewController:(UIViewController *)next {
  if (self.topViewController != next && [self.viewControllers containsObject:next])
    [self popToViewController:next animated:self.presentedViewController == nil];
}
@end
@implementation UITabBarController (ApxUnwinding)
- (void)unwindForSegue:(UIStoryboardSegue *)segue towardsViewController:(UIViewController *)next {
  if ([self.viewControllers containsObject:next]) self.selectedViewController = next;
}
@end

@interface UIStoryboardUnwindSegueTemplate : UIStoryboardSegueTemplate
@end
@implementation UIStoryboardUnwindSegueTemplate {
  NSString *_action;
  BOOL _still;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _action = [c decodeObjectForKey:@"UIAction"] ?: [c decodeObjectForKey:@"UIActionName"];
    _still = [c containsValueForKey:@"UIAnimates"] && ![c decodeBoolForKey:@"UIAnimates"];
  }
  return self;
}
static UIViewController *search(UIViewController *vc, UIStoryboardUnwindSegueSource *source) {
  for (UIViewController *child in [vc allowedChildViewControllersForUnwindingFromSource:source]) {
    UIViewController *found = search(child, source);
    if (found) return found;
  }
  BOOL can = [vc canPerformUnwindSegueAction:source.unwindAction fromViewController:source.sourceViewController
                                      sender:source.sender];
  return can ? vc : nil;
}
- (void)_apxPerform:(id)sender {
  UIViewController *source = _viewController, *to = nil;
  SEL action = _action ? NSSelectorFromString(_action) : NULL;
  if (!source || !action) return;
  UIStoryboardUnwindSegueSource *what = [[UIStoryboardUnwindSegueSource alloc] _initApxWithController:source
                                                                                           action:action
                                                                                           sender:sender];
  // Up through the containers and those that present them; each looks into its other children first.
  for (UIViewController *vc = source; vc && !to;) {
    vc = vc.parentViewController ?: vc.presentingViewController;
    if (vc) to = search(vc, what);
  }
  if (!to) return;  // as on iOS: nothing happens
  Class c = _className ? NSClassFromString(_className) : Nil;
  if (![c isSubclassOfClass:[UIStoryboardSegue class]]) c = [UIStoryboardSegue class];
  UIStoryboardSegue *segue = [[c alloc] initWithIdentifier:_identifier source:source destination:to];
  [segue _apxHandler:^{ [self _apxUnwind:segue]; }];
  [source prepareForSegue:segue sender:sender];
  ((void (*)(id, SEL, id))objc_msgSend)(to, action, segue);
  [segue perform];
  [segue _apxHandler:nil];
}
- (void)_apxUnwind:(UIStoryboardSegue *)segue {
  UIViewController *to = segue.destinationViewController, *presenter = nil, *root = segue.sourceViewController;
  while (YES) {
    while (root.parentViewController) root = root.parentViewController;
    if (inside(to, root) || !root.presentingViewController) break;
    root = presenter = root.presentingViewController;
  }
  // Where a controller in the way was presented, only what covers the destination goes.
  if (presenter) [presenter dismissViewControllerAnimated:!_still completion:nil];
  for (UIViewController *vc = to; vc.parentViewController; vc = vc.parentViewController)
    [vc.parentViewController unwindForSegue:segue towardsViewController:vc];
}
@end
