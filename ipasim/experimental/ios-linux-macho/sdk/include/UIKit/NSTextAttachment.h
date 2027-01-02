#ifndef NSTEXTATTACHMENT_H
#define NSTEXTATTACHMENT_H
#import <UIKit/NSAttributedString.h>
#import <UIKit/UIImage.h>
#define NSAttachmentCharacter 0xFFFC
NS_ASSUME_NONNULL_BEGIN
@class NSFileWrapper, NSTextContainer;
// What a layout manager asks of an attachment; a subclass says how large it is and what it looks like.
@protocol NSTextAttachmentContainer <NSObject>
- (nullable UIImage *)imageForBounds:(CGRect)imageBounds textContainer:(nullable NSTextContainer *)textContainer
                      characterIndex:(NSUInteger)charIndex NS_SWIFT_NAME(image(forBounds:textContainer:characterIndex:));
- (CGRect)attachmentBoundsForTextContainer:(nullable NSTextContainer *)textContainer proposedLineFragment:(CGRect)lineFrag
                             glyphPosition:(CGPoint)position characterIndex:(NSUInteger)charIndex
    NS_SWIFT_NAME(attachmentBounds(for:proposedLineFragment:glyphPosition:characterIndex:));
@end
@interface NSTextAttachment : NSObject <NSSecureCoding, NSTextAttachmentContainer>
- (instancetype)initWithData:(nullable NSData *)contentData ofType:(nullable NSString *)uti;
+ (NSTextAttachment *)textAttachmentWithImage:(UIImage *)image;
@property(copy, nonatomic, nullable) NSData *contents;
@property(copy, nonatomic, nullable) NSString *fileType;
@property(strong, nonatomic, nullable) NSFileWrapper *fileWrapper;
@property(strong, nonatomic, nullable) UIImage *image;
// Origin relative to the baseline, y up; a zero rect means the image's own size, sitting on the baseline.
@property(nonatomic) CGRect bounds;
@property(nonatomic) CGFloat lineLayoutPadding;
@end
@interface NSAttributedString (NSAttributedStringAttachmentConveniences)
+ (NSAttributedString *)attributedStringWithAttachment:(NSTextAttachment *)attachment;
@end
NS_ASSUME_NONNULL_END
#endif
