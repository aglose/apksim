// Shared by controls/ and vc/.
#import "Layout_Private.h"
#import "Resources_Private.h"
#import "ApxTextLayout.h"
#import "apx.h"

// What a background configuration puts into the view that is behind a button, a cell or a page: the color, as the one who
// asks has worked it out, and over it the effect, the picture and the app's view.
void apx_fill_background(UIView *fill, UIBackgroundConfiguration *c, UIColor *color);
// The name of the recognizers for the actions of a row, which a swipe from the edge of the screen comes before.
#define ApxRowSwipeName @"apx.rowSwipe"

// Rounded up to whole pixels, as UIKit's content sizes are.
double apx_ceil(double points);
CGSize apx_ceil_size(CGSize size);
// The rectangle for content of a size in bounds, as a content mode places it.
CGRect apx_content_rect(CGSize content, CGRect bounds, UIViewContentMode mode);
// NSTextAlignmentNatural and leading/trailing resolved for a view.
BOOL apx_right_to_left(UIView *view);
void ApxViewSetDirection(UIView *view, UITraitEnvironmentLayoutDirection direction);  // core/UIView.m
// The system's side margin for a width: what controllers' views, bars and tables have.
static inline double apx_side_margin(double width) { return width >= 414 ? 20 : 16; }
// An image of a symbol by name for the controls' own marks (checkmark, chevron...), drawn as strokes in a square of the
// given size; a template image. Independent of what +[UIImage systemImageNamed:] knows.
typedef NS_ENUM(NSInteger, ApxGlyph) {
  ApxGlyphChevronBack,
  ApxGlyphChevronForward,
  ApxGlyphChevronUp,
  ApxGlyphChevronDown,
  ApxGlyphCheck,
  ApxGlyphClear,
  ApxGlyphSearch,
  ApxGlyphPlus,
  ApxGlyphMinus,
  ApxGlyphInfo,
  ApxGlyphReorder,
  ApxGlyphClose,
  ApxGlyphMore,
};
UIImage *apx_glyph(ApxGlyph glyph, CGFloat size);
// A word of the kit's own ("Cancel") in the app's language, or as it is when there is no translation (KitStrings.m).
NSString *apx_kit_string(NSString *english);
// In the digits of the locale, ungrouped and at least that many of them.
NSString *apx_number(NSInteger number, NSUInteger digits, NSLocale *locale);
NSString *apx_percent(double part);  // of 1, for VoiceOver

// What iOS 13 and later do when key-value coding asks a class for a private variable that they protect.
void apx_forbidden_key(NSString *class_name, NSString *key);

@interface UIView (ApxControls)
// Sets the margins if it has the old ones, or none of its own: what an app has set stays.
- (void)_apxChangeMargins:(NSDirectionalEdgeInsets)old to:(NSDirectionalEdgeInsets)margins;
- (BOOL)_apxWasSet:(NSString *)setter;  // set by the app itself: an appearance proxy leaves it alone
@end
// Applies the UIAppearance proxies once, before the view first gets a window or a bar shows the item (UIAppearance.m).
void apx_apply_appearance(UIView *view);
void apx_apply_item_appearance(UIBarItem *item, UIView *bar);

BOOL apx_same_properties(NSObject *a, id b);  // for isEqual:
// A configuration that is a value of Swift comes in an object of the overlay, which knows its type and its view.
@interface NSObject (ApxSwiftConfiguration)
- (BOOL)_apxIsLike:(id<UIContentConfiguration>)other;
- (void)_apxPutInto:(UIView *)view;
@end
BOOL apx_same_kind(id<UIContentConfiguration> a, id<UIContentConfiguration> b);
void apx_configure(UIView<UIContentView> *view, id<UIContentConfiguration> configuration);

@interface UIAction (ApxPerform)
- (void)_apxPerformWithSender:(id)sender;
@end

// valueChanged, and the primary action event these controls send with it.
void apx_send_value_changed(UIControl *control);
// The menu of a button or bar item, as a popup over the window (MenuPopup.m).
void apx_show_menu(UIMenu *menu, UIView *source, void (^chosen)(UIAction *action));
void apx_show_menu_ordered(UIMenu *menu, UIView *source, NSInteger order, void (^chosen)(UIAction *action));
// Next to a part of the view. The block is told as it comes (YES) and as it goes, with who runs what is animated along.
void apx_show_menu_beside(UIMenu *menu, UIView *source, CGRect rect, void (^shown)(BOOL shows, id<UIContextMenuInteractionAnimating> animator));
@interface UIView (ApxMenu)
- (CGRect)_apxMenuPlace:(CGPoint)p;  // what the menu of a long press at p stands next to
@end

// Text editing shared by UITextField, UITextView (TextEditing.m).
@interface ApxTextPosition : UITextPosition
@property(nonatomic) NSUInteger index;
+ (instancetype)at:(NSUInteger)index;
@end
@interface ApxTextRange : UITextRange
@property(nonatomic) NSRange range;
+ (instancetype)range:(NSRange)range;
@end
@protocol ApxTextEditor <NSObject>
// The keyboard's keys, with delegate callbacks: text is one composed character, "\n" is return, "\b" is delete.
- (void)_apxKey:(NSString *)text;
@end
// How much of the bottom of a window the keyboard (or an inputView with its accessory) covers now, in points.
CGFloat apx_keyboard_height(UIWindow *window);
CGFloat apx_keyboard_keys_height(void);
// A pending Shift belongs to one focus session, until the next input.
NSUInteger apx_keyboard_revision(void);
