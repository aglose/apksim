// What Apple's documentation says of PDFKit for iOS (https://developer.apple.com/documentation/pdfkit).
#ifndef APX_PDFKIT_H
#define APX_PDFKIT_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#define PDFKIT_EXTERN FOUNDATION_EXTERN
#define PDFKitPlatformView UIView
#define PDFKitPlatformColor UIColor
#define PDFKitPlatformFont UIFont
#define PDFKitPlatformImage UIImage
#define PDFKitPlatformEvent UIEvent
#define PDFKitPlatformBezierPath UIBezierPath
#define PDFKitPlatformViewController UIViewController
#define PDFPoint CGPoint
#define PDFPointZero CGPointZero
#define PDFSize CGSize
#define PDFSizeZero CGSizeZero
#define PDFRect CGRect
#define PDFRectZero CGRectZero
#define PDFEdgeInsets UIEdgeInsets
#define PDFEdgeInsetsZero UIEdgeInsetsZero

NS_ASSUME_NONNULL_BEGIN
@class PDFAction, PDFActionRemoteGoTo, PDFAnnotation, PDFDestination, PDFDocument, PDFOutline, PDFPage, PDFSelection, PDFView;
@protocol PDFDocumentDelegate, PDFPageOverlayViewProvider, PDFViewDelegate;

// ---- Kinds. UNDOCUMENTED: the numbers, which are those of the order in which the pages are listed ----
typedef NS_ENUM(NSInteger, PDFDisplayMode) { kPDFDisplaySinglePage, kPDFDisplaySinglePageContinuous, kPDFDisplayTwoUp, kPDFDisplayTwoUpContinuous };
typedef NS_ENUM(NSInteger, PDFDisplayDirection) { kPDFDisplayDirectionVertical, kPDFDisplayDirectionHorizontal };
typedef NS_ENUM(NSInteger, PDFDisplayBox) { kPDFDisplayBoxMediaBox, kPDFDisplayBoxCropBox, kPDFDisplayBoxBleedBox, kPDFDisplayBoxTrimBox, kPDFDisplayBoxArtBox };
typedef NS_ENUM(NSInteger, PDFInterpolationQuality) { kPDFInterpolationQualityNone, kPDFInterpolationQualityLow, kPDFInterpolationQualityHigh };
typedef NS_OPTIONS(NSInteger, PDFAreaOfInterest) {
  kPDFNoArea = 0,
  kPDFPageArea = 1 << 0,
  kPDFTextArea = 1 << 1,
  kPDFAnnotationArea = 1 << 2,
  kPDFLinkArea = 1 << 3,
  kPDFControlArea = 1 << 4,
  kPDFTextFieldArea = 1 << 5,
  kPDFIconArea = 1 << 6,
  kPDFPopupArea = 1 << 7,
  kPDFImageArea = 1 << 8,
  kPDFAnyArea = NSIntegerMax,
};
typedef NS_ENUM(NSInteger, PDFDocumentPermissions) { kPDFDocumentPermissionsNone, kPDFDocumentPermissionsUser, kPDFDocumentPermissionsOwner };
typedef NS_ENUM(NSUInteger, PDFAccessPermissions) {  // several are together in one, though the documentation has them as cases
  PDFAllowsLowQualityPrinting = 1 << 0,
  PDFAllowsHighQualityPrinting = 1 << 1,
  PDFAllowsDocumentChanges = 1 << 2,
  PDFAllowsDocumentAssembly = 1 << 3,
  PDFAllowsContentCopying = 1 << 4,
  PDFAllowsContentAccessibility = 1 << 5,
  PDFAllowsCommenting = 1 << 6,
  PDFAllowsFormFieldEntry = 1 << 7,
};
typedef NS_ENUM(NSUInteger, PDFSelectionGranularity) { PDFSelectionGranularityCharacter, PDFSelectionGranularityWord, PDFSelectionGranularityLine };
typedef NS_ENUM(NSInteger, PDFThumbnailLayoutMode) { PDFThumbnailLayoutModeVertical, PDFThumbnailLayoutModeHorizontal };
typedef NS_ENUM(NSInteger, PDFActionNamedName) {
  kPDFActionNamedNone,
  kPDFActionNamedNextPage,
  kPDFActionNamedPreviousPage,
  kPDFActionNamedFirstPage,
  kPDFActionNamedLastPage,
  kPDFActionNamedGoBack,
  kPDFActionNamedGoForward,
  kPDFActionNamedGoToPage,
  kPDFActionNamedFind,
  kPDFActionNamedPrint,
  kPDFActionNamedZoomIn,
  kPDFActionNamedZoomOut,
};
typedef NS_ENUM(NSInteger, PDFBorderStyle) { kPDFBorderStyleSolid, kPDFBorderStyleDashed, kPDFBorderStyleBeveled, kPDFBorderStyleInset, kPDFBorderStyleUnderline };
typedef NS_ENUM(NSInteger, PDFLineStyle) { kPDFLineStyleNone, kPDFLineStyleSquare, kPDFLineStyleCircle, kPDFLineStyleDiamond, kPDFLineStyleOpenArrow, kPDFLineStyleClosedArrow };
typedef NS_ENUM(NSInteger, PDFMarkupType) { kPDFMarkupTypeHighlight, kPDFMarkupTypeStrikeOut, kPDFMarkupTypeUnderline, kPDFMarkupTypeRedact };
typedef NS_ENUM(NSInteger, PDFTextAnnotationIconType) {
  kPDFTextAnnotationIconComment,
  kPDFTextAnnotationIconKey,
  kPDFTextAnnotationIconNote,
  kPDFTextAnnotationIconHelp,
  kPDFTextAnnotationIconNewParagraph,
  kPDFTextAnnotationIconParagraph,
  kPDFTextAnnotationIconInsert,
};
typedef NS_ENUM(NSInteger, PDFWidgetControlType) { kPDFWidgetUnknownControl = -1, kPDFWidgetPushButtonControl, kPDFWidgetRadioButtonControl, kPDFWidgetCheckBoxControl };
typedef NS_ENUM(NSInteger, PDFWidgetCellState) { kPDFWidgetMixedState = -1, kPDFWidgetOffState, kPDFWidgetOnState };

// ---- Words. UNDOCUMENTED: what is in them. Those of annotations are the names of the format (ISO 32000) with its slash ----
typedef NSString *PDFDocumentAttribute NS_TYPED_ENUM;
PDFKIT_EXTERN PDFDocumentAttribute const PDFDocumentTitleAttribute, PDFDocumentAuthorAttribute, PDFDocumentSubjectAttribute, PDFDocumentCreatorAttribute, PDFDocumentProducerAttribute,
    PDFDocumentCreationDateAttribute, PDFDocumentModificationDateAttribute, PDFDocumentKeywordsAttribute;
typedef NSString *PDFDocumentWriteOption NS_TYPED_ENUM;
PDFKIT_EXTERN PDFDocumentWriteOption const PDFDocumentOwnerPasswordOption, PDFDocumentUserPasswordOption, PDFDocumentAccessPermissionsOption, PDFDocumentBurnInAnnotationsOption,
    PDFDocumentSaveTextFromOCROption, PDFDocumentSaveImagesAsJPEGOption, PDFDocumentOptimizeImagesForScreenOption;
typedef NSString *PDFPageImageInitializationOption NS_TYPED_ENUM NS_SWIFT_NAME(PDFPage.ImageInitializationOption);
PDFKIT_EXTERN PDFPageImageInitializationOption const PDFPageImageInitializationOptionMediaBox, PDFPageImageInitializationOptionRotation, PDFPageImageInitializationOptionUpscaleIfSmaller,
    PDFPageImageInitializationOptionCompressionQuality;
typedef NSString *PDFAnnotationSubtype NS_TYPED_ENUM;
PDFKIT_EXTERN PDFAnnotationSubtype const PDFAnnotationSubtypeText, PDFAnnotationSubtypeLink, PDFAnnotationSubtypeFreeText, PDFAnnotationSubtypeLine, PDFAnnotationSubtypeSquare,
    PDFAnnotationSubtypeCircle, PDFAnnotationSubtypeHighlight, PDFAnnotationSubtypeUnderline, PDFAnnotationSubtypeStrikeOut, PDFAnnotationSubtypeInk, PDFAnnotationSubtypeStamp,
    PDFAnnotationSubtypePopup, PDFAnnotationSubtypeWidget;
typedef NSString *PDFAnnotationKey NS_TYPED_ENUM;
PDFKIT_EXTERN PDFAnnotationKey const PDFAnnotationKeyAppearanceDictionary, PDFAnnotationKeyAppearanceState, PDFAnnotationKeyBorder, PDFAnnotationKeyColor, PDFAnnotationKeyContents,
    PDFAnnotationKeyFlags, PDFAnnotationKeyDate, PDFAnnotationKeyName, PDFAnnotationKeyPage, PDFAnnotationKeyRect, PDFAnnotationKeySubtype, PDFAnnotationKeyAction, PDFAnnotationKeyAdditionalActions,
    PDFAnnotationKeyBorderStyle, PDFAnnotationKeyDefaultAppearance, PDFAnnotationKeyDestination, PDFAnnotationKeyHighlightingMode, PDFAnnotationKeyInklist, PDFAnnotationKeyInteriorColor,
    PDFAnnotationKeyLinePoints, PDFAnnotationKeyLineEndingStyles, PDFAnnotationKeyIconName, PDFAnnotationKeyOpen, PDFAnnotationKeyParent, PDFAnnotationKeyPopup, PDFAnnotationKeyQuadding,
    PDFAnnotationKeyQuadPoints, PDFAnnotationKeyTextLabel, PDFAnnotationKeyWidgetDefaultValue, PDFAnnotationKeyWidgetFieldFlags, PDFAnnotationKeyWidgetFieldType,
    PDFAnnotationKeyWidgetAppearanceDictionary, PDFAnnotationKeyWidgetMaxLen, PDFAnnotationKeyWidgetOptions, PDFAnnotationKeyWidgetTextLabelUI, PDFAnnotationKeyWidgetValue,
    PDFAnnotationKeyWidgetBackgroundColor, PDFAnnotationKeyWidgetBorderColor, PDFAnnotationKeyWidgetRotation, PDFAnnotationKeyWidgetCaption, PDFAnnotationKeyWidgetRolloverCaption,
    PDFAnnotationKeyWidgetDownCaption;
typedef NSString *PDFAnnotationWidgetSubtype NS_TYPED_ENUM;
PDFKIT_EXTERN PDFAnnotationWidgetSubtype const PDFAnnotationWidgetSubtypeButton, PDFAnnotationWidgetSubtypeChoice, PDFAnnotationWidgetSubtypeSignature, PDFAnnotationWidgetSubtypeText;
typedef NSString *PDFAnnotationLineEndingStyle NS_TYPED_ENUM;
PDFKIT_EXTERN PDFAnnotationLineEndingStyle const PDFAnnotationLineEndingStyleNone, PDFAnnotationLineEndingStyleSquare, PDFAnnotationLineEndingStyleCircle, PDFAnnotationLineEndingStyleDiamond,
    PDFAnnotationLineEndingStyleOpenArrow, PDFAnnotationLineEndingStyleClosedArrow;
typedef NSString *PDFAnnotationTextIconType NS_TYPED_ENUM;
PDFKIT_EXTERN PDFAnnotationTextIconType const PDFAnnotationTextIconTypeComment, PDFAnnotationTextIconTypeKey, PDFAnnotationTextIconTypeNote, PDFAnnotationTextIconTypeHelp,
    PDFAnnotationTextIconTypeNewParagraph, PDFAnnotationTextIconTypeParagraph, PDFAnnotationTextIconTypeInsert;
typedef NSString *PDFAnnotationHighlightingMode NS_TYPED_ENUM;
PDFKIT_EXTERN PDFAnnotationHighlightingMode const PDFAnnotationHighlightingModeNone, PDFAnnotationHighlightingModeInvert, PDFAnnotationHighlightingModeOutline, PDFAnnotationHighlightingModePush;
typedef NSString *PDFBorderKey NS_TYPED_ENUM;
PDFKIT_EXTERN PDFBorderKey const PDFBorderKeyLineWidth, PDFBorderKeyStyle, PDFBorderKeyDashPattern;
typedef NSString *PDFAppearanceCharacteristicsKey NS_TYPED_ENUM;
PDFKIT_EXTERN PDFAppearanceCharacteristicsKey const PDFAppearanceCharacteristicsKeyBackgroundColor, PDFAppearanceCharacteristicsKeyBorderColor, PDFAppearanceCharacteristicsKeyRotation,
    PDFAppearanceCharacteristicsKeyCaption, PDFAppearanceCharacteristicsKeyRolloverCaption, PDFAppearanceCharacteristicsKeyDownCaption;

// ---- The document ----
PDFKIT_EXTERN NSNotificationName const PDFDocumentDidUnlockNotification, PDFDocumentDidBeginFindNotification, PDFDocumentDidEndFindNotification, PDFDocumentDidBeginPageFindNotification,
    PDFDocumentDidEndPageFindNotification, PDFDocumentDidFindMatchNotification, PDFDocumentDidBeginWriteNotification, PDFDocumentDidEndWriteNotification, PDFDocumentDidBeginPageWriteNotification,
    PDFDocumentDidEndPageWriteNotification;
PDFKIT_EXTERN NSString *const PDFDocumentFoundSelectionKey;
PDFKIT_EXTERN NSString *const PDFDocumentPageIndexKey;

@interface PDFDocument : NSObject <NSCopying>
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithURL:(NSURL *)url NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithData:(NSData *)data NS_DESIGNATED_INITIALIZER;
@property(nonatomic, readonly, nullable) NSURL *documentURL;
@property(nonatomic, readonly, nullable) CGPDFDocumentRef documentRef;
@property(nonatomic, copy, nullable) NSDictionary *documentAttributes;
@property(nonatomic, readonly) NSInteger majorVersion;
@property(nonatomic, readonly) NSInteger minorVersion;
@property(nonatomic, readonly) BOOL isEncrypted;
@property(nonatomic, readonly) BOOL isLocked;
- (BOOL)unlockWithPassword:(NSString *)password;
@property(nonatomic, readonly) BOOL allowsPrinting;
@property(nonatomic, readonly) BOOL allowsCopying;
@property(nonatomic, readonly) BOOL allowsDocumentChanges;
@property(nonatomic, readonly) BOOL allowsDocumentAssembly;
@property(nonatomic, readonly) BOOL allowsContentAccessibility;
@property(nonatomic, readonly) BOOL allowsCommenting;
@property(nonatomic, readonly) BOOL allowsFormFieldEntry;
@property(nonatomic, readonly) PDFAccessPermissions accessPermissions;
@property(nonatomic, readonly) PDFDocumentPermissions permissionsStatus;
@property(nonatomic, readonly, nullable) NSString *string;
@property(nonatomic, weak, nullable) id<PDFDocumentDelegate> delegate;
- (nullable NSData *)dataRepresentation;
- (nullable NSData *)dataRepresentationWithOptions:(NSDictionary *)options;
- (BOOL)writeToFile:(NSString *)path;
- (BOOL)writeToFile:(NSString *)path withOptions:(nullable NSDictionary<PDFDocumentWriteOption, id> *)options;
- (BOOL)writeToURL:(NSURL *)url NS_SWIFT_NAME(write(to:));
- (BOOL)writeToURL:(NSURL *)url withOptions:(nullable NSDictionary<PDFDocumentWriteOption, id> *)options NS_SWIFT_NAME(write(to:withOptions:));
@property(nonatomic, strong, nullable) PDFOutline *outlineRoot;
- (nullable PDFOutline *)outlineItemForSelection:(PDFSelection *)selection;
@property(nonatomic, readonly) NSUInteger pageCount;
- (nullable PDFPage *)pageAtIndex:(NSUInteger)index;
- (NSUInteger)indexForPage:(PDFPage *)page;
- (void)insertPage:(PDFPage *)page atIndex:(NSUInteger)index;
- (void)removePageAtIndex:(NSUInteger)index;
- (void)exchangePageAtIndex:(NSUInteger)indexA withPageAtIndex:(NSUInteger)indexB;
@property(nonatomic, readonly) Class pageClass;
- (NSArray<PDFSelection *> *)findString:(NSString *)string withOptions:(NSStringCompareOptions)options NS_SWIFT_NAME(findString(_:withOptions:));
- (void)beginFindString:(NSString *)string withOptions:(NSStringCompareOptions)options NS_SWIFT_NAME(beginFindString(_:withOptions:));
- (void)beginFindStrings:(NSArray<NSString *> *)strings withOptions:(NSStringCompareOptions)options NS_SWIFT_NAME(beginFindStrings(_:withOptions:));
- (nullable PDFSelection *)findString:(NSString *)string fromSelection:(nullable PDFSelection *)selection withOptions:(NSStringCompareOptions)options NS_SWIFT_NAME(findString(_:fromSelection:withOptions:));
@property(nonatomic, readonly) BOOL isFinding;
- (void)cancelFindString;
@property(nonatomic, readonly, nullable) PDFSelection *selectionForEntireDocument;
- (nullable PDFSelection *)selectionFromPage:(PDFPage *)startPage atPoint:(CGPoint)startPoint toPage:(PDFPage *)endPage atPoint:(CGPoint)endPoint;
- (nullable PDFSelection *)selectionFromPage:(PDFPage *)startPage
                                     atPoint:(CGPoint)startPoint
                                      toPage:(PDFPage *)endPage
                                     atPoint:(CGPoint)endPoint
                             withGranularity:(PDFSelectionGranularity)granularity;
- (nullable PDFSelection *)selectionFromPage:(PDFPage *)startPage atCharacterIndex:(NSUInteger)startCharacter toPage:(PDFPage *)endPage atCharacterIndex:(NSUInteger)endCharacter;
@end

@protocol PDFDocumentDelegate <NSObject>
@optional
- (void)documentDidUnlock:(NSNotification *)notification;
- (void)documentDidBeginDocumentFind:(NSNotification *)notification;
- (void)documentDidEndDocumentFind:(NSNotification *)notification;
- (void)documentDidBeginPageFind:(NSNotification *)notification;
- (void)documentDidEndPageFind:(NSNotification *)notification;
- (void)documentDidFindMatch:(NSNotification *)notification;
- (void)didMatchString:(PDFSelection *)instance;
- (Class)classForPage;
- (Class)classForAnnotationType:(NSString *)annotationType;
@end

// ---- A page ----
@interface PDFPage : NSObject <NSCopying>
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithImage:(UIImage *)image options:(NSDictionary<PDFPageImageInitializationOption, id> *)options NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithImage:(UIImage *)image;
@property(nonatomic, readonly, weak, nullable) PDFDocument *document;
@property(nonatomic, readonly, nullable) CGPDFPageRef pageRef;
@property(nonatomic, readonly, nullable) NSString *label;
- (CGRect)boundsForBox:(PDFDisplayBox)box;
- (void)setBounds:(CGRect)bounds forBox:(PDFDisplayBox)box;
@property(nonatomic) NSInteger rotation;
@property(nonatomic, readonly) NSArray<PDFAnnotation *> *annotations;
@property(nonatomic) BOOL displaysAnnotations;
- (void)addAnnotation:(PDFAnnotation *)annotation;
- (void)removeAnnotation:(PDFAnnotation *)annotation;
- (nullable PDFAnnotation *)annotationAtPoint:(CGPoint)point;
- (CGAffineTransform)transformForBox:(PDFDisplayBox)box;
- (void)drawWithBox:(PDFDisplayBox)box toContext:(CGContextRef)context;
- (void)transformContext:(CGContextRef)context forBox:(PDFDisplayBox)box;
- (UIImage *)thumbnailOfSize:(CGSize)size forBox:(PDFDisplayBox)box;
@property(nonatomic, readonly) NSUInteger numberOfCharacters;
@property(nonatomic, readonly, nullable) NSString *string;
@property(nonatomic, readonly, nullable) NSAttributedString *attributedString;
- (CGRect)characterBoundsAtIndex:(NSInteger)index;
- (NSInteger)characterIndexAtPoint:(CGPoint)point;
- (nullable PDFSelection *)selectionForRect:(CGRect)rect;
- (nullable PDFSelection *)selectionForWordAtPoint:(CGPoint)point;
- (nullable PDFSelection *)selectionForLineAtPoint:(CGPoint)point;
- (nullable PDFSelection *)selectionFromPoint:(CGPoint)startPoint toPoint:(CGPoint)endPoint;
- (nullable PDFSelection *)selectionForRange:(NSRange)range;
@property(nonatomic, readonly, nullable) NSData *dataRepresentation;
@end

@interface PDFSelection : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithDocument:(PDFDocument *)document NS_DESIGNATED_INITIALIZER;
@property(nonatomic, readonly) NSArray<PDFPage *> *pages;
@property(nonatomic, copy, nullable) UIColor *color;
@property(nonatomic, readonly, nullable) NSString *string;
@property(nonatomic, readonly, nullable) NSAttributedString *attributedString;
- (CGRect)boundsForPage:(PDFPage *)page;
- (NSUInteger)numberOfTextRangesOnPage:(PDFPage *)page;
- (NSRange)rangeAtIndex:(NSUInteger)index onPage:(PDFPage *)page;
- (NSArray<PDFSelection *> *)selectionsByLine;
- (void)addSelection:(PDFSelection *)selection;
- (void)addSelections:(NSArray<PDFSelection *> *)selections;
- (void)extendSelectionAtEnd:(NSInteger)succeed;
- (void)extendSelectionAtStart:(NSInteger)precede;
- (void)extendSelectionForLineBoundaries;
- (void)drawForPage:(PDFPage *)page active:(BOOL)active;
- (void)drawForPage:(PDFPage *)page withBox:(PDFDisplayBox)box active:(BOOL)active;
@end

// ---- Where to go and what to do ----
PDFKIT_EXTERN const CGFloat kPDFDestinationUnspecifiedValue;
@interface PDFDestination : NSObject <NSCopying>
- (instancetype)initWithPage:(PDFPage *)page atPoint:(CGPoint)point NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(page:at:));
@property(nonatomic, weak, readonly, nullable) PDFPage *page;
@property(nonatomic, readonly) CGPoint point;
@property(nonatomic) CGFloat zoom;
- (NSComparisonResult)compare:(PDFDestination *)destination;
@end

@interface PDFAction : NSObject <NSCopying>
@property(nonatomic, readonly) NSString *type;
@end
@interface PDFActionGoTo : PDFAction
- (instancetype)initWithDestination:(PDFDestination *)destination NS_DESIGNATED_INITIALIZER;
@property(nonatomic, strong) PDFDestination *destination;
@end
@interface PDFActionNamed : PDFAction
- (instancetype)initWithName:(PDFActionNamedName)name NS_DESIGNATED_INITIALIZER;
@property(nonatomic) PDFActionNamedName name;
@end
@interface PDFActionRemoteGoTo : PDFAction
- (instancetype)initWithPageIndex:(NSUInteger)pageIndex atPoint:(CGPoint)point fileURL:(NSURL *)url NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(pageIndex:at:fileURL:));
@property(nonatomic) NSUInteger pageIndex;
@property(nonatomic) CGPoint point;
@property(nonatomic, copy) NSURL *URL;
@end
@interface PDFActionResetForm : PDFAction
- (instancetype)init NS_DESIGNATED_INITIALIZER;
@property(nonatomic, copy, nullable) NSArray<NSString *> *fields;
@property(nonatomic) BOOL fieldsIncludedAreCleared;
@end
@interface PDFActionURL : PDFAction
- (instancetype)initWithURL:(NSURL *)url NS_DESIGNATED_INITIALIZER;
@property(nonatomic, copy, nullable) NSURL *URL;
@end

@interface PDFOutline : NSObject
- (instancetype)init NS_DESIGNATED_INITIALIZER;
@property(nonatomic, readonly, weak, nullable) PDFDocument *document;
@property(nonatomic, readonly, nullable) PDFOutline *parent;
@property(nonatomic, readonly) NSUInteger numberOfChildren;
@property(nonatomic, readonly) NSUInteger index;
- (nullable PDFOutline *)childAtIndex:(NSUInteger)index;
- (void)insertChild:(PDFOutline *)child atIndex:(NSUInteger)index;
- (void)removeFromParent;
@property(nonatomic, copy, nullable) NSString *label;
@property(nonatomic) BOOL isOpen;
@property(nonatomic, strong, nullable) PDFDestination *destination;
@property(nonatomic, strong, nullable) PDFAction *action;
@end

// ---- Annotations ----
@interface PDFBorder : NSObject <NSCopying, NSCoding>
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@property(nonatomic) PDFBorderStyle style;
@property(nonatomic) CGFloat lineWidth;
@property(nonatomic, copy, nullable) NSArray *dashPattern;
@property(nonatomic, readonly, copy) NSDictionary *borderKeyValues;
- (void)drawInRect:(CGRect)rect;
@end

@interface PDFAppearanceCharacteristics : NSObject <NSCopying>
@property(nonatomic) PDFWidgetControlType controlType;
@property(nonatomic, copy, nullable) UIColor *backgroundColor;
@property(nonatomic, copy, nullable) UIColor *borderColor;
@property(nonatomic) NSInteger rotation;
@property(nonatomic, copy, nullable) NSString *caption;
@property(nonatomic, copy, nullable) NSString *rolloverCaption;
@property(nonatomic, copy, nullable) NSString *downCaption;
@property(nonatomic, readonly, copy) NSDictionary *appearanceCharacteristicsKeyValues;
@end

@interface PDFAnnotation : NSObject <NSCopying, NSCoding>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithBounds:(CGRect)bounds forType:(PDFAnnotationSubtype)annotationType withProperties:(nullable NSDictionary *)properties NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@property(nonatomic, weak, nullable) PDFPage *page;
@property(nonatomic, copy, nullable) NSString *type;
@property(nonatomic) CGRect bounds;
@property(nonatomic) BOOL shouldDisplay;
@property(nonatomic) BOOL shouldPrint;
@property(nonatomic, copy, nullable) NSDate *modificationDate;
@property(nonatomic, copy, nullable) NSString *userName;
@property(nonatomic, strong, nullable) PDFAnnotation *popup;
@property(nonatomic, strong, nullable) PDFBorder *border;
@property(nonatomic, copy) UIColor *color;
@property(nonatomic, copy, nullable) NSString *contents;
@property(nonatomic, strong, nullable) PDFAction *action;
@property(nonatomic, readonly) BOOL hasAppearanceStream;
@property(nonatomic, getter=isHighlighted) BOOL highlighted;
- (void)drawWithBox:(PDFDisplayBox)box inContext:(CGContextRef)context;
- (BOOL)setValue:(id)value forAnnotationKey:(PDFAnnotationKey)key;
- (BOOL)setBoolean:(BOOL)value forAnnotationKey:(PDFAnnotationKey)key;
- (BOOL)setRect:(CGRect)value forAnnotationKey:(PDFAnnotationKey)key;
@property(nonatomic, readonly, copy) NSDictionary *annotationKeyValues;
- (nullable id)valueForAnnotationKey:(PDFAnnotationKey)key;
- (void)removeValueForAnnotationKey:(PDFAnnotationKey)key;
@end

@interface PDFAnnotation (PDFAnnotationUtilities)
@property(nonatomic, copy, nullable) UIFont *font;
@property(nonatomic, copy, nullable) UIColor *fontColor;
@property(nonatomic, copy, nullable) UIColor *interiorColor;
@property(nonatomic) NSTextAlignment alignment;
@property(nonatomic) CGPoint startPoint;
@property(nonatomic) CGPoint endPoint;
@property(nonatomic) PDFLineStyle startLineStyle;
@property(nonatomic) PDFLineStyle endLineStyle;
@property(nonatomic) PDFTextAnnotationIconType iconType;
@property(nonatomic, copy, nullable) NSArray<NSValue *> *quadrilateralPoints;
@property(nonatomic) PDFMarkupType markupType;
@property(nonatomic, copy) PDFAnnotationWidgetSubtype widgetFieldType;
@property(nonatomic) PDFWidgetControlType widgetControlType;
@property(nonatomic, getter=isMultiline) BOOL multiline;
@property(nonatomic, readonly) BOOL isPasswordField;
@property(nonatomic, getter=hasComb) BOOL comb;
@property(nonatomic) NSInteger maximumLength;
@property(nonatomic, copy, nullable) NSString *widgetStringValue;
@property(nonatomic, copy, nullable) NSString *widgetDefaultStringValue;
@property(nonatomic) BOOL allowsToggleToOff;
@property(nonatomic) BOOL radiosInUnison;
@property(nonatomic, getter=isReadOnly) BOOL readOnly;
@property(nonatomic, getter=isListChoice) BOOL listChoice;
@property(nonatomic, copy, nullable) NSArray<NSString *> *choices;
@property(nonatomic, copy, nullable) NSArray<NSString *> *values;
@property(nonatomic) PDFWidgetCellState buttonWidgetState;
@property(nonatomic, copy) NSString *buttonWidgetStateString;
@property(nonatomic, getter=isOpen) BOOL open;
@property(nonatomic, readonly, nullable) NSArray<UIBezierPath *> *paths;
- (void)addBezierPath:(UIBezierPath *)path;
- (void)removeBezierPath:(UIBezierPath *)path;
@property(nonatomic, strong, nullable) PDFDestination *destination;
@property(nonatomic, copy, nullable) NSURL *URL;
@property(nonatomic, copy, nullable) NSString *fieldName;
@property(nonatomic, copy, nullable) NSString *caption;
@property(nonatomic, copy, nullable) UIColor *backgroundColor;
@property(nonatomic, copy, nullable) NSString *stampName;
@property(nonatomic, readonly, getter=isActivatableTextField) BOOL activatableTextField;
+ (PDFLineStyle)lineStyleFromName:(NSString *)name;
+ (NSString *)nameForLineStyle:(PDFLineStyle)style;
@end

// ---- The view ----
PDFKIT_EXTERN NSNotificationName const PDFViewChangedHistoryNotification, PDFViewDocumentChangedNotification, PDFViewPageChangedNotification, PDFViewScaleChangedNotification,
    PDFViewAnnotationHitNotification, PDFViewAnnotationWillHitNotification, PDFViewCopyPermissionNotification, PDFViewPrintPermissionNotification, PDFViewSelectionChangedNotification,
    PDFViewDisplayModeChangedNotification, PDFViewDisplayBoxChangedNotification, PDFViewVisiblePagesChangedNotification;

UIKIT_EXTERN API_AVAILABLE(ios(11.0)) @interface PDFView : UIView <UIGestureRecognizerDelegate>
@property(nonatomic, strong, nullable) PDFDocument *document;
@property(nonatomic, readonly) BOOL canGoToFirstPage;
- (IBAction)goToFirstPage:(nullable id)sender;
@property(nonatomic, readonly) BOOL canGoToLastPage;
- (IBAction)goToLastPage:(nullable id)sender;
@property(nonatomic, readonly) BOOL canGoToNextPage;
- (IBAction)goToNextPage:(nullable id)sender;
@property(nonatomic, readonly) BOOL canGoToPreviousPage;
- (IBAction)goToPreviousPage:(nullable id)sender;
@property(nonatomic, readonly) BOOL canGoBack;
- (IBAction)goBack:(nullable id)sender;
@property(nonatomic, readonly) BOOL canGoForward;
- (IBAction)goForward:(nullable id)sender;
@property(nonatomic, readonly, nullable) PDFPage *currentPage;
- (void)goToPage:(PDFPage *)page;
@property(nonatomic, readonly, nullable) PDFDestination *currentDestination;
- (void)goToDestination:(PDFDestination *)destination;
- (void)goToSelection:(PDFSelection *)selection;
- (void)goToRect:(CGRect)rect onPage:(PDFPage *)page;
@property(nonatomic) PDFDisplayMode displayMode;
@property(nonatomic) PDFDisplayDirection displayDirection;
@property(nonatomic) BOOL displaysPageBreaks;
@property(nonatomic) UIEdgeInsets pageBreakMargins;
@property(nonatomic) PDFDisplayBox displayBox;
@property(nonatomic) BOOL displaysAsBook;
@property(nonatomic) BOOL displaysRTL;
@property(nonatomic, strong, null_resettable) UIColor *backgroundColor;
@property(nonatomic) PDFInterpolationQuality interpolationQuality;
@property(nonatomic, setter=enablePageShadows:) BOOL pageShadowsEnabled;
- (void)usePageViewController:(BOOL)enable withViewOptions:(nullable NSDictionary *)viewOptions;
@property(nonatomic, readonly) BOOL isUsingPageViewController;
@property(nonatomic, weak, nullable) id<PDFViewDelegate> delegate;
@property(nonatomic) CGFloat scaleFactor;
@property(nonatomic) CGFloat minScaleFactor;
@property(nonatomic) CGFloat maxScaleFactor;
@property(nonatomic) BOOL autoScales;
@property(nonatomic, readonly) CGFloat scaleFactorForSizeToFit;
- (IBAction)zoomIn:(nullable id)sender;
@property(nonatomic, readonly) BOOL canZoomIn;
- (IBAction)zoomOut:(nullable id)sender;
@property(nonatomic, readonly) BOOL canZoomOut;
- (PDFAreaOfInterest)areaOfInterestForPoint:(CGPoint)cursorLocation;
- (PDFAreaOfInterest)areaOfInterestForMouse:(UIEvent *)event;
- (void)performAction:(PDFAction *)action;
@property(nonatomic, strong, nullable) PDFSelection *currentSelection;
- (void)setCurrentSelection:(nullable PDFSelection *)selection animate:(BOOL)animate;
- (void)clearSelection;
- (IBAction)selectAll:(nullable id)sender;
- (IBAction)scrollSelectionToVisible:(nullable id)sender;
@property(nonatomic, copy, nullable) NSArray<PDFSelection *> *highlightedSelections;
- (void)drawPage:(PDFPage *)page toContext:(CGContextRef)context;
- (void)drawPagePost:(PDFPage *)page toContext:(CGContextRef)context;
- (IBAction)copy:(nullable id)sender;
- (nullable PDFPage *)pageForPoint:(CGPoint)point nearest:(BOOL)nearest;
- (CGPoint)convertPoint:(CGPoint)point toPage:(PDFPage *)page;
- (CGRect)convertRect:(CGRect)rect toPage:(PDFPage *)page;
- (CGPoint)convertPoint:(CGPoint)point fromPage:(PDFPage *)page;
- (CGRect)convertRect:(CGRect)rect fromPage:(PDFPage *)page;
@property(nonatomic, readonly, nullable) UIView *documentView;
- (void)layoutDocumentView;
- (void)annotationsChangedOnPage:(PDFPage *)page;
- (CGSize)rowSizeForPage:(PDFPage *)page;
@property(nonatomic) BOOL enableDataDetectors;
@property(nonatomic, readonly) NSArray<PDFPage *> *visiblePages;
@property(nonatomic, weak, nullable) id<PDFPageOverlayViewProvider> pageOverlayViewProvider API_AVAILABLE(ios(16.0));
@property(nonatomic, getter=isInMarkupMode) BOOL inMarkupMode API_AVAILABLE(ios(16.0));
@property(nonatomic, readonly) UIFindInteraction *findInteraction API_AVAILABLE(ios(16.0));
@property(nonatomic, getter=isFindInteractionEnabled) BOOL findInteractionEnabled API_AVAILABLE(ios(16.0));
@end

@protocol PDFViewDelegate <NSObject>
@optional
- (void)PDFViewWillClickOnLink:(PDFView *)sender withURL:(NSURL *)url;
- (UIViewController *)PDFViewParentViewController;
- (void)PDFViewPerformFind:(PDFView *)sender;
- (void)PDFViewPerformGoToPage:(PDFView *)sender;
- (void)PDFViewOpenPDF:(PDFView *)sender forRemoteGoToAction:(PDFActionRemoteGoTo *)action;
@end

API_AVAILABLE(ios(16.0)) @protocol PDFPageOverlayViewProvider <NSObject>
- (nullable UIView *)pdfView:(PDFView *)view overlayViewForPage:(PDFPage *)page;
@optional
- (void)pdfView:(PDFView *)pdfView willDisplayOverlayView:(UIView *)overlayView forPage:(PDFPage *)page;
- (void)pdfView:(PDFView *)pdfView willEndDisplayingOverlayView:(UIView *)overlayView forPage:(PDFPage *)page;
@end

PDFKIT_EXTERN NSString *const PDFThumbnailViewDocumentEditedNotification;
@interface PDFThumbnailView : UIView <UIGestureRecognizerDelegate>
@property(nonatomic, weak, nullable) PDFView *PDFView NS_SWIFT_NAME(pdfView);
@property(nonatomic, copy, nullable) UIColor *backgroundColor;
@property(nonatomic, readonly, strong, nullable) NSArray<PDFPage *> *selectedPages;
@property(nonatomic) CGSize thumbnailSize;
@property(nonatomic) PDFThumbnailLayoutMode layoutMode;
@property(nonatomic) UIEdgeInsets contentInset;
@end
NS_ASSUME_NONNULL_END
#endif
