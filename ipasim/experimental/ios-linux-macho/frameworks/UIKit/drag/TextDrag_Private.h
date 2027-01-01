// What UITextField and UITextView share of dragging, dropping and pasting text (TextDrag.m, TextPaste.m).
#pragma once
#import <UIKit/UITextDragging.h>
#import <UIKit/UITextSelectionDisplay.h>

@protocol ApxTextEditor <UITextInput>  // of controls/TextInput.inc.h
- (NSString *)_apxString;
- (UITextRange *)_apxRange:(NSRange)r;
- (NSRange)_apxRangeOf:(UITextRange *)range;
- (NSRange)_apxClamp:(NSRange)r;
- (NSUInteger)_apxIndexOf:(UITextPosition *)p;
- (NSString *)_apxPasted:(NSString *)text;
- (void)_apxReplace:(NSRange)r with:(id)text;
- (void)_apxSelect:(NSRange)r;
- (BOOL)_apxMayReplace:(NSRange)r with:(NSString *)text;
- (BOOL)_apxMayEdit;
- (NSAttributedString *)attributedText;
- (NSDictionary<NSAttributedStringKey, id> *)typingAttributes;
- (BOOL)allowsEditingTextAttributes;
@end
typedef UIView<ApxTextEditor, UITextDraggable, UITextDroppable> ApxTextView;

// Puts text in as the user would: the view's delegate is asked. `lent`: although the view is only to be read.
BOOL apx_text_put(ApxTextView *view, NSRange range, NSAttributedString *text, BOOL lent);
// The strings of all providers, as the paste delegate wants them, into the range. `locals`: what each came with, or NSNull.
// `done` hears whether anything was put in; the paste delegate that puts it in itself counts as yes.
void apx_text_paste(ApxTextView *view, NSArray<NSItemProvider *> *providers, NSArray *locals, NSRange range, BOOL lent, void (^done)(BOOL put));
BOOL apx_text_takes(ApxTextView *view, NSArray<NSItemProvider *> *providers);
BOOL apx_text_has_paste(ApxTextView *view);  // the app has a say in what is pasted
BOOL apx_text_drags_at(ApxTextView *view, CGPoint point);  // a press there is about to drag the selection
