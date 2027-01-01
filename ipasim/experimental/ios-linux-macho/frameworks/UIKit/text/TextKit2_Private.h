// What the files of TextKit 2 share, and what UITextView needs of them.
#import "TextKit_Private.h"

// A place in an NSTextContentStorage: the number of characters before it.
@interface ApxTextPlace : NSObject <NSTextLocation, NSCopying>
@property(nonatomic, readonly) NSInteger index;
+ (instancetype)at:(NSInteger)index;
@end
NSTextRange *apx_text_range(id<NSTextLocation> from, id<NSTextLocation> to);  // never nil: empty when they are the wrong way round
BOOL apx_text_before(id<NSTextLocation> a, id<NSTextLocation> b);

@interface NSTextElement (Apx)
- (NSUInteger)_apxMarkerLength;  // characters that its attributed string has in front of those of the document
@end
@interface NSTextContentStorage ()
@property(nonatomic, readonly) NSString *_apxString;
// The text as the delegate wants its paragraphs shown, where they are as long as they were; nil: as it is.
- (NSAttributedString *)_apxDisplayed;
@end

@interface NSTextLayoutManager ()
@property(nonatomic, copy) NSDictionary<NSAttributedStringKey, id> *_apxLinkAttributes;  // of a text view; nil: the class's
@property(nonatomic, strong) UIFont *_apxEmptyFont;
- (void)_apxSetManager:(NSTextContentManager *)manager;
- (void)_apxEditedFrom:(id<NSTextLocation>)location;  // the text from there on is another, or will be laid out again
- (void)_apxText:(NSRange)range became:(NSUInteger)length;  // rendering attributes move with their text
- (void)_apxContainerChanged;
- (BOOL)_apxDrawsDifferently;  // than a TextKit 1 layout of the same text: an app's fragments or rendering attributes
- (BOOL)_apxLaysDifferently;   // so that lines may be at other places too: an app's fragments, or paragraphs that it leaves out
- (NSTextLayoutFragment *)_apxFragmentNear:(id<NSTextLocation>)location;  // for a place in what is left out the one after it, or the last; nil: there is none
- (NSTextLayoutFragment *)_apxFragmentNearY:(CGFloat)y;  // the space before a paragraph belongs to the one above, as with TextKit 1
- (NSTextAttachmentViewProvider *)_apxProviderFor:(NSTextAttachment *)attachment at:(id<NSTextLocation>)location;
- (id<NSTextLocation>)_apxFrom:(id<NSTextLocation>)location by:(NSInteger)offset;
- (NSInteger)_apxOffset:(id<NSTextLocation>)location;  // from the start of the document
- (NSDictionary *)_apxRenderingAt:(NSInteger)offset range:(NSRange *)range;
- (void)_apxValidate:(NSTextLayoutFragment *)fragment;
// The line above or below that of a place, as a point in the container at x, or NO.
- (BOOL)_apxBeside:(id<NSTextLocation>)location up:(BOOL)up point:(CGPoint *)point;
@end
@interface NSTextLayoutFragment ()
- (void)_apxPut:(NSTextLayoutManager *)manager element:(NSTextElement *)element y:(CGFloat)y first:(BOOL)first last:(BOOL)last
      linesBefore:(NSUInteger)lines;
@property(nonatomic, readonly) ApxTextLayout *_apxLayout;
@property(nonatomic, readonly) NSUInteger _apxMarker;  // see _apxMarkerLength
- (NSInteger)_apxIndexOf:(id<NSTextLocation>)location;  // in the layout's text
- (id<NSTextLocation>)_apxPlaceOf:(NSInteger)index;
- (void)_apxRepaint;  // its rendering attributes are others
@end
@interface NSTextAttachment (ApxViews)
+ (BOOL)_apxMayHaveViews:(NSTextAttachment *)attachment;
@end
// The text with a size and a picture for every attachment whose class, or whose view, says what they are.
NSAttributedString *apx_fit_attachments(NSAttributedString *text, NSTextContainer *container, NSTextLayoutManager *manager, NSInteger start);
// The free stretches of a container with exclusion paths, for a layout that begins at top; nil without any.
ApxTextSpans apx_container_spans(NSTextContainer *container, CGFloat room, CGFloat top);
// The character of a line under or nearest to x (in the layout), and how far in it x is.
NSUInteger apx_character_at(ApxTextLayout *layout, NSUInteger line, CGFloat x, NSString *text, NSUInteger start, CGFloat *fraction);
