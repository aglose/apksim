// https://developer.apple.com/documentation/carplay
// No car ever connects, so the system never makes a CPTemplateApplicationScene for the app's scene delegate, and an app's CarPlay side
// is not reached: what a phone answers that is not in a car. What an app makes ahead of that (its templates, sections, items and
// buttons, and the shared Now Playing template) holds what it is given. The sizes and numbers that a car would say are guesses
// (UNDOCUMENTED: "a vehicle can provide a specific value").
#import <CarPlay/CarPlay.h>
#import "apx.h"

const CGSize CPMaximumListSectionImageSize = {44, 44};
const NSUInteger CPMaximumNumberOfGridImages = 8;
const NSUInteger CPGridTemplateMaximumItems = 8;
const CGSize CPNowPlayingButtonMaximumImageSize = {20, 20};
const CGSize CPButtonMaximumImageSize = {50, 50};
NSString *const CarPlayErrorDomain = @"CarPlayErrorDomain";
UISceneSessionRole const CPTemplateApplicationSceneSessionRoleApplication = @"CPTemplateApplicationSceneSessionRoleApplication";

static const CGSize kListImage = {44, 44}, kRowImage = {74, 74}, kCardImage = {120, 160}, kGridImage = {40, 40};

// ---- What only a car has ----

@implementation CPTemplateApplicationScene
@dynamic delegate;
- (UIUserInterfaceStyle)contentStyle {
  return UIUserInterfaceStyleDark;
}
@end

@implementation CPWindow
- (UILayoutGuide *)mapButtonSafeAreaLayoutGuide {
  return self.safeAreaLayoutGuide;
}
@end

@implementation CPSessionConfiguration
- (instancetype)initWithDelegate:(id<CPSessionConfigurationDelegate>)delegate {
  if ((self = [super init])) _delegate = delegate;
  return self;
}

- (CPContentStyle)contentStyle {
  return CPContentStyleDark;
}
@end

// A stack that nobody sees: an app cannot get one but by making it, and then it does what its methods say.
@implementation CPInterfaceController {
  NSMutableArray<CPTemplate *> *_stack;
}

- (instancetype)init {
  if (!(self = [super init])) return nil;
  apx_gap("CarPlay: there is no car, no template is shown");
  _stack = [NSMutableArray new];
  return self;
}

- (UITraitCollection *)carTraitCollection {
  return UITraitCollection.currentTraitCollection;
}

- (NSArray *)templates {
  return [_stack copy];
}

- (CPTemplate *)rootTemplate {
  return _stack.firstObject;
}

- (CPTemplate *)topTemplate {
  return _stack.lastObject;
}

static void finish(void (^completion)(BOOL, NSError *), BOOL done) {
  if (completion)
    dispatch_async(dispatch_get_main_queue(), ^{
      completion(done, done ? nil : [NSError errorWithDomain:CarPlayErrorDomain code:0 userInfo:nil]);
    });
}

- (void)setRootTemplate:(CPTemplate *)root animated:(BOOL)animated completion:(void (^)(BOOL, NSError *))completion {
  [_stack setArray:@[ root ]];
  finish(completion, YES);
}

- (void)pushTemplate:(CPTemplate *)one animated:(BOOL)animated completion:(void (^)(BOOL, NSError *))completion {
  [_stack addObject:one];
  finish(completion, YES);
}

- (void)popTemplateAnimated:(BOOL)animated completion:(void (^)(BOOL, NSError *))completion {
  BOOL can = _stack.count > 1;
  if (can) [_stack removeLastObject];
  finish(completion, can);
}

- (void)popToRootTemplateAnimated:(BOOL)animated completion:(void (^)(BOOL, NSError *))completion {
  if (_stack.count > 1) [_stack removeObjectsInRange:NSMakeRange(1, _stack.count - 1)];
  finish(completion, YES);
}

- (void)popToTemplate:(CPTemplate *)target animated:(BOOL)animated completion:(void (^)(BOOL, NSError *))completion {
  NSUInteger at = [_stack indexOfObjectIdenticalTo:target];
  if (at != NSNotFound) [_stack removeObjectsInRange:NSMakeRange(at + 1, _stack.count - at - 1)];
  finish(completion, at != NSNotFound);
}

- (void)presentTemplate:(CPTemplate *)one animated:(BOOL)animated completion:(void (^)(BOOL, NSError *))completion {
  _presentedTemplate = one;
  finish(completion, YES);
}

- (void)dismissTemplateAnimated:(BOOL)animated completion:(void (^)(BOOL, NSError *))completion {
  _presentedTemplate = nil;
  finish(completion, YES);
}

- (void)setRootTemplate:(CPTemplate *)root animated:(BOOL)animated {
  [self setRootTemplate:root animated:animated completion:nil];
}

- (void)pushTemplate:(CPTemplate *)one animated:(BOOL)animated {
  [self pushTemplate:one animated:animated completion:nil];
}

- (void)popTemplateAnimated:(BOOL)animated {
  [self popTemplateAnimated:animated completion:nil];
}

- (void)popToRootTemplateAnimated:(BOOL)animated {
  [self popToRootTemplateAnimated:animated completion:nil];
}

- (void)popToTemplate:(CPTemplate *)target animated:(BOOL)animated {
  [self popToTemplate:target animated:animated completion:nil];
}

- (void)presentTemplate:(CPTemplate *)one animated:(BOOL)animated {
  [self presentTemplate:one animated:animated completion:nil];
}

- (void)dismissTemplateAnimated:(BOOL)animated {
  [self dismissTemplateAnimated:animated completion:nil];
}
@end

// ---- Templates ----

@implementation CPTemplate
+ (BOOL)supportsSecureCoding {
  return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
  apx_gap("CarPlay: an archived template");
  return nil;
}

- (void)encodeWithCoder:(NSCoder *)coder {
  apx_gap("CarPlay: an archived template");
}
@end

@implementation CPTabBarTemplate
+ (NSInteger)maximumTabCount {
  return 4;
}

- (instancetype)initWithTemplates:(NSArray *)templates {
  if ((self = [super init])) [self updateTemplates:templates];
  return self;
}

- (void)updateTemplates:(NSArray *)templates {
  _templates = [templates copy];
  if (![_templates containsObject:_selectedTemplate]) _selectedTemplate = _templates.firstObject;
}

- (void)selectTemplate:(CPTemplate *)one {
  if ([_templates containsObject:one]) _selectedTemplate = one;
}

- (void)selectTemplateAtIndex:(NSInteger)index {
  if (index >= 0 && index < (NSInteger)_templates.count) _selectedTemplate = _templates[(NSUInteger)index];
}
@end

@implementation CPListTemplate
@synthesize backButton, leadingNavigationBarButtons, trailingNavigationBarButtons;
+ (NSUInteger)maximumSectionCount {
  return 40;
}

+ (NSUInteger)maximumItemCount {
  return 200;
}

+ (CGSize)maximumGridButtonImageSize {
  return kGridImage;
}

+ (NSUInteger)maximumHeaderGridButtonCount {
  return 8;
}

- (instancetype)initWithTitle:(NSString *)title sections:(NSArray *)sections {
  if (!(self = [super init])) return nil;
  _title = [title copy];
  _sections = [sections copy];
  _emptyViewTitleVariants = _emptyViewSubtitleVariants = @[];
  self.leadingNavigationBarButtons = self.trailingNavigationBarButtons = @[];
  return self;
}

- (void)updateSections:(NSArray *)sections {
  _sections = [sections copy];
}

- (NSUInteger)sectionCount {
  return _sections.count;
}

- (NSUInteger)itemCount {
  NSUInteger count = 0;
  for (CPListSection *section in _sections) count += section.items.count;
  return count;
}

- (NSIndexPath *)indexPathForItem:(id<CPListTemplateItem>)item {
  for (NSUInteger i = 0; i < _sections.count; i++) {
    NSUInteger at = [_sections[i] indexOfItem:item];
    if (at != NSNotFound) return [NSIndexPath indexPathForRow:(NSInteger)at inSection:(NSInteger)i];
  }
  return nil;
}
@end

@implementation CPGridTemplate
@synthesize backButton, leadingNavigationBarButtons, trailingNavigationBarButtons;
+ (CGSize)maximumGridButtonImageSize {
  return kGridImage;
}

- (instancetype)initWithTitle:(NSString *)title gridButtons:(NSArray *)buttons {
  if (!(self = [super init])) return nil;
  self.leadingNavigationBarButtons = self.trailingNavigationBarButtons = @[];
  [self updateTitle:title];
  [self updateGridButtons:buttons];
  return self;
}

- (void)updateTitle:(NSString *)title {
  _title = [title copy];
}

- (void)updateGridButtons:(NSArray *)buttons {
  _gridButtons = [buttons copy];
}
@end

@implementation CPNowPlayingTemplate {
  NSHashTable *_observers;
}
+ (CPNowPlayingTemplate *)sharedTemplate {
  static CPNowPlayingTemplate *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    shared = [self new];
  });
  return shared;
}

- (instancetype)init {
  if (!(self = [super init])) return nil;
  _observers = [NSHashTable weakObjectsHashTable];
  _nowPlayingButtons = @[];
  _upNextTitle = @"";
  return self;
}

- (void)updateNowPlayingButtons:(NSArray *)buttons {
  _nowPlayingButtons = [buttons copy];
}

- (void)addObserver:(id<CPNowPlayingTemplateObserver>)observer {
  [_observers addObject:observer];
}

- (void)removeObserver:(id<CPNowPlayingTemplateObserver>)observer {
  [_observers removeObject:observer];
}
@end

@implementation CPInformationTemplate
@synthesize backButton, leadingNavigationBarButtons, trailingNavigationBarButtons;
- (instancetype)initWithTitle:(NSString *)title layout:(CPInformationTemplateLayout)layout items:(NSArray *)items actions:(NSArray *)actions {
  if (!(self = [super init])) return nil;
  _title = [title copy];
  _layout = layout;
  _items = [items copy];
  _actions = [actions copy];
  self.leadingNavigationBarButtons = self.trailingNavigationBarButtons = @[];
  return self;
}
@end

@implementation CPActionSheetTemplate
- (instancetype)initWithTitle:(NSString *)title message:(NSString *)message actions:(NSArray *)actions {
  if (!(self = [super init])) return nil;
  _title = [title copy];
  _message = [message copy];
  _actions = [actions copy];
  return self;
}
@end

@implementation CPAlertTemplate
+ (NSUInteger)maximumActionCount {
  return 2;
}

- (instancetype)initWithTitleVariants:(NSArray *)titles actions:(NSArray *)actions {
  if (!(self = [super init])) return nil;
  _titleVariants = [titles copy];
  _actions = [actions copy];
  return self;
}
@end

// ---- What is in them ----

@implementation CPListSection
- (instancetype)initWithItems:(NSArray *)items {
  return [self initWithItems:items header:nil sectionIndexTitle:nil];
}

- (instancetype)initWithItems:(NSArray *)items header:(NSString *)header sectionIndexTitle:(NSString *)title {
  return [self initWithItems:items header:header headerSubtitle:nil headerImage:nil headerButton:nil sectionIndexTitle:title];
}

- (instancetype)initWithItems:(NSArray *)items
                       header:(NSString *)header
               headerSubtitle:(NSString *)subtitle
                  headerImage:(UIImage *)image
                 headerButton:(CPButton *)button
            sectionIndexTitle:(NSString *)title {
  if (!(self = [super init])) return nil;
  _items = [items copy];
  _header = [header copy];
  _headerSubtitle = [subtitle copy];
  _headerImage = image;
  _headerButton = button;
  _sectionIndexTitle = [title copy];
  return self;
}

- (NSUInteger)indexOfItem:(id<CPListTemplateItem>)item {
  return [_items indexOfObject:item];
}

- (id<CPListTemplateItem>)itemAtIndex:(NSUInteger)index {
  return _items[index];
}
@end

@implementation CPListItem
+ (CGSize)maximumImageSize {
  return kListImage;
}

- (instancetype)initWithText:(NSString *)text detailText:(NSString *)detail {
  return [self initWithText:text detailText:detail image:nil];
}

- (instancetype)initWithText:(NSString *)text detailText:(NSString *)detail image:(UIImage *)image {
  return [self initWithText:text detailText:detail image:image accessoryImage:nil accessoryType:CPListItemAccessoryTypeNone];
}

- (instancetype)initWithText:(NSString *)text detailText:(NSString *)detail image:(UIImage *)image showsDisclosureIndicator:(BOOL)shows {
  return [self initWithText:text
                 detailText:detail
                      image:image
             accessoryImage:nil
              accessoryType:shows ? CPListItemAccessoryTypeDisclosureIndicator : CPListItemAccessoryTypeNone];
}

- (instancetype)initWithText:(NSString *)text
                  detailText:(NSString *)detail
                       image:(UIImage *)image
              accessoryImage:(UIImage *)accessory
               accessoryType:(CPListItemAccessoryType)type {
  if (!(self = [super init])) return nil;
  _text = [text copy];
  _detailText = [detail copy];
  _image = image;
  _accessoryImage = accessory;
  _accessoryType = type;
  _enabled = YES;
  return self;
}

- (void)setText:(NSString *)text {
  _text = [text copy];
}

- (void)setDetailText:(NSString *)text {
  _detailText = [text copy];
}

- (void)setImage:(UIImage *)image {
  _image = image;
}

- (void)setAccessoryImage:(UIImage *)image {
  _accessoryImage = image;
}

- (BOOL)showsDisclosureIndicator {
  return _accessoryType == CPListItemAccessoryTypeDisclosureIndicator;
}

- (BOOL)showsExplicitLabel {
  return _explicitContent;
}

- (void)setShowsExplicitLabel:(BOOL)shows {
  _explicitContent = shows;
}
@end

@implementation CPListImageRowItem
+ (CGSize)maximumImageSize {
  return kRowImage;
}

- (instancetype)initApxText:(NSString *)text elements:(NSArray *)elements lines:(BOOL)lines {
  if (!(self = [super init])) return nil;
  _text = [text copy];
  _elements = [elements copy];
  _allowsMultipleLines = lines;
  _enabled = YES;
  _gridImages = @[];
  _imageTitles = @[];
  return self;
}

- (instancetype)initWithText:(NSString *)text elements:(NSArray *)elements allowsMultipleLines:(BOOL)lines {
  return [self initApxText:text elements:elements lines:lines];
}

- (instancetype)initWithText:(NSString *)text cardElements:(NSArray *)elements allowsMultipleLines:(BOOL)lines {
  return [self initApxText:text elements:elements lines:lines];
}

- (instancetype)initWithText:(NSString *)text gridElements:(NSArray *)elements allowsMultipleLines:(BOOL)lines {
  return [self initApxText:text elements:elements lines:lines];
}

- (instancetype)initWithText:(NSString *)text images:(NSArray *)images {
  return [self initWithText:text images:images imageTitles:@[]];
}

- (instancetype)initWithText:(NSString *)text images:(NSArray *)images imageTitles:(NSArray *)titles {
  if (!(self = [self initApxText:text elements:@[] lines:NO])) return nil;
  _gridImages = [images copy];
  _imageTitles = [titles copy];
  return self;
}

- (void)updateImages:(NSArray *)images {
  _gridImages = [images copy];
}
@end

@implementation CPListImageRowItemElement
+ (CGSize)maximumImageSize {
  return kRowImage;
}

- (instancetype)initApxImage:(UIImage *)image {
  if (!(self = [super init])) return nil;
  _image = image;
  _enabled = YES;
  return self;
}
@end

@implementation CPListImageRowItemRowElement
- (instancetype)initWithImage:(UIImage *)image title:(NSString *)title subtitle:(NSString *)subtitle {
  if (!(self = [super initApxImage:image])) return nil;
  _title = [title copy];
  _subtitle = [subtitle copy];
  return self;
}
@end

@implementation CPListImageRowItemCardElement
+ (CGSize)maximumImageSize {
  return kRowImage;
}

+ (CGSize)maximumFullHeightImageSize {
  return kCardImage;
}

- (instancetype)initWithImage:(UIImage *)image showsImageFullHeight:(BOOL)full title:(NSString *)title subtitle:(NSString *)subtitle tintColor:(UIColor *)tint {
  if (!(self = [super initApxImage:image])) return nil;
  _showsImageFullHeight = full;
  _title = [title copy];
  _subtitle = [subtitle copy];
  _tintColor = tint;
  return self;
}
@end

@implementation CPListImageRowItemGridElement
- (instancetype)initWithImage:(UIImage *)image {
  return [super initApxImage:image];
}
@end

@implementation CPInformationItem
- (instancetype)initWithTitle:(NSString *)title detail:(NSString *)detail {
  if (!(self = [super init])) return nil;
  _title = [title copy];
  _detail = [detail copy];
  return self;
}
@end

@implementation CPInformationRatingItem
- (instancetype)initWithRating:(NSNumber *)rating maximumRating:(NSNumber *)most title:(NSString *)title detail:(NSString *)detail {
  if (!(self = [super initWithTitle:title detail:detail])) return nil;
  _rating = rating;
  _maximumRating = most;
  return self;
}
@end

// ---- Buttons ----
// Their handlers are kept and never called: there is no screen to touch them on.

@implementation CPButton {
  void (^_handler)(CPButton *);
}
- (instancetype)initWithImage:(UIImage *)image handler:(void (^)(CPButton *))handler {
  if (!(self = [super init])) return nil;
  _image = image;
  _handler = [handler copy];
  _enabled = YES;
  return self;
}
@end

@implementation CPTextButton {
  void (^_handler)(CPTextButton *);
}
- (instancetype)initWithTitle:(NSString *)title textStyle:(CPTextButtonStyle)style handler:(void (^)(CPTextButton *))handler {
  if (!(self = [super init])) return nil;
  _title = [title copy];
  _textStyle = style;
  _handler = [handler copy];
  return self;
}
@end

@implementation CPGridButton {
  void (^_handler)(CPGridButton *);
}
- (instancetype)initWithTitleVariants:(NSArray *)titles image:(UIImage *)image handler:(void (^)(CPGridButton *))handler {
  if (!(self = [super init])) return nil;
  _titleVariants = [titles copy];
  _image = image;
  _handler = [handler copy];
  _enabled = YES;
  return self;
}

- (void)updateImage:(UIImage *)image {
  _image = image;
}

- (void)updateTitleVariants:(NSArray *)titles {
  _titleVariants = [titles copy];
}
@end

@implementation CPBarButton {
  CPBarButtonHandler _handler;
}
- (instancetype)initWithType:(CPBarButtonType)type handler:(CPBarButtonHandler)handler {
  if (!(self = [super init])) return nil;
  _buttonType = type;
  _handler = [handler copy];
  _enabled = YES;
  return self;
}

- (instancetype)initWithImage:(UIImage *)image handler:(CPBarButtonHandler)handler {
  if ((self = [self initWithType:CPBarButtonTypeImage handler:handler])) _image = image;
  return self;
}

- (instancetype)initWithTitle:(NSString *)title handler:(CPBarButtonHandler)handler {
  if ((self = [self initWithType:CPBarButtonTypeText handler:handler])) _title = [title copy];
  return self;
}
@end

@implementation CPNowPlayingButton {
  void (^_handler)(CPNowPlayingButton *);
}
- (instancetype)initWithHandler:(void (^)(CPNowPlayingButton *))handler {
  if (!(self = [super init])) return nil;
  _handler = [handler copy];
  _enabled = YES;
  return self;
}
@end

@implementation CPNowPlayingShuffleButton
@end
@implementation CPNowPlayingRepeatButton
@end
@implementation CPNowPlayingPlaybackRateButton
@end
@implementation CPNowPlayingAddToLibraryButton
@end
@implementation CPNowPlayingMoreButton
@end

@implementation CPNowPlayingImageButton
- (instancetype)initWithImage:(UIImage *)image handler:(void (^)(CPNowPlayingButton *))handler {
  if ((self = [super initWithHandler:handler])) _image = image;
  return self;
}
@end

@implementation CPAlertAction
- (instancetype)initWithTitle:(NSString *)title style:(CPAlertActionStyle)style handler:(CPAlertActionHandler)handler {
  if (!(self = [super init])) return nil;
  _title = [title copy];
  _style = style;
  _handler = [handler copy];
  return self;
}

- (instancetype)initWithTitle:(NSString *)title color:(UIColor *)color handler:(CPAlertActionHandler)handler {
  if ((self = [self initWithTitle:title style:CPAlertActionStyleDefault handler:handler])) _color = color;
  return self;
}
@end
