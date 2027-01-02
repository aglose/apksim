// `xcui`: what a UI test in another process sees of this app and does to it. frameworks/System/XCTest/DESIGN.md has the whole.
// Which type a view or element has, and what it says, was observed: ios_app/UITests asked Apple's simulator (iOS 26.1) for snapshot() on
// each of its pages. What those pages do not show is marked UNDOCUMENTED.
#import "UIKitCore_Private.h"
#import "../controls/Controls_Private.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define DEPTH 256
#define LIMIT 20000
#define ROWS 1000  // of a table that are out of sight and asked for all the same

// XCUIElementType values measured by ios_app/UITests/Experiments/OnDevice/Values.m.
enum { Other = 1, Application, Group, Window, Sheet, Alert = 7, Button = 9, Keyboard = 19, Key, NavigationBar = 21, TabBar, Toolbar = 24, Table = 26, CollectionView = 32, Slider,
       PageIndicator, ProgressIndicator, ActivityIndicator, SegmentedControl, Picker, PickerWheel, Switch, Link = 42, Image, SearchField = 45, ScrollView, StaticText = 48,
       TextField, SecureTextField, DatePicker, TextView, Map = 57, WebView, Cell = 75, Stepper = 79 };

@interface UITableView (ApxAway)
- (void)_apxAway:(NSIndexPath *)path with:(void (NS_NOESCAPE ^)(UITableViewCell *cell))block;
@end
@interface UIImage (ApxSymbol)
- (NSString *)_apxSymbolName;
@end
@interface UIPickerView (ApxWheels)
- (NSString *)_apxTitleOf:(NSInteger)row component:(NSInteger)component;
@end
@interface UIView (ApxSwiftUI)
- (BOOL)_apxAccessibilityContains;
@end
@interface ApxWheel : UIScrollView
@property(nonatomic, weak) UIPickerView *picker;
@property(nonatomic) NSInteger component, count, selected;
- (void)turnTo:(NSInteger)row animated:(BOOL)animated byUser:(BOOL)user;
@end

// What a number in a tree stands for, until the next one.
@interface _ApxSeen : NSObject {
 @public
  id element;             // a view, or an accessibility element
  UIView *host;           // the view, or the one that the element is in
  UITableView *table;     // of a row that is out of sight
  NSIndexPath *row;
  int inRow;              // which of what is in the row, in the order of the tree
  NSString *key;          // text to send, "shift" to change case, empty for the keyboard itself
  BOOL system;
}
@end
@implementation _ApxSeen
@end
static NSMutableArray<_ApxSeen *> *gSeen;

typedef struct {
  NSHashTable *seen;
  UITableView *table;  // the row that is made into nodes, when it is out of sight
  NSIndexPath *row;
  UIView *rowView;
  CGPoint rowAt;       // where it would be on the screen
  int inRow;
  UIView *presented;   // the view of the window that has what a controller presents
  BOOL system;
} Walk;

static NSString *identifierOf(id e) { return [e respondsToSelector:@selector(accessibilityIdentifier)] ? [e accessibilityIdentifier] ?: @"" : @""; }
static id<UICoordinateSpace> screen(void) { return UIScreen.mainScreen.coordinateSpace; }

// Flags: 1 enabled, 2 selected, 4 it or something in it is typed into, 8 behind what is presented or modal beside it, 16 the keyboard responder itself.
// 32 isAccessibilityElement: an accessibility audit must distinguish a spoken element from a view exposed only to queries.
// 64 clips children to bounds, 128 belongs to the logical keyboard and has no backing pixels.
// [type, identifier, label, value or null, placeholder or null, x, y, width, height, flags, number, [children]], and of a slider its place, 0 to 1
static NSMutableArray *node(int type, NSString *identifier, NSString *label, id value, NSString *placeholder, CGRect r, BOOL enabled, BOOL selected, BOOL typing, int number,
                            NSArray *children) {
  double at[4] = {r.origin.x, r.origin.y, r.size.width, r.size.height};
  for (int i = 0; i < 4; i++) if (!isfinite(at[i])) at[i] = 0;
  return [@[ @(type), identifier ?: @"", label ?: @"", value ?: NSNull.null, placeholder ?: NSNull.null, @(at[0]), @(at[1]), @(at[2]), @(at[3]),
             @((enabled ? 1 : 0) | (selected ? 2 : 0) | (typing ? 4 : 0)), @(number), children ] mutableCopy];
}
static int number(id e, UIView *host, Walk *w) {
  _ApxSeen *s = [_ApxSeen new];
  s->element = w->row ? nil : e, s->host = w->row ? nil : host, s->table = w->table, s->row = w->row, s->inRow = w->row ? w->inRow++ : 0, s->system = w->system;
  [gSeen addObject:s];
  return (int)gSeen.count - 1;
}
static int typeOfTraits(UIAccessibilityTraits t) {
  if (t & UIAccessibilityTraitSearchField) return SearchField;
  if (t & UIAccessibilityTraitLink) return Link;
  if (t & UIAccessibilityTraitButton) return Button;
  if (t & UIAccessibilityTraitAdjustable) return Slider;
  if (t & UIAccessibilityTraitImage) return Image;
  if (t & (UIAccessibilityTraitStaticText | UIAccessibilityTraitHeader)) return StaticText;
  return Other;
}
static BOOL tappable(UIView *v) {
  for (UIGestureRecognizer *g in v->_gestureRecognizers) if (g.enabled && [g isKindOfClass:UITapGestureRecognizer.class]) return v.userInteractionEnabled;
  return NO;
}
static UIAlertController *alertOf(UIView *v) {
  id next = v.nextResponder;
  return [next isKindOfClass:UIAlertController.class] ? next : nil;
}
static BOOL isClass(UIView *v, const char *name) {
  Class c = NSClassFromString(@(name));
  return c && [v isKindOfClass:c];
}
static int typeOf(UIView *v, BOOL element) {
  static struct { const char *name; int type; } kinds[] = {
      {"UIWindow", Window}, {"UINavigationBar", NavigationBar}, {"UITabBar", TabBar}, {"UIToolbar", Toolbar}, {"UITableView", Table}, {"UICollectionView", CollectionView},
      {"UISearchTextField", SearchField}, {"UITextField", TextField}, {"UITextView", TextView}, {"UISwitch", Switch}, {"UISlider", Slider}, {"UIStepper", Stepper},
      {"UIProgressView", ProgressIndicator}, {"UIActivityIndicatorView", ActivityIndicator}, {"UIPageControl", PageIndicator}, {"UISegmentedControl", SegmentedControl},
      {"UIPickerView", Picker}, {"ApxWheel", PickerWheel}, {"UIDatePicker", DatePicker}, {"UITableViewCell", Cell}, {"UICollectionViewCell", Cell}, {"SwiftUI._ApxCellView", Cell}, {"SwiftUI._ApxButtonView", Button}, {"WKWebView", WebView},
      {"MKMapView", Map}, {"UIScrollView", ScrollView}};
  UIAlertController *alert = alertOf(v);
  if (alert) return alert.preferredStyle == UIAlertControllerStyleAlert ? Alert : Sheet;
  for (size_t i = 0; i < sizeof kinds / sizeof *kinds; i++) {
    if (!isClass(v, kinds[i].name)) continue;
    if (kinds[i].type == ScrollView && isClass(v, "SwiftUI._ApxScrollBox"))
      for (UIView *s in v.subviews) if (isClass(s, "SwiftUI._ApxCellView")) return CollectionView;  // a List
    if (kinds[i].type == TextField && ((UITextField *)v).secureTextEntry) return SecureTextField;
    return kinds[i].type;
  }
  UIAccessibilityTraits t = v.accessibilityTraits;
  if ([v isKindOfClass:UILabel.class]) return t & UIAccessibilityTraitLink ? Link : t & UIAccessibilityTraitButton || tappable(v) ? Button : StaticText;
  if ([v isKindOfClass:UIImageView.class]) return t & UIAccessibilityTraitLink ? Link : t & UIAccessibilityTraitButton ? Button : Image;
  if ([v isKindOfClass:UIButton.class]) return Button;
  return element || t ? typeOfTraits(t) : Other;
}
static NSString *symbolOf(UIView *v) { return [v isKindOfClass:UIImageView.class] ? [((UIImageView *)v).image _apxSymbolName] : nil; }
static BOOL ofSwiftUI(UIView *v) { return v->_superview && [NSStringFromClass(v->_superview.class) hasPrefix:@"SwiftUI."]; }
static NSString *symbolLabel(UIView *v, NSString *label) {  // Apple's has words for its symbols, which are not known here: their names are none
  NSString *name = symbolOf(v);
  return name && ([label isEqualToString:name] || [label isEqualToString:[name stringByReplacingOccurrencesOfString:@"." withString:@" "]]) ? @"" : label;
}
static NSString *words(NSString *a, NSString *b) { return a.length && b.length ? [NSString stringWithFormat:@"%@, %@", a, b] : a.length ? a : b ?: @""; }
static NSString *labelOf(UIView *v, int type) {
  NSString *label = v.accessibilityLabel;
  switch (type) {
    case Alert: case Sheet: return alertOf(v).title ?: @"";
    case TabBar: return label ?: apx_kit_string(@"Tab Bar");
    case SearchField: return label ?: ((UITextField *)v).placeholder ?: @"";
    case TextField: case SecureTextField:  // an empty one gives its placeholder to VoiceOver, and not to a test
      return label && [label isEqualToString:((UITextField *)v).placeholder ?: @""] ? @"" : label ?: @"";
    case Image: return symbolLabel(v, label ?: ((UIImageView *)v).image.accessibilityLabel ?: @"");
    case ProgressIndicator: return label.length ? label : ofSwiftUI(v) ? @"" : apx_kit_string(@"Progress");
    case Cell:
      if (!label && [v isKindOfClass:UICollectionViewListCell.class]) {
        id c = ((UICollectionViewCell *)v).contentConfiguration;
        if ([c isKindOfClass:UIListContentConfiguration.class]) return words([c text] ?: [c attributedText].string, [c secondaryText] ?: [c secondaryAttributedText].string);
      }
      return label ?: @"";
    default: return label ?: @"";
  }
}
static id valueOf(UIView *v, int type) {
  NSString *value = v.accessibilityValue;
  if (value) return value;
  if (type == ActivityIndicator) return ((UIActivityIndicatorView *)v).animating ? @"1" : @"0";
  if (type == Cell && [v isKindOfClass:UITableViewCell.class]) return @"";
  if ([v.superview isKindOfClass:UISegmentedControl.class] && type == Button) return @"";
  return nil;
}
static NSString *nameOf(UIView *v, int type) {
  NSString *identifier = v.accessibilityIdentifier;
  if (identifier.length) return identifier;
  if (type == NavigationBar) return ((UINavigationBar *)v).topItem.title ?: @"";
  if ([v.superview isKindOfClass:UIStepper.class] && type == Button) {
    NSString *all = v.superview.accessibilityIdentifier;
    return all.length ? [NSString stringWithFormat:@"%@-%@", all, v.accessibilityLabel] : v.accessibilityLabel;
  }
  return symbolOf(v) ?: @"";
}
static BOOL isSelected(UIView *v, UIAccessibilityTraits t) {
  if (t & UIAccessibilityTraitSelected) return YES;
  return [v isKindOfClass:UITableViewCell.class] ? ((UITableViewCell *)v).selected : [v isKindOfClass:UICollectionViewCell.class] && ((UICollectionViewCell *)v).selected;
}
static BOOL takesText(UIResponder *r) {
  if ([r isKindOfClass:UITextView.class] && !((UITextView *)r).editable) return NO;
  if ([r isKindOfClass:UITextField.class] && !((UITextField *)r).enabled) return NO;
  return [r conformsToProtocol:@protocol(UIKeyInput)];
}
static BOOL isTyping(UIView *v) {
  UIResponder *r = ApxFirstResponder();
  if (!r || !([r isKindOfClass:UIView.class] ? [(UIView *)r isDescendantOfView:v] : [v.nextResponder isEqual:r])) return NO;
  return takesText(r);
}
static CGRect placeOf(UIView *v, Walk *w) {
  if (!w->rowView) return UIAccessibilityConvertFrameToScreenCoordinates(v.bounds, v);
  CGRect r = [v convertRect:v.bounds toView:w->rowView];
  return CGRectOffset(r, w->rowAt.x, w->rowAt.y);
}

static void walkElement(id e, UIView *host, int depth, Walk *w, NSMutableArray *out);
static void walk(UIView *v, int depth, Walk *w, NSMutableArray *out);

// A row out of sight is in the tree with what its cell says, as on a phone: the data source makes a cell for it.
static void walkTable(UITableView *t, int depth, Walk *w, NSMutableArray *out) {
  NSMutableArray<UIView *> *shown = [NSMutableArray array];
  for (UIView *v in t.subviews) if (![v isKindOfClass:UITableViewCell.class]) [shown addObject:v];
  // What is not a row is among them where it stands. Headers and the like of the sections that are away are not there: UNDOCUMENTED.
  [shown sortWithOptions:NSSortStable usingComparator:^(UIView *a, UIView *b) { return [@(a.frame.origin.y) compare:@(b.frame.origin.y)]; }];
  NSUInteger next = 0, away = 0;
  for (NSInteger s = 0; s < t.numberOfSections && !w->row; s++) {
    for (NSInteger r = 0; r < [t numberOfRowsInSection:s]; r++) {
      NSIndexPath *path = [NSIndexPath indexPathForRow:r inSection:s];
      CGRect at = [t rectForRowAtIndexPath:path];
      while (next < shown.count && shown[next].frame.origin.y < at.origin.y + 0.5) walk(shown[next++], depth, w, out);
      UIView *cell = [t cellForRowAtIndexPath:path];
      if (cell.superview) { walk(cell, depth, w, out); continue; }
      if (++away > ROWS) continue;
      CGPoint corner = [t convertPoint:at.origin toCoordinateSpace:screen()];
      [t _apxAway:path with:^(UITableViewCell *c) {
        // One cell can stand for several rows, so what was seen of it does not count.
        NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality];
        Walk mine = {.seen = seen, .table = t, .row = path, .rowView = c, .rowAt = corner, .system = w->system};
        walk(c, depth, &mine, out);
      }];
    }
  }
  while (next < shown.count) walk(shown[next++], depth, w, out);
  if (away > ROWS) {
    static BOOL said;
    if (!said) apx_log([NSString stringWithFormat:@"xcui: a table has %lu rows out of sight, and only the first %d of them are in what UI tests see", (unsigned long)away, ROWS].UTF8String);
    said = YES;
  }
}
// ---- SwiftUI ----
// Its modifiers and rows are views here, which Apple's tree does not have: what they say belongs to the element inside.
enum { Type, Identifier, Label, Value, Hint, X, Y, Width, Height, Flags, Number, Children, Position };
static BOOL isPlain(NSArray *n) { return [n[Type] intValue] == Other && ![n[Identifier] length] && ![n[Label] length] && n[Value] == NSNull.null; }
static void named(NSArray *nodes, NSString *identifier) {  // each element of these that has no name of its own
  for (NSMutableArray *n in nodes) {
    if (isPlain(n) && [n[Children] count]) named(n[Children], identifier);
    else if (![n[Identifier] length]) n[Identifier] = identifier;
  }
}
static void spoken(NSArray *nodes, NSMutableArray<NSString *> *words, NSMutableArray *images) {
  for (NSArray *n in nodes) {
    if ([n[Type] intValue] == Image) [images addObject:n];
    if ([n[Label] length]) [words addObject:n[Label]];
    else spoken(n[Children], words, images);
  }
}
static void content(NSArray *nodes, NSMutableArray *into) {
  for (NSMutableArray *n in nodes) {
    if (isPlain(n)) content(n[Children], into);
    else [into addObject:n];
  }
}
static NSMutableArray *onlyOne(NSArray *nodes) {  // the one element in these
  while (nodes.count == 1 && isPlain(nodes[0])) nodes = nodes[0][Children];
  return nodes.count == 1 ? nodes[0] : nil;
}
static NSMutableArray *firstOf(NSArray *nodes, int type) {
  for (NSMutableArray *n in nodes) {
    NSMutableArray *found = [n[Type] intValue] == type ? n : firstOf(n[Children], type);
    if (found) return found;
  }
  return nil;
}
static void setFlag(NSMutableArray *n, int flag, BOOL on) { n[Flags] = @(on ? [n[Flags] intValue] | flag : [n[Flags] intValue] & ~flag); }
// NO: it is as any other view.
static BOOL walkSwift(UIView *v, int depth, Walk *w, NSMutableArray *out) {
  BOOL says = isClass(v, "SwiftUI._ApxSaysView"), row = !says && isClass(v, "SwiftUI._ApxControlRowView"), button = !says && !row && isClass(v, "SwiftUI._ApxButtonView");
  if (!says && !row && !button) return NO;
  BOOL element = v.isAccessibilityElement;
  NSArray *given = ApxAccessibilityElementsOf(v);
  if (given || (says && !element && [v respondsToSelector:@selector(_apxAccessibilityContains)] && [(id)v _apxAccessibilityContains])) return NO;
  int n = number(v, v, w);
  NSMutableArray *inside = [NSMutableArray array];
  for (UIView *s in v.subviews) walk(s, depth + 1, w, inside);
  UIAccessibilityTraits t = v.accessibilityTraits;
  NSString *label = v.accessibilityLabel, *identifier = v.accessibilityIdentifier ?: @"";
  id value = v.accessibilityValue;
  NSMutableArray *me = node(Other, identifier, label, value, nil, placeOf(v, w), !(t & UIAccessibilityTraitNotEnabled), (t & UIAccessibilityTraitSelected) != 0, isTyping(v), n, inside);
  if (element) setFlag(me, 32, YES);
  if (v.clipsToBounds) setFlag(me, 64, YES);
  if (button) {
    NSMutableArray *words = [NSMutableArray array], *images = [NSMutableArray array];
    spoken(inside, words, images);
    me[Type] = @(Button);
    if (!label) me[Label] = [words componentsJoinedByString:@", "];
    if (!identifier.length && !words.count && images.count == 1) me[Identifier] = images[0][Identifier];  // of a picture alone: its name
    NSMutableArray *parts = [NSMutableArray array];
    content(inside, parts);
    me[Children] = parts.count > 1 ? parts : @[];  // observed: a text or picture alone is the button, and several are in it
    setFlag(me, 1, ((UIControl *)v).enabled && !(t & UIAccessibilityTraitNotEnabled));
  } else if (row) {
    NSMutableArray *toggle = firstOf(inside, Switch), *slider = firstOf(inside, Slider), *menu = firstOf(inside, Button);
    if (toggle) me[Type] = @(Switch), me[Value] = toggle[Value], setFlag(me, 1, [toggle[Flags] intValue] & 1);
    else if (slider) {
      if (![slider[Label] length]) slider[Label] = label ?: @"";
      [out addObject:slider];
      return YES;
    } else {
      if (menu && label.length) {
        NSArray *text = node(StaticText, @"", menu[Label], nil, nil, CGRectMake([menu[X] doubleValue], [menu[Y] doubleValue], [menu[Width] doubleValue], [menu[Height] doubleValue]), YES, NO, NO, [menu[Number] intValue], @[]);
        menu[Label] = [menu[Label] length] ? [NSString stringWithFormat:@"%@, %@", label, menu[Label]] : label;
        menu[Children] = @[ text ];
      }
      if (identifier.length) named(inside, identifier);
      [out addObjectsFromArray:inside];
      return YES;
    }
  } else if (!element) {
    if (identifier.length) named(inside, identifier);
    [out addObjectsFromArray:inside];
    return YES;
  } else {
    NSMutableArray *one = onlyOne(inside);
    if (one && [one[Type] intValue] != Cell) {
      if (identifier.length) one[Identifier] = identifier;
      if (label.length) one[Label] = label;
      if (value) one[Value] = value;
      int type = typeOfTraits(t);
      if (type != Other && ([one[Type] intValue] == StaticText || [one[Type] intValue] == Image || [one[Type] intValue] == Other)) one[Type] = @(type);
      if (t & UIAccessibilityTraitSelected) setFlag(one, 2, YES);
      if (t & UIAccessibilityTraitNotEnabled) setFlag(one, 1, NO);
      setFlag(one, 32, YES);  // carries the enclosing accessibility element's attributes
      [out addObject:one];
      return YES;
    }
    int type = typeOfTraits(t);
    me[Type] = @(type == Other && label.length ? StaticText : type);
  }
  [out addObject:me];
  return YES;
}
// The rows of a List in the order that they stand in, each a cell, as are the headers and footers. Its stepper is named after the text beside it.
static void dressList(NSMutableArray *rows) {
  [rows sortWithOptions:NSSortStable usingComparator:^(NSArray *a, NSArray *b) { return [a[Y] compare:b[Y]]; }];
  for (NSMutableArray *n in rows) if (isPlain(n) && [n[Children] count]) n[Type] = @(Cell);
}
static void nameStepper(NSArray *nodes) {
  NSString *text = nil;
  for (NSMutableArray *n in nodes) {
    if ([n[Type] intValue] == StaticText) text = n[Label];
    if ([n[Type] intValue] != Stepper || [n[Label] length] || !text.length) continue;
    if (!isClass(gSeen[[n[Number] intValue]]->element, "SwiftUI._ApxStepper")) continue;
    id value = n[Value];
    n[Label] = text;
    for (NSMutableArray *half in n[Children]) half[Value] = value, half[Label] = [NSString stringWithFormat:@"%@, %@", text, half[Label]];
  }
}

static BOOL isSilent(UIView *v) { return !ApxViewShows(v) || v.accessibilityElementsHidden; }
static BOOL inside(UIView *v, Class c) {
  for (UIView *s = v->_superview; s; s = s->_superview) if ([s isKindOfClass:c]) return YES;
  return NO;
}
static void walk(UIView *v, int depth, Walk *w, NSMutableArray *out) {
  if (isSilent(v) || depth > DEPTH || gSeen.count >= LIMIT || [w->seen containsObject:v]) return;
  [w->seen addObject:v];
  if (walkSwift(v, depth, w, out)) return;
  BOOL element = v.isAccessibilityElement;
  int type = typeOf(v, element);
  NSString *label = labelOf(v, type), *identifier = nameOf(v, type);
  if ([v isKindOfClass:UILabel.class] && !((UILabel *)v).text.length && !label.length && !identifier.length) return;
  if (type == Image && !label.length && !identifier.length && v.bounds.size.height < 1) return;  // the line below or above a bar
  UIAccessibilityTraits t = v.accessibilityTraits;
  // The half of a stepper at its limit is enabled for Apple's.
  BOOL off = [v->_superview isKindOfClass:UIStepper.class] ? !((UIStepper *)v->_superview).enabled : t & UIAccessibilityTraitNotEnabled || ([v isKindOfClass:UIControl.class] && !((UIControl *)v).enabled);
  id value = valueOf(v, type);
  NSString *hint = [v isKindOfClass:UITextField.class] ? ((UITextField *)v).placeholder ?: @"" : nil;
  int n = number(v, v, w);
  NSMutableArray *children = [NSMutableArray array];
  NSArray *given = ApxAccessibilityElementsOf(v);
  switch (type) {
    case Table: walkTable((UITableView *)v, depth + 1, w, children); break;
    case Slider: case ProgressIndicator: case ActivityIndicator: case PageIndicator: case PickerWheel: case TextView: case Map: case WebView: break;
    case SegmentedControl: case Stepper:  // the segments and halves, and not what they are drawn with
      for (UIView *s in v.subviews) if (s.isAccessibilityElement) walk(s, depth + 1, w, children);
      break;
    case TextField: case SecureTextField: case SearchField:
      for (UIView *s in v.subviews) if ([s isKindOfClass:UIButton.class] || (type == SearchField && [s isKindOfClass:UIImageView.class])) walk(s, depth + 1, w, children);
      break;
    case Button:
      // The title and picture of a button are elements in it. Those of a bar and of an alert are not.
      if ([v isKindOfClass:UIButton.class] ? !inside(v, UINavigationBar.class) : isClass(v, "UITabBarButton") || !element) {
        for (UIView *s in v.subviews)
          if (![s isKindOfClass:UILabel.class] || ![v.superview isKindOfClass:UITabBar.class]) walk(s, depth + 1, w, children);
      }
      break;
    default:
      if ([v isKindOfClass:UISwitch.class]) break;
      if (given) {
        for (id e in given) walkElement(e, v, depth + 1, w, children);
      } else if (!element || type == Switch || type == Cell || type == Alert || type == Sheet || [v isKindOfClass:UIScrollView.class] ||
                 [v respondsToSelector:NSSelectorFromString(@"_apxAccessibilityPriority")]) {  // one of SwiftUI, whose parts stay in what combines them
        // Beside a modal view, or what a controller presents, the others are behind it.
        UIView *front = nil;
        for (UIView *s in v.subviews) if ((s.accessibilityViewIsModal || s == w->presented) && !isSilent(s)) front = s;
        for (UIView *s in v.subviews) {
          NSUInteger had = children.count;
          walk(s, depth + 1, w, children);
          if (front && s != front) for (; had < children.count; had++) setFlag(children[had], 8, YES);
        }
      }
  }
  if (type == CollectionView && isClass(v, "SwiftUI._ApxScrollBox")) dressList(children);
  if (type == NavigationBar) {  // the way back, the title, and the buttons at the end, and not the views that hold them
    NSMutableArray *parts = [NSMutableArray array];
    content(children, parts);
    children = parts;
    BOOL rtl = apx_right_to_left(v);
    [children sortWithOptions:NSSortStable usingComparator:^(NSArray *a, NSArray *b) { return rtl ? [b[X] compare:a[X]] : [a[X] compare:b[X]]; }];
  }
  nameStepper(children);
  NSMutableArray *me = node(type, identifier, label, value, hint, placeOf(v, w), !off, isSelected(v, t), isTyping(v), n, children);
  if (element) setFlag(me, 32, YES);
  if (v.clipsToBounds) setFlag(me, 64, YES);
  if (v == ApxFirstResponder() && takesText(v)) setFlag(me, 16, YES);
  if ([v isKindOfClass:UISlider.class]) {
    UISlider *s = (UISlider *)v;
    double span = s.maximumValue - s.minimumValue;
    [me addObject:@(span > 0 ? (s.value - s.minimumValue) / span : 0)];
  }
  if (type == ProgressIndicator && ofSwiftUI(v)) {  // there are two, one in the other
    NSMutableArray *inner = [me mutableCopy];
    inner[Identifier] = @"";  // UNDOCUMENTED
    me[Children] = @[ inner ];
  }
  [out addObject:me];
}
static void walkElement(id e, UIView *host, int depth, Walk *w, NSMutableArray *out) {
  if ([e isKindOfClass:UIView.class]) return walk(e, depth, w, out);
  if (!e || depth > DEPTH || gSeen.count >= LIMIT || [w->seen containsObject:e] || [e accessibilityElementsHidden]) return;
  [w->seen addObject:e];
  UIAccessibilityTraits t = [e accessibilityTraits];
  int n = number(e, host, w);
  NSMutableArray *children = [NSMutableArray array];
  for (id c in ApxAccessibilityElementsOf(e)) walkElement(c, host, depth + 1, w, children);
  CGRect r = [e accessibilityFrame];
  if (w->rowView) r = CGRectOffset(r, w->rowAt.x, w->rowAt.y);
  BOOL element = [e isAccessibilityElement];
  // Some cross-platform editors expose a separate accessibility element for each field and share
  // a single input view. UNDOCUMENTED: the observed text-view pair stays set when focus moves,
  // while 0x200000 follows the insertion point. Require the pair and a live editor for focus.
  int type = element || t ? typeOfTraits(t) : Other;
  const UIAccessibilityTraits textView = 0x800000040000ULL;
  BOOL editor = type == Other && (t & textView) == textView;
  BOOL focused = editor && (t & 0x200000) && !(t & UIAccessibilityTraitNotEnabled) && takesText(ApxFirstResponder());
  NSMutableArray *me = node(editor ? TextView : type, identifierOf(e), [e accessibilityLabel], [e accessibilityValue], nil, r,
                            !(t & UIAccessibilityTraitNotEnabled), (t & UIAccessibilityTraitSelected) != 0, focused, n, children);
  if (focused) setFlag(me, 16, YES);
  if (element) setFlag(me, 32, YES);
  [out addObject:me];
}

// The system's keys have no picture here. KeyboardProbe (iOS 26.1) observed the types, identifiers and
// labels of the letters, space, delete, shift and Return. Frames, other layouts and Shift selection are UNDOCUMENTED.
// Manual Shift lasts until the next input (including typeText), dismissal or change of responder.
static NSUInteger shiftRevision = NSNotFound, keysRevision;
static BOOL manualShift;
static NSArray *keyNodes;  // same frames for coordinate taps as in the last tree
static BOOL shifted(id<UIKeyInput> first) {
  if (shiftRevision == apx_keyboard_revision()) return manualShift;
  if (![first respondsToSelector:@selector(autocapitalizationType)] ||
      ([first respondsToSelector:@selector(isSecureTextEntry)] && first.secureTextEntry)) return NO;
  UITextAutocapitalizationType mode = first.autocapitalizationType;
  if (mode == UITextAutocapitalizationTypeNone ||
      ([first respondsToSelector:@selector(keyboardType)] && first.keyboardType == UIKeyboardTypeNamePhonePad)) return NO;
  if (mode == UITextAutocapitalizationTypeAllCharacters) return YES;
  if (![first conformsToProtocol:@protocol(UITextInput)]) return !first.hasText;
  // Approximate word and sentence starts from the text immediately before the insertion point.
  id<UITextInput> input = (id)first;
  UITextPosition *end = input.selectedTextRange.start;
  if (!end) return !first.hasText;
  UITextPosition *start = [input positionFromPosition:end offset:-16] ?: input.beginningOfDocument;
  UITextRange *range = [input textRangeFromPosition:start toPosition:end];
  NSString *before = range ? [input textInRange:range] : nil;
  NSUInteger n = before.length;
  if (!n) return YES;
  NSCharacterSet *spaces = NSCharacterSet.whitespaceAndNewlineCharacterSet;
  if (![spaces characterIsMember:[before characterAtIndex:n - 1]]) return NO;
  if (mode == UITextAutocapitalizationTypeWords) return YES;
  while (n && [spaces characterIsMember:[before characterAtIndex:n - 1]]) {
    if ([before characterAtIndex:--n] == '\n') return YES;
  }
  if (!n) return YES;
  unichar last = [before characterAtIndex:n - 1];
  return last == '.' || last == '!' || last == '?';
}
static BOOL returnEnabled(id<UIKeyInput> first) {
  return ![first respondsToSelector:@selector(enablesReturnKeyAutomatically)] || !first.enablesReturnKeyAutomatically || first.hasText;
}
static NSArray *keyboard(void) {
  CGFloat height = apx_keyboard_keys_height();
  UIResponder<UIKeyInput> *first = (id)ApxFirstResponder();
  if (height <= 0 || !takesText(first)) return nil;
  CGSize all = UIScreen.mainScreen.bounds.size;
  CGRect r = CGRectMake(0, all.height - height, all.width, height);
  UIKeyboardType layout = [first respondsToSelector:@selector(keyboardType)] ? first.keyboardType : UIKeyboardTypeDefault;
  Walk none = {0};
  int whole = number(first, nil, &none);
  gSeen[whole]->key = @"";
  keysRevision = apx_keyboard_revision();
  NSMutableArray *keys = [NSMutableArray array];
  CGFloat unit = all.width / 10, row = height * 0.19;
  void (^add)(int, NSString *, NSString *, NSString *, CGFloat, int, CGFloat, BOOL, BOOL) =
      ^(int type, NSString *identifier, NSString *label, NSString *text, CGFloat x, int y, CGFloat width, BOOL enabled, BOOL selected) {
    Walk w = {0};
    int n = number(first, nil, &w);
    gSeen[n]->key = text;
    CGRect frame = CGRectMake(x * unit, r.origin.y + height * 0.12 + y * row, width * unit, row);
    [keys addObject:node(type, identifier, label, nil, nil, frame, enabled, selected, NO, n, @[])];
  };
  BOOL pad = layout == UIKeyboardTypeNumberPad || layout == UIKeyboardTypeASCIICapableNumberPad ||
             layout == UIKeyboardTypeDecimalPad || layout == UIKeyboardTypePhonePad;
  if (pad) {
    for (int i = 0; i < 10; i++) {
      NSString *digit = [@((i + 1) % 10) stringValue];
      add(Key, @"", digit, digit, i == 9 ? 10.0 / 3 : (i % 3) * 10.0 / 3, i / 3, 10.0 / 3, YES, NO);
    }
    if (layout == UIKeyboardTypeDecimalPad) add(Key, @"", @".", @".", 0, 3, 10.0 / 3, YES, NO);
    add(Key, @"delete", @"delete", @"\b", 20.0 / 3, 3, 10.0 / 3, YES, NO);
  } else {
    if (layout != UIKeyboardTypeNumbersAndPunctuation) {
      BOOL upper = shifted(first);
      NSArray<NSString *> *rows = @[@"qwertyuiop", @"asdfghjkl", @"zxcvbnm"];
      for (int y = 0; y < 3; y++) {
        NSString *letters = upper ? rows[y].uppercaseString : rows[y];
        if (y == 2) add(Button, @"shift", @"shift", @"shift", 0, 2, 1.5, YES, upper);
        for (NSUInteger i = 0; i < letters.length; i++) {
          NSString *letter = [letters substringWithRange:NSMakeRange(i, 1)];
          add(Key, @"", letter, letter, (10 - letters.length) * 0.5 + i, y, 1, YES, NO);
        }
      }
    }
    add(Key, @"delete", @"delete", @"\b", 8.5, 2, 1.5, YES, NO);
    if (layout != UIKeyboardTypeURL) add(Key, @"space", @" ", @" ", 2.5, 3, 5, YES, NO);
    static NSString *const names[] = {@"Return", @"Go", @"Google", @"Join", @"Next", @"Route", @"Search", @"Send", @"Yahoo", @"Done", @"Emergency call", @"Continue"};
    NSInteger kind = [first respondsToSelector:@selector(returnKeyType)] ? first.returnKeyType : UIReturnKeyDefault;
    NSString *name = names[kind < 0 || kind > 11 ? 0 : kind];  // UNDOCUMENTED but for the first
    add(Button, name, name.lowercaseString, @"\n", 7.5, 3, 2.5, returnEnabled(first), NO);
  }
  keyNodes = keys;
  for (NSMutableArray *key in keys) setFlag(key, 128, YES);
  NSMutableArray *keyboard = node(Keyboard, @"", @"", nil, nil, r, YES, NO, NO, whole, keys);
  setFlag(keyboard, 128, YES);
  NSMutableArray *window = node(Window, @"", @"", nil, nil, UIScreen.mainScreen.bounds, YES, NO, NO, whole, @[ keyboard ]);
  setFlag(window, 128, YES);
  return window;
}
static BOOL keyIsCurrent(_ApxSeen *s) {
  UIResponder *first = ApxFirstResponder();
  return s->element == first && takesText(first) && apx_keyboard_keys_height() && keysRevision == apx_keyboard_revision();
}
static BOOL disabledReturn(_ApxSeen *s) {
  return [s->key isEqual:@"\n"] && !returnEnabled(s->element);
}
static const char disabledKey[] = "error: the Return key is disabled";
static char *tapKey(int n) {
  _ApxSeen *s = n >= 0 && n < (int)gSeen.count ? gSeen[n] : nil;
  if (!s || !s->key.length || !keyIsCurrent(s)) return strdup("error: the key is no longer available");
  if (disabledReturn(s)) return strdup(disabledKey);
  if ([s->key isEqual:@"shift"]) {
    manualShift = !shifted(s->element);
    shiftRevision = apx_keyboard_revision();
    keysRevision = NSNotFound;  // old letter keys no longer describe this layout
  } else if (!apx_type_text(s->element, s->key)) return strdup("error: the focused responder takes no text");
  return strdup("ok");
}
static char *tree(BOOL system) {
  keyNodes = nil;
  gSeen = [NSMutableArray array];
  NSMutableArray *windows = [NSMutableArray array];
  Walk w = {.system = system, .seen = [[NSHashTable alloc] initWithOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality capacity:256]};
  Walk none = {.system = system};
  int app = number(nil, nil, &none);
  for (UIWindow *window in [ApxWindows copy]) {
    if ([window _apxIsSystem] != system || !ApxViewShows(window)) continue;
    UIViewController *c = apx_vc_top(window);
    w.presented = c.presentingViewController ? c.viewIfLoaded : nil;
    while (w.presented && w.presented.superview != window) w.presented = w.presented.superview;
    walk(window, 1, &w, windows);
  }
  NSArray *keys = system ? nil : keyboard();
  if (keys) [windows addObject:keys];
  NSDictionary *info = NSBundle.mainBundle.infoDictionary;
  NSString *name = system ? @" " : info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: @"";
  NSArray *all = node(Application, @"", name, nil, nil, UIScreen.mainScreen.bounds, YES, NO, !system && takesText(ApxFirstResponder()), app, windows);
  NSData *json = [NSJSONSerialization dataWithJSONObject:all options:0 error:NULL];
  if (!json) return strdup("error: the tree does not fit into JSON");
  char *text = malloc(json.length + 1);
  memcpy(text, json.bytes, json.length);
  text[json.length] = 0;
  return text;
}

// ---- Where to touch ----
typedef enum { Clear, Away, Covered, UnderKeys, Gone } Place;
static BOOL within(UIView *hit, UIView *v) { return [hit isDescendantOfView:v] || [v isDescendantOfView:hit]; }
// The middle of what is to be seen of it, and whether a touch there reaches it.
static Place place(UIView *host, CGRect r, BOOL system, CGPoint *at) {
  CGRect part = CGRectIntersection([host convertRect:r toCoordinateSpace:screen()], UIScreen.mainScreen.bounds);
  for (UIView *v = host; v && !CGRectIsNull(part); v = v->_superview)
    if (v.clipsToBounds) part = CGRectIntersection(part, [v convertRect:v.bounds toCoordinateSpace:screen()]);
  if (CGRectIsNull(part) || part.size.width <= 0 || part.size.height <= 0) return Away;
  *at = CGPointMake(CGRectGetMidX(part), CGRectGetMidY(part));
  if (!system && at->y >= UIScreen.mainScreen.bounds.size.height - apx_keyboard_keys_height()) return UnderKeys;
  for (UIWindow *w in ApxWindows.reverseObjectEnumerator) {
    if ([w _apxIsSystem] && !system) continue;  // an alert of the system does not make the app's elements less hittable
    UIView *hit = [w hitTest:ApxFromScreen(*at, w) withEvent:nil];
    if (hit) return within(hit, host) ? Clear : Covered;
  }
  return Covered;
}
static Place find(_ApxSeen *s, BOOL reveal, CGPoint *at) {
  UIView *host = s->host;
  id e = s->element;
  if (s->table) {
    if (!reveal) return Away;
    if (!s->table.window || s->row.section >= s->table.numberOfSections || s->row.row >= [s->table numberOfRowsInSection:s->row.section]) return Gone;
    ApxReveal(s->table, [s->table rectForRowAtIndexPath:s->row]);
    [s->table layoutIfNeeded];
    UITableViewCell *cell = [s->table cellForRowAtIndexPath:s->row];
    if (!cell) return Gone;
    // The same one of what is in it, as the row was made into nodes before.
    NSMutableArray<_ApxSeen *> *all = gSeen;
    gSeen = [NSMutableArray array];
    Walk w = {.seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality], .system = s->system};
    walk(cell, 0, &w, [NSMutableArray array]);
    _ApxSeen *now = s->inRow < (int)gSeen.count ? gSeen[s->inRow] : nil;
    gSeen = all;
    if (!now) return Gone;
    host = now->host, e = now->element;
  }
  if (!host.window) return Gone;
  BOOL view = e == host;
  if (reveal) [host.window layoutIfNeeded];
  CGRect r = view ? host.bounds : [host convertRect:[e accessibilityFrame] fromCoordinateSpace:screen()];
  Place p = place(host, r, s->system, at);
  if (p != Clear && reveal && ApxReveal(host, r)) {
    [host.window layoutIfNeeded];
    r = view ? host.bounds : [host convertRect:[e accessibilityFrame] fromCoordinateSpace:screen()];
    p = place(host, r, s->system, at);
  }
  if (p == Away || p == Gone) return p;
  // One that names another place to be tapped, as the row of a switch does, is tapped there.
  CGRect f = [e accessibilityFrame];
  CGPoint own = [e accessibilityActivationPoint];
  if ((fabs(own.x - CGRectGetMidX(f)) > 1 || fabs(own.y - CGRectGetMidY(f)) > 1) && CGRectContainsPoint(UIScreen.mainScreen.bounds, own)) *at = own;
  return p;
}

// ---- Commands ----
static char *said(NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *s = [[NSString alloc] initWithFormat:format arguments:args];
  va_end(args);
  return strdup(s.UTF8String);
}
static NSString *const orientations[] = {@"unknown", @"portrait", @"portraitUpsideDown", @"landscapeLeft", @"landscapeRight"};  // UIDeviceOrientation
static UIInterfaceOrientation interfaceOf(int device) {  // the names of the two ways are each other's
  return device == 3 ? UIInterfaceOrientationLandscapeRight : device == 4 ? UIInterfaceOrientationLandscapeLeft : (UIInterfaceOrientation)device;
}
static char *orientation(int argc, char **argv) {
  if (argc < 3) {
    UIInterfaceOrientation now = ApxDeviceTurned ?: ApxOrientation;
    for (int i = 1; i < 5; i++) if (interfaceOf(i) == now) return strdup(orientations[i].UTF8String);
    return strdup("unknown");
  }
  for (int i = 1; i < 5; i++) {
    if (strcmp(argv[2], orientations[i].UTF8String)) continue;
    UIInterfaceOrientation to = interfaceOf(i);
    if (ApxOrientationAllowed(to)) ApxScreenRotate(to);
    else {
      ApxDeviceHeld(to);
      [NSNotificationCenter.defaultCenter postNotificationName:UIDeviceOrientationDidChangeNotification object:UIDevice.currentDevice];
    }
    return strdup("ok");
  }
  return strdup("error: xcui orientation [portrait|portraitUpsideDown|landscapeLeft|landscapeRight]");
}
// A test types as keys do: a character at a time, each into what has the focus then.
static char *type(const char *escaped) {
  NSString *text = [@(escaped) stringByRemovingPercentEncoding];
  __block char *wrong = NULL;
  [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences
                        usingBlock:^(NSString *one, NSRange range, NSRange around, BOOL *stop) {
    UIResponder *r = ApxFirstResponder();
    unichar c = [one characterAtIndex:0];
    const char *key = c == '\n' || c == '\r' || c == 3 ? "ENTER" : c == 8 || c == 0x7f ? "DEL" : c == '\t' ? "TAB" : c == 0x1b ? "ESCAPE" : c == 0xf700 ? "UP" : c == 0xf701 ? "DOWN"
                      : c == 0xf702 ? "LEFT" : c == 0xf703 ? "RIGHT" : NULL;
    if (!takesText(r)) wrong = said(@"error: nothing has the keyboard focus at character %lu", (unsigned long)range.location);
    else if (c >= 0xf704 && c <= 0xf8ff) wrong = said(@"error: no key %04x", c);
    else if (key ? ApxKeyPress(key, 0) < 0 : !apx_type_text(r, one)) wrong = said(@"error: what has the focus takes no text at character %lu", (unsigned long)range.location);
    *stop = wrong != NULL;
  }];
  return wrong ?: strdup("ok");
}
static char *turn(int n, NSString *value) {
  if (n < 0 || n >= (int)gSeen.count || !gSeen[n]->host || !isClass(gSeen[n]->host, "ApxWheel")) return strdup("error: that is no wheel of a picker");
  ApxWheel *w = (ApxWheel *)gSeen[n]->host;
  for (NSInteger row = 0; row < w.count; row++) {
    if (![[w.picker _apxTitleOf:row component:w.component] isEqualToString:value]) continue;
    [w turnTo:row animated:YES byUser:YES];
    return strdup("ok");
  }
  return said(@"error: no row of the wheel says %@", value);
}
char *ApxXCUICommand(const char *raw, int argc, char **argv) {
  static const char usage[] = "error: xcui tree|system|state|hittable N|hit N|key N|at X Y|wheel N VALUE|screen|scale|tap X Y [TAPS] [FINGERS] [MS]|drag X1 Y1 X2 Y2 PRESS MS HOLD|twist X Y RADIANS MS|type TEXT|orientation [NAME]";
  if (argc < 2) return strdup(usage);
  const char *c = argv[1];
#define IS(name) (!strcmp(c, name))
  double a[8] = {0};
  for (int i = 2; i < argc && i < 10; i++) a[i - 2] = atof(argv[i]);
  if (IS("tree") || IS("system")) return tree(c[0] == 's');
  if (IS("state")) return said(@"%s %@", ApxAppState() == UIApplicationStateBackground ? "background" : "foreground", NSBundle.mainBundle.bundleIdentifier);
  if (IS("screen")) return said(@"%f %f", UIScreen.mainScreen.bounds.size.width, UIScreen.mainScreen.bounds.size.height);
  if (IS("scale")) return said(@"%f", UIScreen.mainScreen.scale);
  if (IS("at") && argc == 4) {
    if (!CGRectContainsPoint(UIScreen.mainScreen.bounds, CGPointMake(a[0], a[1]))) return strdup("error: it is not on the screen");
    if (a[1] < UIScreen.mainScreen.bounds.size.height - apx_keyboard_keys_height()) return strdup("ok");
    for (NSArray *k in keyNodes) {
      CGRect frame = CGRectMake([k[X] doubleValue], [k[Y] doubleValue], [k[Width] doubleValue], [k[Height] doubleValue]);
      if (CGRectContainsPoint(frame, CGPointMake(a[0], a[1]))) return said(@"key %@", k[Number]);
    }
    return strdup("keys");
  }
  if (IS("key") && argc == 3) return tapKey(atoi(argv[2]));
  if (IS("wheel") && argc == 4) return turn(atoi(argv[2]), [@(argv[3]) stringByRemovingPercentEncoding]);
  if (IS("orientation")) return orientation(argc, argv);
  if (IS("type") && argc > 2) return type(argv[2]);
  if ((IS("hittable") || IS("hit")) && argc == 3) {
    int n = atoi(argv[2]);
    if (n < 0 || n >= (int)gSeen.count) return strdup("error: no such element in the last tree");
    _ApxSeen *s = gSeen[n];
    CGRect all = UIScreen.mainScreen.bounds;
    if (s->key) {
      if (!keyIsCurrent(s)) return strdup(IS("hittable") ? "no" : "gone");
      if (disabledReturn(s)) return strdup(IS("hittable") ? "no" : disabledKey);
      return IS("hittable") ? strdup("yes") : s->key.length ? said(@"key %d", n) : strdup("keys");
    }
    if (!s->element && !s->table) return IS("hittable") ? strdup("yes") : said(@"%f %f", CGRectGetMidX(all), CGRectGetMidY(all));  // the application
    CGPoint at = CGPointZero;
    Place p = find(s, IS("hit"), &at);
    if (IS("hittable")) return strdup(p == Clear ? "yes" : "no");
    if (p == Gone) return strdup("gone");
    if (p == Away) return strdup("away");
    return p == UnderKeys ? strdup("keys") : said(@"%f %f%s", at.x, at.y, p == Covered ? " covered" : "");
  }
  if (IS("tap") && argc >= 4) {
    int taps = argc > 4 ? (int)a[2] : 1, fingers = argc > 5 ? (int)a[3] : 1;
    if (taps < 1 || taps > 50 || fingers < 1 || fingers > 10) return strdup(usage);
    ApxGestureTap(CGPointMake(a[0], a[1]), taps, fingers, argc > 6 ? fmin(60, a[4] / 1000) : 0.035);
    return strdup("ok");
  }
  if (IS("drag") && argc == 9) {
    ApxGestureDrag(CGPointMake(a[0], a[1]), CGPointMake(a[2], a[3]), fmin(60, a[4] / 1000), fmax(0.016, fmin(60, a[5] / 1000)), fmin(60, a[6] / 1000));
    return strdup("ok");
  }
  if (IS("twist") && argc == 6) {
    ApxGestureTwist(CGPointMake(a[0], a[1]), a[2], fmax(0.1, fmin(60, a[3] / 1000)));
    return strdup("ok");
  }
#undef IS
  return strdup(usage);
}
