// What UITextView needs from TextKit beyond its public methods.
#import <UIKit/UIKit.h>
#import "ApxTextLayout.h"

@class ApxTextSlot;
@interface NSLayoutManager ()
// How a text view shows links; nil leaves them as they are in the text.
@property(nonatomic, copy) NSDictionary<NSAttributedStringKey, id> *_apxLinkAttributes;
@property(nonatomic, strong) UIFont *_apxEmptyFont;  // of an empty text and of the empty line at the end
@property(nonatomic) BOOL _apxSecure;
// An input method's text, and how it is shown (nil: as it is).
@property(nonatomic) NSRange _apxMarked;
@property(nonatomic, copy) NSDictionary<NSAttributedStringKey, id> *_apxMarkedStyle;
// The layout of a container's part of the text, laid out now; its origin is (lineFragmentPadding, 0) in the container.
- (ApxTextLayout *)_apxLayoutFor:(NSTextContainer *)container;
// The size all of the text would take in a container like this one of another width (0 = no limit), padding included.
- (CGSize)_apxSizeOf:(NSTextContainer *)container forWidth:(CGFloat)width;
- (void)_apxInvalidate;
@end
@protocol ApxTextContainerOwner
- (void)_apxLayoutInvalidated;  // its container's layout manager will lay out again
- (void)_apxStorageEdited:(NSTextStorageEditActions)mask range:(NSRange)range changeInLength:(NSInteger)delta;
- (NSArray<NSTextCheckingResult *> *)_apxFoundLinks;  // links that are not in the text itself
- (void)_apxNeedsDrawing;
// The TextKit 2 layout manager of its text when it has one, or needs one for the views of attachments; otherwise nil.
- (NSTextLayoutManager *)_apxNewLayout:(BOOL)views;
@end
@interface NSTextContainer ()
@property(nonatomic, weak) UIView<ApxTextContainerOwner> *_apxOwner;
@property(nonatomic, weak) NSTextLayoutManager *_apxTextLayoutManager;
- (NSLayoutManager *)_apxLayoutManager;  // also when there is a textLayoutManager: a text view has both
@end
