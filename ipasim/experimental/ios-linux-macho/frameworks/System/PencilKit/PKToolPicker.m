// The palette of tools: a bar at the bottom of the window, as on an iPhone, while one of its responders is the first. The look is ours.
#import "PencilKit_Private.h"
#import "UIKit/layout/UIKitBridge_Private.h"
#import "UIKit/core/UIKitCore_Private.h"
#import <objc/runtime.h>

@interface PKToolPickerItem ()
- (instancetype)_initApx:(NSString *)identifier tool:(PKTool *)tool;
@property (nonatomic, strong) PKTool *_apxTool;
- (UIImage *)_apxImage;
- (NSString *)_apxName;
@end
@implementation PKToolPickerItem
- (instancetype)_initApx:(NSString *)identifier tool:(PKTool *)tool {
  if ((self = [super init])) _identifier = [identifier copy], __apxTool = tool;
  return self;
}
- (PKTool *)tool { return self._apxTool; }
- (id)copyWithZone:(NSZone *)zone { return [[self.class allocWithZone:zone] _initApx:_identifier tool:self._apxTool]; }
- (NSString *)_apxName { return @"Tool"; }
- (UIImage *)_apxImage { return nil; }
@end

static UIImage *symbol(NSString *name) {
  return [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:24]];
}

@implementation PKToolPickerInkingItem
// UNDOCUMENTED: the identifiers.
- (instancetype)initWithInkType:(PKInkType)type color:(UIColor *)color width:(CGFloat)width azimuth:(CGFloat)azimuth identifier:(NSString *)identifier {
  PKInkingTool *tool = [[PKInkingTool alloc] initWithInkType:type color:color width:width azimuth:azimuth];
  if ((self = [super _initApx:identifier ?: type tool:tool])) _allowsColorSelection = YES;
  return self;
}
- (instancetype)initWithInkType:(PKInkType)type color:(UIColor *)color width:(CGFloat)width identifier:(NSString *)identifier {
  return [self initWithInkType:type color:color width:width azimuth:[[PKInkingTool alloc] initWithInkType:type color:color].azimuth identifier:identifier];
}
- (instancetype)initWithInkType:(PKInkType)type color:(UIColor *)color width:(CGFloat)width {
  return [self initWithInkType:type color:color width:width identifier:nil];
}
- (instancetype)initWithInkType:(PKInkType)type color:(UIColor *)color {
  return [self initWithInkType:type color:color width:[PKInkingTool defaultWidthForInkType:type]];
}
- (instancetype)initWithInkType:(PKInkType)type width:(CGFloat)width { return [self initWithInkType:type color:UIColor.blackColor width:width]; }
- (instancetype)initWithInkType:(PKInkType)type { return [self initWithInkType:type color:UIColor.blackColor]; }
- (id)copyWithZone:(NSZone *)zone {
  PKToolPickerInkingItem *o = [super copyWithZone:zone];
  o->_allowsColorSelection = _allowsColorSelection;
  return o;
}
- (PKInkingTool *)inkingTool { return (PKInkingTool *)self._apxTool; }
- (NSString *)_apxName {
  NSDictionary *names = @{PKInkTypePen : @"Pen", PKInkTypePencil : @"Pencil", PKInkTypeMarker : @"Marker", PKInkTypeMonoline : @"Monoline",
                          PKInkTypeFountainPen : @"Fountain Pen", PKInkTypeWatercolor : @"Watercolor", PKInkTypeCrayon : @"Crayon", PKInkTypeReed : @"Reed Pen"};
  return names[self.inkingTool.inkType] ?: self.inkingTool.inkType;
}
// A stroke of it.
- (UIImage *)_apxImage {
  PKInkingTool *t = self.inkingTool;
  double w = fmin(t.width, 12), h = t.azimuth ? w * 0.3 : w;
  NSMutableArray *points = [NSMutableArray array];
  double at[5][2] = {{6, 26}, {12, 8}, {17, 20}, {22, 26}, {30, 8}};
  for (int i = 0; i < 5; i++) {
    [points addObject:[[PKStrokePoint alloc] initWithLocation:CGPointMake(at[i][0], at[i][1]) timeOffset:0 size:CGSizeMake(w, h) opacity:1 force:1
                                                      azimuth:t.azimuth altitude:M_PI_2]];
  }
  PKStroke *s = [[PKStroke alloc] initWithInk:t.ink strokePath:[[PKStrokePath alloc] initWithControlPoints:points creationDate:[NSDate date]]
                                    transform:CGAffineTransformIdentity mask:nil randomSeed:1];
  return [[[PKDrawing alloc] initWithStrokes:@[ s ]] imageFromRect:CGRectMake(0, 0, 36, 34) scale:0];
}
@end
@implementation PKToolPickerEraserItem
- (instancetype)initWithEraserType:(PKEraserType)type width:(CGFloat)width {
  return [super _initApx:type == PKEraserTypeVector ? @"com.apple.eraser.vector" : @"com.apple.eraser.bitmap"
                    tool:[[PKEraserTool alloc] initWithEraserType:type width:width]];
}
- (instancetype)initWithEraserType:(PKEraserType)type { return [self initWithEraserType:type width:[PKEraserTool defaultWidthForEraserType:type]]; }
- (PKEraserTool *)eraserTool { return (PKEraserTool *)self._apxTool; }
- (NSString *)_apxName { return @"Eraser"; }
- (UIImage *)_apxImage { return symbol(@"eraser"); }
@end
@implementation PKToolPickerLassoItem
- (instancetype)init { return [super _initApx:@"com.apple.lasso" tool:[PKLassoTool new]]; }
- (PKLassoTool *)lassoTool { return (PKLassoTool *)self._apxTool; }
- (NSString *)_apxName { return @"Lasso"; }
- (UIImage *)_apxImage { return symbol(@"lasso"); }
@end
@implementation PKToolPickerRulerItem
- (instancetype)init { return [super _initApx:@"com.apple.ruler" tool:nil]; }
- (NSString *)_apxName { return @"Ruler"; }
- (UIImage *)_apxImage { return symbol(@"ruler"); }
@end
@implementation PKToolPickerScribbleItem
- (instancetype)init { return [super _initApx:@"com.apple.scribble" tool:nil]; }
- (NSString *)_apxName { return @"Scribble"; }
- (UIImage *)_apxImage { return symbol(@"scribble"); }
@end
@implementation PKToolPickerCustomItemConfiguration
- (instancetype)initWithIdentifier:(NSString *)identifier name:(NSString *)name {
  if ((self = [super init])) {
    _identifier = [identifier copy];
    _name = [name copy];
    _widthVariants = @{};
    _defaultColor = UIColor.blackColor;
    _toolAttributeControls = PKToolPickerCustomItemControlOptionsWidth | PKToolPickerCustomItemControlOptionsOpacity;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  PKToolPickerCustomItemConfiguration *o = [[PKToolPickerCustomItemConfiguration allocWithZone:zone] initWithIdentifier:_identifier name:_name];
  o.imageProvider = _imageProvider;
  o.viewControllerProvider = _viewControllerProvider;
  o.defaultWidth = _defaultWidth;
  o.widthVariants = _widthVariants;
  o.defaultColor = _defaultColor;
  o.allowsColorSelection = _allowsColorSelection;
  o.toolAttributeControls = _toolAttributeControls;
  return o;
}
@end
@implementation PKToolPickerCustomItem { UIImage *_image; }
- (instancetype)initWithConfiguration:(PKToolPickerCustomItemConfiguration *)c {
  if ((self = [super _initApx:c.identifier tool:nil])) {
    _configuration = [c copy];
    _color = c.defaultColor;
    _width = c.defaultWidth;
    _allowsColorSelection = c.allowsColorSelection;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  PKToolPickerCustomItem *o = [[PKToolPickerCustomItem allocWithZone:zone] initWithConfiguration:_configuration];
  o.color = _color;
  o.width = _width;
  o.allowsColorSelection = _allowsColorSelection;
  return o;
}
- (void)reloadImage { _image = nil; }
- (NSString *)_apxName { return _configuration.name; }
- (UIImage *)_apxImage {
  if (!_image && _configuration.imageProvider) _image = _configuration.imageProvider(self);
  return _image;
}
@end

@interface PKToolPicker ()
- (UIResponder *)_apxShownFor;
- (void)_apxPick:(PKToolPickerItem *)item;
- (void)_apxColor:(UIColor *)color;
- (void)_apxLook;
- (void)_apxWidth:(double)width opacity:(double)opacity;
@end

@interface _ApxToolBar : UIView
- (instancetype)initWithPicker:(PKToolPicker *)picker;
- (void)_apxFill;
- (void)_apxFillAccessory;
- (void)_apxTogglePanel;
@end

// What the item's button is for, in a button of the palette's own.
static UIView *buttonOf(UIBarButtonItem *item) {
  if (!item || item.customView) return item.customView;
  __weak UIBarButtonItem *weak = item;
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:item.menu && !item.action && !item.primaryAction ? nil : [UIAction actionWithTitle:@"" image:nil identifier:nil handler:^(UIAction *a) {
    UIBarButtonItem *i = weak;
    if (i.primaryAction) [(UIControl *)a.sender sendAction:i.primaryAction];
    else if (i.action) [UIApplication.sharedApplication sendAction:i.action to:i.target from:i forEvent:nil];
  }]];
  if (item.menu) b.menu = item.menu, b.showsMenuAsPrimaryAction = !item.action && !item.primaryAction;
  [b setImage:item.image ?: item.primaryAction.image forState:UIControlStateNormal];
  if (!b.currentImage) [b setTitle:item.title ?: item.primaryAction.title forState:UIControlStateNormal];
  b.accessibilityLabel = item.accessibilityLabel ?: item.title ?: item.primaryAction.title;
  b.enabled = item.enabled;
  return b;
}

// Above the palette while a tool that is chosen already is tapped once more: how wide its lines are, how much shows through, and what the app has for it.
@interface _ApxToolPanel : UIView
- (instancetype)initWithPicker:(PKToolPicker *)picker;
@end
@implementation _ApxToolPanel {
  __weak PKToolPicker *_picker;
  UISlider *_width, *_opacity;
  NSArray<NSNumber *> *_widths;
  NSMutableArray<UIButton *> *_variants;
  UIViewController *_own;
}
- (UISlider *)_apxSlider:(NSString *)name from:(double)least to:(double)most at:(double)value {
  UISlider *s = [UISlider new];
  s.minimumValue = least, s.maximumValue = most, s.value = value, s.accessibilityLabel = name;
  [s addTarget:self action:@selector(_apxMoved) forControlEvents:UIControlEventValueChanged];
  [self addSubview:s];
  return s;
}
- (instancetype)initWithPicker:(PKToolPicker *)picker {
  if (!(self = [super initWithFrame:CGRectZero])) return nil;
  _picker = picker;
  self.backgroundColor = UIColor.secondarySystemBackgroundColor;
  self.overrideUserInterfaceStyle = picker.overrideUserInterfaceStyle;
  self.layer.cornerRadius = 12;
  PKToolPickerItem *item = picker.selectedToolItem;
  double alpha = 1;
  if ([item isKindOfClass:PKToolPickerInkingItem.class]) {
    PKInkingTool *t = ((PKToolPickerInkingItem *)item).inkingTool;
    _width = [self _apxSlider:@"Width" from:[PKInkingTool minimumWidthForInkType:t.inkType] to:[PKInkingTool maximumWidthForInkType:t.inkType] at:t.width];
    [t.color getRed:NULL green:NULL blue:NULL alpha:&alpha];
    if (((PKToolPickerInkingItem *)item).allowsColorSelection) _opacity = [self _apxSlider:@"Opacity" from:0.05 to:1 at:alpha];
  } else if ([item isKindOfClass:PKToolPickerEraserItem.class]) {
    PKEraserTool *t = ((PKToolPickerEraserItem *)item).eraserTool;
    double most = [PKEraserTool maximumWidthForEraserType:t.eraserType];
    if (most > 0) _width = [self _apxSlider:@"Width" from:[PKEraserTool minimumWidthForEraserType:t.eraserType] to:most at:t.width];
  } else if ([item isKindOfClass:PKToolPickerCustomItem.class]) {
    PKToolPickerCustomItem *own = (PKToolPickerCustomItem *)item;
    PKToolPickerCustomItemConfiguration *c = own.configuration;
    _widths = [c.widthVariants.allKeys sortedArrayUsingSelector:@selector(compare:)];
    if (c.toolAttributeControls & PKToolPickerCustomItemControlOptionsWidth) {
      _variants = [NSMutableArray array];
      for (NSNumber *w in _widths) {
        __weak PKToolPicker *weak = picker;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithTitle:@"" image:c.widthVariants[w] identifier:nil handler:^(UIAction *a) { [weak _apxWidth:w.doubleValue opacity:-1]; }]];
        b.accessibilityLabel = [@"Width " stringByAppendingString:w.stringValue];
        [self addSubview:b];
        [_variants addObject:b];
      }
      if (!_widths.count) _width = [self _apxSlider:@"Width" from:1 to:fmax(50, own.width * 2) at:own.width];  // UNDOCUMENTED: from where to where
    }
    [own.color getRed:NULL green:NULL blue:NULL alpha:&alpha];
    if (own.allowsColorSelection && c.toolAttributeControls & PKToolPickerCustomItemControlOptionsOpacity) _opacity = [self _apxSlider:@"Opacity" from:0.05 to:1 at:alpha];
    if (c.viewControllerProvider && (_own = c.viewControllerProvider(own))) [self addSubview:_own.view];
  }
  return self;
}
- (void)_apxMoved { [_picker _apxWidth:_width ? _width.value : -1 opacity:_opacity ? _opacity.value : -1]; }
- (double)_apxHeight {  // 0: there is nothing to set
  double h = (_width || _variants.count ? 44 : 0) + (_opacity ? 44 : 0);
  if (_own) h += _own.preferredContentSize.height > 0 ? fmin(400, _own.preferredContentSize.height) : 120;
  return h ? h + 16 : 0;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  double y = 8, w = self.bounds.size.width, x = 16;
  for (UIButton *b in _variants) b.frame = CGRectMake(x, y, 44, 44), x += 52;
  if (_variants.count) y += 44;
  if (_width) _width.frame = CGRectMake(20, y, w - 40, 44), y += 44;
  if (_opacity) _opacity.frame = CGRectMake(20, y, w - 40, 44), y += 44;
  _own.view.frame = CGRectMake(0, y, w, fmax(0, self.bounds.size.height - 8 - y));
}
@end
@implementation _ApxToolBar {
  __weak PKToolPicker *_picker;
  UIScrollView *_tools;
  NSMutableArray<UIButton *> *_buttons, *_wells;
  NSArray<UIColor *> *_colors;
  UIButton *_undo, *_redo;
  UIView *_accessory;
  _ApxToolPanel *_panel;
  __weak PKToolPickerItem *_panelItem;
}
- (void)_apxFillAccessory {
  [_accessory removeFromSuperview];
  _accessory = buttonOf(_picker.accessoryItem);
  if (_accessory) [self addSubview:_accessory];
  [self setNeedsLayout];
}
- (void)_apxClosePanel {
  [_panel removeFromSuperview];
  _panel = nil;
}
- (void)_apxTogglePanel {
  if (_panel) { [self _apxClosePanel]; return; }
  _ApxToolPanel *panel = [[_ApxToolPanel alloc] initWithPicker:_picker];
  if (!panel._apxHeight) return;
  _panel = panel, _panelItem = _picker.selectedToolItem;
  [self.superview addSubview:_panel];
  [self setNeedsLayout];
}
- (void)willMoveToSuperview:(UIView *)view {
  [super willMoveToSuperview:view];
  if (!view) [self _apxClosePanel];
}
- (UIButton *)_apxButton:(NSString *)name image:(UIImage *)image does:(void (^)(PKToolPicker *))what {
  __weak PKToolPicker *picker = _picker;
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithTitle:@"" image:image identifier:nil handler:^(UIAction *a) {
    if (picker) what(picker);
  }]];
  b.accessibilityLabel = name;
  return b;
}
- (instancetype)initWithPicker:(PKToolPicker *)picker {
  if ((self = [super initWithFrame:CGRectZero])) {
    _picker = picker;
    self.backgroundColor = UIColor.secondarySystemBackgroundColor;
    self.overrideUserInterfaceStyle = picker.overrideUserInterfaceStyle;
    _tools = [UIScrollView new];
    _tools.showsHorizontalScrollIndicator = NO;
    [self addSubview:_tools];
    _buttons = [NSMutableArray array];
    for (PKToolPickerItem *item in picker.toolItems) {
      UIButton *b = [self _apxButton:item._apxName image:nil does:^(PKToolPicker *p) { [p _apxPick:item]; }];
      b.layer.cornerRadius = 8;
      [_tools addSubview:b];
      [_buttons addObject:b];
    }
    _colors = @[ UIColor.blackColor, UIColor.systemBlueColor, UIColor.systemGreenColor, UIColor.systemYellowColor, UIColor.systemRedColor ];
    NSArray *names = @[ @"Black", @"Blue", @"Green", @"Yellow", @"Red" ];
    _wells = [NSMutableArray array];
    for (NSUInteger i = 0; i < _colors.count; i++) {
      UIColor *color = _colors[i];
      UIButton *b = [self _apxButton:names[i] image:nil does:^(PKToolPicker *p) { [p _apxColor:color]; }];
      b.layer.cornerRadius = 14;
      [self addSubview:b];
      [_wells addObject:b];
    }
    _undo = [self _apxButton:@"Undo" image:[UIImage systemImageNamed:@"arrow.uturn.backward"] does:^(PKToolPicker *p) { [p._apxShownFor.undoManager undo]; }];
    _redo = [self _apxButton:@"Redo" image:[UIImage systemImageNamed:@"arrow.uturn.forward"] does:^(PKToolPicker *p) { [p._apxShownFor.undoManager redo]; }];
    [self addSubview:_undo];
    [self addSubview:_redo];
    [self _apxFill];
    [self _apxFillAccessory];
  }
  return self;
}
- (void)_apxFill {
  PKToolPicker *p = _picker;
  PKToolPickerItem *selected = p.selectedToolItem;
  NSArray *items = p.toolItems;
  if (_panel && _panelItem != selected) [self _apxClosePanel];
  for (NSUInteger i = 0; i < items.count; i++) {
    PKToolPickerItem *item = items[i];
    BOOL on = item == selected || (p.rulerActive && [item isKindOfClass:PKToolPickerRulerItem.class]);
    UIImage *image = item._apxImage;
    if ([item isKindOfClass:PKToolPickerInkingItem.class]) image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    [_buttons[i] setImage:image forState:UIControlStateNormal];
    [_buttons[i] setTitle:image ? nil : [item._apxName substringToIndex:MIN(2, item._apxName.length)] forState:UIControlStateNormal];
    _buttons[i].backgroundColor = on ? UIColor.systemGray4Color : UIColor.clearColor;
    _buttons[i].selected = on;
  }
  BOOL colored = NO;
  UIColor *color = nil;
  if ([selected isKindOfClass:PKToolPickerInkingItem.class]) {
    colored = ((PKToolPickerInkingItem *)selected).allowsColorSelection, color = ((PKToolPickerInkingItem *)selected).inkingTool.color;
  } else if ([selected isKindOfClass:PKToolPickerCustomItem.class]) {
    colored = ((PKToolPickerCustomItem *)selected).allowsColorSelection, color = ((PKToolPickerCustomItem *)selected).color;
  }
  BOOL dark = (p.colorUserInterfaceStyle ?: self.traitCollection.userInterfaceStyle) == UIUserInterfaceStyleDark;
  for (NSUInteger i = 0; i < _wells.count; i++) {
    UIButton *b = _wells[i];
    b.enabled = colored;
    b.alpha = colored ? 1 : 0.3;
    b.backgroundColor = dark ? [PKInkingTool convertColor:_colors[i] fromUserInterfaceStyle:UIUserInterfaceStyleLight to:UIUserInterfaceStyleDark] : _colors[i];
    b.selected = colored && [_colors[i] isEqual:color];
    b.layer.borderWidth = b.selected ? 3 : 0;
    b.layer.borderColor = UIColor.systemGrayColor.CGColor;
  }
}
- (void)traitCollectionDidChange:(UITraitCollection *)before {
  [super traitCollectionDidChange:before];
  [self _apxFill];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize s = self.bounds.size;
  double x = 12, step = 50;
  _tools.frame = CGRectMake(0, 0, s.width, 52);
  for (UIButton *b in _buttons) b.frame = CGRectMake(x, 4, 44, 44), x += step;
  _tools.contentSize = CGSizeMake(x + 6, 52);
  x = 16;
  for (UIButton *b in _wells) b.frame = CGRectMake(x, 58, 28, 28), x += 42;
  _redo.frame = CGRectMake(s.width - 52, 52, 44, 40);
  _undo.frame = CGRectMake(s.width - 100, 52, 44, 40);
  double wide = fmin(120, fmax(44, _accessory.intrinsicContentSize.width)), room = s.width - 104 - x;
  _accessory.hidden = room < 44;  // as documented it is there when there is space
  _accessory.frame = CGRectMake(s.width - 104 - fmin(wide, room), 52, fmin(wide, room), 40);
  double high = _panel._apxHeight;
  _panel.frame = CGRectMake(12, self.frame.origin.y - high - 8, s.width - 24, high);
}
@end

static NSHashTable<PKToolPicker *> *pickers;
static void changed(void) {
  for (PKToolPicker *p in pickers.allObjects) [p _apxLook];
}

@implementation PKToolPicker {
  NSPointerArray *_observers;  // weak, in the order in which they came: a canvas that was added first has the tool when the app hears of it
  NSHashTable<UIResponder *> *_responders;
  _ApxToolBar *_bar;
  __weak UIResponder *_first;
}
static char kShared, kState;
+ (PKToolPicker *)sharedToolPickerForWindow:(UIWindow *)window {
  if (!window) return nil;
  PKToolPicker *p = objc_getAssociatedObject(window, &kShared);
  if (!p) objc_setAssociatedObject(window, &kShared, p = [PKToolPicker new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return p;
}
+ (NSArray<PKToolPickerItem *> *)defaultToolItems {
  NSMutableArray *all = [NSMutableArray array];
  for (PKInkType t in @[ PKInkTypePen, PKInkTypeMonoline, PKInkTypeFountainPen, PKInkTypePencil, PKInkTypeMarker, PKInkTypeCrayon, PKInkTypeWatercolor ]) {
    BOOL marker = [t isEqual:PKInkTypeMarker];
    [all addObject:[[PKToolPickerInkingItem alloc] initWithInkType:t color:marker ? UIColor.systemYellowColor : UIColor.blackColor]];
  }
  [all addObject:[[PKToolPickerEraserItem alloc] initWithEraserType:PKEraserTypeBitmap]];
  [all addObject:[PKToolPickerLassoItem new]];
  [all addObject:[PKToolPickerRulerItem new]];
  return all;
}
- (instancetype)init { return [self initWithToolItems:PKToolPicker.defaultToolItems]; }
- (instancetype)initWithToolItems:(NSArray<PKToolPickerItem *> *)items {
  if (!items.count) [NSException raise:NSInvalidArgumentException format:@"*** -[PKToolPicker initWithToolItems:]: there is no item"];
  if ((self = [super init])) {
    NSMutableDictionary *seen = [NSMutableDictionary dictionary];
    NSMutableArray *all = [NSMutableArray array];
    for (PKToolPickerItem *item in items) {
      if (seen[item.identifier]) continue;
      seen[item.identifier] = item;
      [all addObject:item];
    }
    _toolItems = all;
    _selectedToolItem = all[0];
    for (PKToolPickerItem *item in all) {
      if (![item isKindOfClass:PKToolPickerRulerItem.class]) {
        _selectedToolItem = item;
        break;
      }
    }
    _observers = [NSPointerArray weakObjectsPointerArray];
    _responders = [NSHashTable weakObjectsHashTable];
    _showsDrawingPolicyControls = YES;
    _maximumSupportedContentVersion = PKContentVersionLatest;
    _colorMaximumLinearExposure = 1;
    if (!pickers) pickers = [NSHashTable weakObjectsHashTable];
    [pickers addObject:self];
    apx_first_responder_watch = changed;
  }
  return self;
}
- (void)dealloc {
  UIView *bar = _bar;
  if (bar) dispatch_async(dispatch_get_main_queue(), ^{ [bar removeFromSuperview]; });
}
- (void)addObserver:(id<PKToolPickerObserver>)observer {
  if (observer && ![_observers.allObjects containsObject:observer]) [_observers addPointer:(__bridge void *)observer];
}
- (void)removeObserver:(id<PKToolPickerObserver>)observer {
  for (NSUInteger i = _observers.count; i-- > 0;) {
    id o = (__bridge id)[_observers pointerAtIndex:i];
    if (!o || o == observer) [_observers removePointerAtIndex:i];
  }
}
- (void)_apxTell:(SEL)what {
  for (id<PKToolPickerObserver> o in _observers.allObjects) {
    if (![o respondsToSelector:what]) continue;
    ((void (*)(id, SEL, id))[(NSObject *)o methodForSelector:what])(o, what, self);
  }
}

// ---- What is selected ----
- (PKTool *)selectedTool { return _selectedToolItem.tool ?: [[PKInkingTool alloc] initWithInkType:PKInkTypePen color:UIColor.blackColor]; }
- (void)setSelectedTool:(PKTool *)tool {  // the item for such a tool gets it
  for (int exact = 1; exact >= 0; exact--) {
    for (PKToolPickerItem *item in _toolItems) {
      PKTool *t = item.tool;
      if (!t || t.class != tool.class) continue;
      if (exact && [t isKindOfClass:PKInkingTool.class] && ![((PKInkingTool *)t).inkType isEqual:((PKInkingTool *)tool).inkType]) continue;
      if (exact && [t isKindOfClass:PKEraserTool.class] && ((PKEraserTool *)t).eraserType != ((PKEraserTool *)tool).eraserType) continue;
      if (!exact && [t isKindOfClass:PKInkingTool.class]) continue;
      item._apxTool = tool;
      [self _apxSelect:item];
      return;
    }
  }
}
- (void)_apxSelect:(PKToolPickerItem *)item {
  _selectedToolItem = item;
  [_bar _apxFill];
  [self _apxSave];
  [self _apxTell:@selector(toolPickerSelectedToolItemDidChange:)];
  if (item.tool) [self _apxTell:@selector(toolPickerSelectedToolDidChange:)];
}
- (void)setSelectedToolItem:(PKToolPickerItem *)item {
  if (item != _selectedToolItem && [_toolItems containsObject:item]) [self _apxSelect:item];
}
- (NSString *)selectedToolItemIdentifier { return _selectedToolItem.identifier; }
- (void)setSelectedToolItemIdentifier:(NSString *)identifier {
  for (PKToolPickerItem *item in _toolItems) {
    if ([item.identifier isEqual:identifier]) self.selectedToolItem = item;
  }
}
- (void)setAccessoryItem:(UIBarButtonItem *)item {
  _accessoryItem = item;
  [_bar _apxFillAccessory];
}
- (void)_apxPick:(PKToolPickerItem *)item {
  if ([item isKindOfClass:PKToolPickerRulerItem.class]) self.rulerActive = !_rulerActive;
  else if (item == _selectedToolItem) [_bar _apxTogglePanel];
  else self.selectedToolItem = item;
}
- (void)_apxColor:(UIColor *)color {
  PKToolPickerItem *item = _selectedToolItem;
  if ([item isKindOfClass:PKToolPickerInkingItem.class]) {
    PKInkingTool *t = ((PKToolPickerInkingItem *)item).inkingTool;
    item._apxTool = [[PKInkingTool alloc] initWithInkType:t.inkType color:color width:t.width azimuth:t.azimuth];
  } else if ([item isKindOfClass:PKToolPickerCustomItem.class]) {
    ((PKToolPickerCustomItem *)item).color = color;
  }
  [self _apxSelect:item];
}
- (void)_apxWidth:(double)width opacity:(double)opacity {  // -1: as it is
  PKToolPickerItem *item = _selectedToolItem;
  if ([item isKindOfClass:PKToolPickerInkingItem.class]) {
    PKInkingTool *t = ((PKToolPickerInkingItem *)item).inkingTool;
    item._apxTool = [[PKInkingTool alloc] initWithInkType:t.inkType color:opacity < 0 ? t.color : [t.color colorWithAlphaComponent:opacity] width:width < 0 ? t.width : width azimuth:t.azimuth];
  } else if ([item isKindOfClass:PKToolPickerEraserItem.class]) {
    if (width >= 0) item._apxTool = [[PKEraserTool alloc] initWithEraserType:((PKToolPickerEraserItem *)item).eraserTool.eraserType width:width];
  } else if ([item isKindOfClass:PKToolPickerCustomItem.class]) {
    PKToolPickerCustomItem *own = (PKToolPickerCustomItem *)item;
    if (width >= 0) own.width = width;
    if (opacity >= 0) own.color = [own.color colorWithAlphaComponent:opacity];
    [own reloadImage];
  }
  [self _apxSelect:item];
}
- (void)setRulerActive:(BOOL)active {
  if (active == _rulerActive) return;
  _rulerActive = active;
  [_bar _apxFill];
  [self _apxSave];
  [self _apxTell:@selector(toolPickerIsRulerActiveDidChange:)];
}
- (void)setStateAutosaveName:(NSString *)name {
  _stateAutosaveName = [name copy];
  if (name) [self _apxRestore];
}
// What is saved: the tool that is selected, what is set on each, and the ruler. A state that is there already is taken with the name.
// UNDOCUMENTED: under which key; and that the app's own setting of a tool is saved too.
- (NSString *)_apxStateKey { return [@"ApxToolPicker " stringByAppendingString:_stateAutosaveName]; }
- (void)_apxSave {
  if (!_stateAutosaveName) return;
  NSMutableDictionary *tools = [NSMutableDictionary dictionary];
  for (PKToolPickerItem *item in _toolItems) {
    UIColor *color = nil;
    double width = 0, angle = 0;
    if ([item isKindOfClass:PKToolPickerInkingItem.class]) {
      PKInkingTool *t = ((PKToolPickerInkingItem *)item).inkingTool;
      color = t.color, width = t.width, angle = t.azimuth;
    } else if ([item isKindOfClass:PKToolPickerEraserItem.class]) {
      width = ((PKToolPickerEraserItem *)item).eraserTool.width;
    } else if ([item isKindOfClass:PKToolPickerCustomItem.class]) {
      color = ((PKToolPickerCustomItem *)item).color, width = ((PKToolPickerCustomItem *)item).width;
    } else {
      continue;
    }
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [color getRed:&r green:&g blue:&b alpha:&a];
    tools[item.identifier] = @[ @(width), @(angle), @(r), @(g), @(b), @(a) ];
  }
  [NSUserDefaults.standardUserDefaults setObject:@{@"selected" : _selectedToolItem.identifier, @"ruler" : @(_rulerActive), @"tools" : tools} forKey:self._apxStateKey];
}
- (void)_apxRestore {
  NSDictionary *state = [NSUserDefaults.standardUserDefaults dictionaryForKey:self._apxStateKey], *tools = state[@"tools"];
  if (![tools isKindOfClass:NSDictionary.class]) return;
  for (PKToolPickerItem *item in _toolItems) {
    NSArray<NSNumber *> *v = tools[item.identifier];
    if (![v isKindOfClass:NSArray.class] || v.count != 6) continue;
    for (id n in v) if (![n isKindOfClass:NSNumber.class] || !isfinite([n doubleValue])) return;
    UIColor *color = [UIColor colorWithRed:v[2].doubleValue green:v[3].doubleValue blue:v[4].doubleValue alpha:v[5].doubleValue];
    double width = v[0].doubleValue;
    if ([item isKindOfClass:PKToolPickerInkingItem.class]) {
      item._apxTool = [[PKInkingTool alloc] initWithInkType:((PKToolPickerInkingItem *)item).inkingTool.inkType color:color width:width azimuth:v[1].doubleValue];
    } else if ([item isKindOfClass:PKToolPickerEraserItem.class]) {
      item._apxTool = [[PKEraserTool alloc] initWithEraserType:((PKToolPickerEraserItem *)item).eraserTool.eraserType width:width];
    } else if ([item isKindOfClass:PKToolPickerCustomItem.class]) {
      ((PKToolPickerCustomItem *)item).color = color, ((PKToolPickerCustomItem *)item).width = width;
    }
  }
  BOOL ruler = [state[@"ruler"] isKindOfClass:NSNumber.class] && [state[@"ruler"] boolValue];
  PKToolPickerItem *selected = _selectedToolItem;
  for (PKToolPickerItem *item in _toolItems) {
    if ([item.identifier isEqual:state[@"selected"]]) selected = item;
  }
  [self _apxSelect:selected];
  self.rulerActive = ruler;
}
- (void)setOverrideUserInterfaceStyle:(UIUserInterfaceStyle)style { _overrideUserInterfaceStyle = _bar.overrideUserInterfaceStyle = style; }
- (void)setColorUserInterfaceStyle:(UIUserInterfaceStyle)style {
  _colorUserInterfaceStyle = style;
  [_bar _apxFill];
}

// ---- When it is there ----
- (void)setVisible:(BOOL)visible forFirstResponder:(UIResponder *)responder {
  if (!responder) return;
  if (visible) [_responders addObject:responder];
  else [_responders removeObject:responder];
  [self _apxLook];
}
- (UIResponder *)_apxShownFor { return _first; }
// The first one of the first responder's chain that names a picker says which; the first that says whether it is shown decides that.
static PKToolPicker *pickerOf(UIResponder *first, BOOL *shown) {
  PKToolPicker *picker = nil;
  PKToolPickerVisibility v = PKToolPickerVisibilityInherited;
  int steps = 0;
  for (UIResponder *r = first; r && steps++ < 1000; r = r.nextResponder) {
    PKResponderState *s = objc_getAssociatedObject(r, &kState);
    if (!picker) picker = s.activeToolPicker;
    if (v == PKToolPickerVisibilityInherited) v = s.toolPickerVisibility;
  }
  *shown = v == PKToolPickerVisibilityInherited || v == PKToolPickerVisibilityVisible;
  return v == PKToolPickerVisibilityInactive ? nil : picker;
}
- (BOOL)isVisible { return _bar != nil; }
- (void)_apxLook {
  UIResponder *first = nil;
  for (UIResponder *r in _responders.allObjects) {
    if (r.isFirstResponder) first = r;
  }
  BOOL shown = NO;
  UIResponder *now = ApxFirstResponder();
  if (!first && pickerOf(now, &shown) == self && shown) first = now;
  _first = first;
  UIWindow *window = nil;
  for (UIResponder *r = first; r && !window; r = r.nextResponder) {
    if ([r isKindOfClass:UIView.class]) window = [r isKindOfClass:UIWindow.class] ? (UIWindow *)r : ((UIView *)r).window;
  }
  if (!window == !_bar && (!window || _bar.superview == window)) return;
  if (window) {
    CGRect b = window.bounds;
    double h = 92 + window.safeAreaInsets.bottom;
    if (!_bar) _bar = [[_ApxToolBar alloc] initWithPicker:self];
    _bar.frame = CGRectMake(0, b.size.height - h, b.size.width, h);
    _bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    [window addSubview:_bar];
  } else {
    [_bar removeFromSuperview];
    _bar = nil;
  }
  [self _apxTell:@selector(toolPickerVisibilityDidChange:)];
  [self _apxTell:@selector(toolPickerFramesObscuredDidChange:)];
}
- (CGRect)frameObscuredInView:(UIView *)view {
  if (!_bar || view.window != _bar.window) return CGRectNull;
  CGRect r = CGRectIntersection([view convertRect:_bar.bounds fromView:_bar], view.bounds);
  return CGRectIsEmpty(r) ? CGRectNull : r;
}
@end

@implementation PKResponderState
- (void)setActiveToolPicker:(PKToolPicker *)picker {
  _activeToolPicker = picker;
  if (picker) apx_first_responder_watch = changed;
  changed();
}
- (void)setToolPickerVisibility:(PKToolPickerVisibility)visibility {
  _toolPickerVisibility = visibility;
  changed();
}
@end
@implementation UIResponder (PencilKitResponderState)
- (PKResponderState *)pencilKitResponderState {
  PKResponderState *s = objc_getAssociatedObject(self, &kState);
  if (!s) objc_setAssociatedObject(self, &kState, s = [PKResponderState new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return s;
}
@end
