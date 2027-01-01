#ifndef UIKIT_NSATTRIBUTEDSTRING_H
#define UIKIT_NSATTRIBUTEDSTRING_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/NSParagraphStyle.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
@class NSAttributedString;  // for the names below, which Swift looks up in this module
UIKIT_EXTERN NSAttributedStringKey const NSFontAttributeName NS_SWIFT_NAME(font);
UIKIT_EXTERN NSAttributedStringKey const NSParagraphStyleAttributeName NS_SWIFT_NAME(paragraphStyle);
UIKIT_EXTERN NSAttributedStringKey const NSForegroundColorAttributeName NS_SWIFT_NAME(foregroundColor);
UIKIT_EXTERN NSAttributedStringKey const NSBackgroundColorAttributeName NS_SWIFT_NAME(backgroundColor);
UIKIT_EXTERN NSAttributedStringKey const NSLigatureAttributeName NS_SWIFT_NAME(ligature);
UIKIT_EXTERN NSAttributedStringKey const NSKernAttributeName NS_SWIFT_NAME(kern);
UIKIT_EXTERN NSAttributedStringKey const NSTrackingAttributeName NS_SWIFT_NAME(tracking);
UIKIT_EXTERN NSAttributedStringKey const NSStrikethroughStyleAttributeName NS_SWIFT_NAME(strikethroughStyle);
UIKIT_EXTERN NSAttributedStringKey const NSUnderlineStyleAttributeName NS_SWIFT_NAME(underlineStyle);
UIKIT_EXTERN NSAttributedStringKey const NSStrokeColorAttributeName NS_SWIFT_NAME(strokeColor);
UIKIT_EXTERN NSAttributedStringKey const NSStrokeWidthAttributeName NS_SWIFT_NAME(strokeWidth);
UIKIT_EXTERN NSAttributedStringKey const NSShadowAttributeName NS_SWIFT_NAME(shadow);
UIKIT_EXTERN NSAttributedStringKey const NSTextEffectAttributeName NS_SWIFT_NAME(textEffect);
UIKIT_EXTERN NSAttributedStringKey const NSAttachmentAttributeName NS_SWIFT_NAME(attachment);
UIKIT_EXTERN NSAttributedStringKey const NSLinkAttributeName NS_SWIFT_NAME(link);
UIKIT_EXTERN NSAttributedStringKey const NSBaselineOffsetAttributeName NS_SWIFT_NAME(baselineOffset);
UIKIT_EXTERN NSAttributedStringKey const NSUnderlineColorAttributeName NS_SWIFT_NAME(underlineColor);
UIKIT_EXTERN NSAttributedStringKey const NSStrikethroughColorAttributeName NS_SWIFT_NAME(strikethroughColor);
UIKIT_EXTERN NSAttributedStringKey const NSObliquenessAttributeName NS_SWIFT_NAME(obliqueness);
UIKIT_EXTERN NSAttributedStringKey const NSExpansionAttributeName NS_SWIFT_NAME(expansion);
UIKIT_EXTERN NSAttributedStringKey const NSWritingDirectionAttributeName NS_SWIFT_NAME(writingDirection);
UIKIT_EXTERN NSAttributedStringKey const NSVerticalGlyphFormAttributeName NS_SWIFT_NAME(verticalGlyphForm);
typedef NS_OPTIONS(NSInteger, NSUnderlineStyle) {
  NSUnderlineStyleNone = 0x00,
  NSUnderlineStyleSingle = 0x01,
  NSUnderlineStyleThick = 0x02,
  NSUnderlineStyleDouble = 0x09,
  NSUnderlineStylePatternSolid = 0x0000,
  NSUnderlineStylePatternDot = 0x0100,
  NSUnderlineStylePatternDash = 0x0200,
  NSUnderlineStylePatternDashDot = 0x0300,
  NSUnderlineStylePatternDashDotDot = 0x0400,
  NSUnderlineStyleByWord = 0x8000,
};
typedef NS_ENUM(NSInteger, NSWritingDirectionFormatType) {
  NSWritingDirectionEmbedding = 0 << 1,
  NSWritingDirectionOverride = 1 << 1,
};
typedef NSString *NSTextEffectStyle NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSAttributedString.TextEffectStyle);
UIKIT_EXTERN NSTextEffectStyle const NSTextEffectLetterpressStyle NS_SWIFT_NAME(letterpressStyle);

typedef NSString *NSAttributedStringDocumentType NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSAttributedString.DocumentType);
typedef NSString *NSAttributedStringDocumentAttributeKey NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(NSAttributedString.DocumentAttributeKey);
typedef NSString *NSAttributedStringDocumentReadingOptionKey NS_TYPED_EXTENSIBLE_ENUM
    NS_SWIFT_NAME(NSAttributedString.DocumentReadingOptionKey);
UIKIT_EXTERN NSAttributedStringDocumentType const NSPlainTextDocumentType NS_SWIFT_NAME(plain);
UIKIT_EXTERN NSAttributedStringDocumentType const NSRTFTextDocumentType NS_SWIFT_NAME(rtf);
UIKIT_EXTERN NSAttributedStringDocumentType const NSRTFDTextDocumentType NS_SWIFT_NAME(rtfd);
UIKIT_EXTERN NSAttributedStringDocumentType const NSHTMLTextDocumentType NS_SWIFT_NAME(html);
UIKIT_EXTERN NSAttributedStringDocumentAttributeKey const NSDocumentTypeDocumentAttribute NS_SWIFT_NAME(documentType);
UIKIT_EXTERN NSAttributedStringDocumentAttributeKey const NSCharacterEncodingDocumentAttribute NS_SWIFT_NAME(characterEncoding);
UIKIT_EXTERN NSAttributedStringDocumentAttributeKey const NSDefaultAttributesDocumentAttribute NS_SWIFT_NAME(defaultAttributes);
UIKIT_EXTERN NSAttributedStringDocumentReadingOptionKey const NSDocumentTypeDocumentOption NS_SWIFT_NAME(documentType);
UIKIT_EXTERN NSAttributedStringDocumentReadingOptionKey const NSDefaultAttributesDocumentOption NS_SWIFT_NAME(defaultAttributes);
UIKIT_EXTERN NSAttributedStringDocumentReadingOptionKey const NSCharacterEncodingDocumentOption NS_SWIFT_NAME(characterEncoding);

@interface NSAttributedString (NSAttributedStringDocumentFormats)
// Plain text, RTF with its PNG and JPEG pictures, its tables as lines with columns, RTFD (a folder, or a file wrapper's serialized form), and a useful
// subset of HTML (b, i, u, s, br, p, h1-h6, a, img of data: and of files beside the document, font colour, lists, margins).
- (nullable instancetype)initWithData:(NSData *)data
                     options:(NSDictionary<NSAttributedStringDocumentReadingOptionKey, id> *)options
          documentAttributes:(NSDictionary<NSAttributedStringDocumentAttributeKey, id> *_Nullable *_Nullable)dict
                       error:(NSError *_Nullable *_Nullable)error;
- (nullable instancetype)initWithURL:(NSURL *)url
                    options:(NSDictionary<NSAttributedStringDocumentReadingOptionKey, id> *)options
         documentAttributes:(NSDictionary<NSAttributedStringDocumentAttributeKey, id> *_Nullable *_Nullable)dict
                      error:(NSError *_Nullable *_Nullable)error;
// RTF, RTFD, HTML and plain text.
- (nullable NSData *)dataFromRange:(NSRange)range
                documentAttributes:(NSDictionary<NSAttributedStringDocumentAttributeKey, id> *)dict
                             error:(NSError *_Nullable *_Nullable)error;
- (nullable NSFileWrapper *)fileWrapperFromRange:(NSRange)range
                              documentAttributes:(NSDictionary<NSAttributedStringDocumentAttributeKey, id> *)dict
                                           error:(NSError *_Nullable *_Nullable)error;
@end
@interface NSAttributedString (NSItemProvider) <NSItemProviderReading, NSItemProviderWriting>
@end
NS_ASSUME_NONNULL_END
#endif
