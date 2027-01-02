#import "Controls_Private.h"
#import <UIKit/UIMenuController.h>
@interface ApxSelectionRect : UITextSelectionRect
+ (instancetype)rect:(CGRect)rect;
@property(nonatomic) BOOL containsStart, containsEnd;
@end
// The edit menu (UIMenuController.m) for a rectangle of a view, and away with it. Suggested is what `from` and the
// responders after it can do, whatever is the first responder. `other` may give a menu to show in place of that; nil
// keeps it. The owner is told of the menu's coming and going.
@protocol ApxMenuOwner <NSObject>
- (void)_apxMenuWillShow;
- (void)_apxMenuWillHide;
- (UIMenuControllerArrowDirection)_apxMenuDirection;
@end
void apx_show_edit_menu(UIView *view, CGRect rect, UIResponder *from, id<ApxMenuOwner> owner,
                        UIMenu * (^other)(NSArray<UIMenuElement *> *suggested));
void apx_hide_edit_menu(void);
void apx_text_interactions_changed(void);  // UITextAids.m: a key or another first responder; carets and selections are drawn anew
// The edit menu that a press on a row of a table or an item of a collection view gets, where the delegate wants one.
@interface UIView (ApxCellMenu)
- (UIView *)_apxCellWithMenuAt:(CGPoint)point;  // nil: the delegate wants none there
- (BOOL)_apxCell:(UIView *)cell can:(SEL)action sender:(id)sender;
- (void)_apxCell:(UIView *)cell perform:(SEL)action sender:(id)sender;
@end
void apx_set_cell_menus(UIView *list, BOOL wanted);
// Implemented by UITextField and UITextView; called by apx_first_responder_changed.
@interface NSObject (ApxEditing)
- (void)_apxBeganEditing;
- (void)_apxEndedEditing;
- (void)_apxForceEnd;  // resigns whatever the delegate says
@end
void apx_reload_input_views(UIResponder *responder);
// What key-value coding finds as a text's "textInputTraits": apps give the caret a colour of its own through it, or none.
@interface UITextInputTraits : NSObject
@property(nonatomic, strong) UIColor *insertionPointColor;
@end
NSDictionary *apx_marked_style(void);  // how marked text looks that has no markedTextStyle
