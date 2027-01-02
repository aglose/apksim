// The line-breaking and layout engine under NSStringDrawing, UILabel, UITextField and UITextView.
//
//   ApxTextLayout *l = [[ApxTextLayout alloc] initWithAttributedString:text size:CGSizeMake(width, CGFLOAT_MAX)];
//   l.maximumNumberOfLines = label.numberOfLines;  // 0 = no limit
//   l.truncation = label.lineBreakMode;            // how the last visible line is cut when text is left over
//   CGSize fits = l.usedSize;
//   [l drawAtPoint:rect.origin];
//
// Coordinates are UIKit's: points, y down, origin at the layout's top left. Ranges and indexes are UTF-16 offsets into
// the attributed string. Laid out on first use; changing a property lays out again. One object is for one thread at a
// time, different objects may be used on different threads. Text without NSFontAttributeName is in defaultFont.
#import <UIKit/NSAttributedString.h>
#import <UIKit/NSParagraphStyle.h>
#import <UIKit/UIFont.h>
@class UIColor;

// Core Text's line bounds options, which UIKit has no property for: the values of CTLineBoundsOptions that say how a line stands between its margins.
enum { ApxLineBoundsNoLeading = 1, ApxLineBoundsNoShifts = 2, ApxLineBoundsHang = 4 };
// The cells of a table's row, for a paragraph whose tabs part them; in one cell, U+2028 parts paragraphs. A row with more tabs is laid out as other text is.
enum { ApxMostCells = 32 };
@interface ApxTextCells : NSObject {
 @package
  int count;
  CGFloat left, right[ApxMostCells];  // the edges
  CGFloat gap;                        // from an edge to the text
  UIColor *back[ApxMostCells], *colors[ApxMostCells][4];
  CGFloat borders[ApxMostCells][4];  // widths: top, left, bottom, right
}
@end
@interface NSParagraphStyle (Apx)
@property(nonatomic, readonly) NSUInteger _apxLineBounds;
@property(nonatomic, readonly) ApxTextCells *_apxCells;
@end
@interface NSMutableParagraphStyle (Apx)
- (void)set_apxLineBounds:(NSUInteger)options;
- (void)set_apxCells:(ApxTextCells *)cells;
@end

@interface ApxTextLine : NSObject
@property(nonatomic, readonly) NSRange range;         // characters of the line, with its trailing space and newline
@property(nonatomic, readonly)
    NSRange visibleRange;  // without them; for a truncated line, those not under the ellipsis
@property(nonatomic, readonly) CGRect rect;           // the whole line fragment: layout width by line height
@property(nonatomic, readonly) CGRect usedRect;       // where the text is, after alignment
@property(nonatomic, readonly) CGFloat rowTop, rowBottom;  // of its table's row, else its own
@property(nonatomic, readonly) CGFloat baseline;      // y
@property(nonatomic, readonly) CGFloat ascent, descent;  // of its tallest text, both positive
@property(nonatomic, readonly) CGFloat leading;          // the largest of its fonts
// The widths of the punctuation at its ends that hangs over them where the text's style lets it.
@property(nonatomic, readonly) CGFloat hangsBefore, hangsAfter;
@property(nonatomic, readonly) BOOL truncated;
@property(nonatomic, readonly) BOOL rightToLeft;  // the paragraph's direction: its own, or that of its first letter
@end

// The stretches from left to right that text may stand in from top to top + height, into spans; the number of them.
typedef NSUInteger (^ApxTextSpans)(CGFloat top, CGFloat height, CGFloat (*spans)[2], NSUInteger room);

// A Core Text run delegate, the value of the attribute "CTRunDelegate": it says how large each character is.
@protocol ApxTextRunDelegate <NSObject>
@property(nonatomic, readonly) CGFloat width, ascent, descent;
@end

// A Core Text ruby annotation, the value of the attribute "CTRubyAnnotation": the small text over (0), under (1), beside (2) or after (3) the text that has it. nil: none.
@protocol ApxTextRuby <NSObject>
- (NSString *)_apxRubyText:(int)place;
@property(nonatomic, readonly) int _apxRubyAlignment;    // CTRubyAlignment
@property(nonatomic, readonly) CGFloat _apxRubyFactor;   // of the text's size
@end

// The spaces between lines. The index is that of the line's last character, or of the paragraph's first; own is what the paragraph's style says.
typedef enum { ApxTextSpaceLine, ApxTextSpaceBeforeParagraph, ApxTextSpaceAfterParagraph } ApxTextSpace;
typedef CGFloat (^ApxTextSpacing)(ApxTextSpace which, NSUInteger index, CGRect line, CGFloat own);

@interface ApxTextLayout : NSObject
// width <= 0 or >= 1e7 means unlimited. height only decides which lines are drawn or kept (see below).
- (instancetype)initWithAttributedString:(NSAttributedString *)string size:(CGSize)size;
@property(nonatomic, copy) NSAttributedString *attributedString;
@property(nonatomic) CGSize size;
// For text without NSFontAttributeName, for the empty string and for the empty line after a last newline. nil (default)
// = Helvetica 12 for text, as on iOS, and the last character's font for that empty line.
@property(nonatomic, strong) UIFont *defaultFont;
// YES: a string that ends with a newline has one more, empty line (UITextView). Default NO, as UILabel and
// NSStringDrawing measure.
@property(nonatomic) BOOL lineAfterLastNewline;
// Text with NSLinkAttributeName is drawn blue and underlined whatever its other attributes say (UILabel,
// NSStringDrawing). YES leaves it as its attributes are, for UITextView, which applies linkTextAttributes itself.
// Default NO.
@property(nonatomic) BOOL plainLinks;
// YES: the marker of a list's item stands in front of its first line (UITextView with TextKit 1). Default NO, and never in a shape.
@property(nonatomic) BOOL listMarkers;
@property(nonatomic) NSInteger maximumNumberOfLines;  // 0 = no limit
// What happens to text that does not fit in maximumNumberOfLines (or in the height, with limitsToHeight):
// NSLineBreakByWordWrapping/CharWrapping/Clipping drop it, the Truncating modes put an ellipsis on the last line.
// Default NSLineBreakByWordWrapping. Lines above the last always wrap by word (by character with CharWrapping).
@property(nonatomic) NSLineBreakMode truncation;
// YES: lines that do not fit in size.height are left out (the first line is always kept). Default NO.
@property(nonatomic) BOOL limitsToHeight;
// YES (default NO): a paragraph whose own style says Clipping or Truncating is one line, as NSStringDrawing does it.
// NO: paragraph styles only choose word or character wrapping, as UILabel does it.
@property(nonatomic) BOOL paragraphLineBreakModes;
// Text in a shape: each row fills its stretches one after the other, every one with a line of its own at the same
// height.
@property(nonatomic, copy) ApxTextSpans spans;
// The page is turned to the left when it is drawn, and its lines are columns: characters of upright scripts are turned back, each in a square.
// The attribute CTVerticalForms does the same for its text.
@property(nonatomic) BOOL columns;
// UILabel.adjustsFontSizeToFitWidth: every font is scaled by one factor down to this until the text fits. 0 = off.
@property(nonatomic) CGFloat minimumScaleFactor;
@property(nonatomic, readonly) CGFloat actualScaleFactor;
// Bullets drawn for every character (UITextField.secureTextEntry); indexes stay those of the real string.
@property(nonatomic) BOOL secure;
@property(nonatomic) BOOL showsInvisibles;  // signs for spaces, tabs and the ends of paragraphs
@property(nonatomic, copy) ApxTextSpacing spacing;
// Words are broken at soft hyphens whatever this is; it says how full a line has to be that no other break is wanted for.
@property(nonatomic) CGFloat hyphenationFactor;

// ---- Results ----
@property(nonatomic, readonly) NSArray<ApxTextLine *> *lines;  // an empty string has one line, of the font's height
@property(nonatomic, readonly) CGSize usedSize;                // not rounded up; round with ceil at the caller's scale
@property(nonatomic, readonly) CGFloat firstBaseline, lastBaseline;
@property(nonatomic, readonly) BOOL truncated;                 // some text is not visible

// ---- Drawing, in the current UIGraphics context ----
- (void)drawAtPoint:(CGPoint)origin;
// Only what is in the range: the selection's text in another colour, or one link's highlight. color nil = the text's
// own.
- (void)drawRange:(NSRange)range atPoint:(CGPoint)origin color:(UIColor *)color;

// ---- Index and position ----
// The insertion index nearest to a point (0...length), never inside a composed character.
- (NSUInteger)closestIndexToPoint:(CGPoint)point;
// The character whose glyph is under the point, NSNotFound beside or below the text (link taps).
- (NSUInteger)characterIndexAtPoint:(CGPoint)point;
// Caret of zero width before the character at index (index == length: after the last one, on a line of its own below
// when that is a newline).
- (CGRect)caretRectForIndex:(NSUInteger)index;
// One rect per line the range touches (selection highlight), more where text of both directions stands on it.
- (NSArray<NSValue *> *)rectsForRange:(NSRange)range;
// The width of the character at index, 0 for the later units of a composed one.
- (CGFloat)advanceAtIndex:(NSUInteger)index;
- (NSUInteger)lineIndexForCharacterIndex:(NSUInteger)index;
- (NSUInteger)lineIndexAtPoint:(CGPoint)point;  // the nearest

// ---- Right-to-left text ----
// The order on a line is that of the Unicode bidirectional algorithm, Arabic letters are joined, and a lam with its
// alef is one character for carets and hits.
- (BOOL)rightToLeftAtIndex:(NSUInteger)index;
// What is drawn for the characters: joined letters, turned brackets.
- (void)getCharacters:(uint16_t *)out range:(NSRange)range;
@end
