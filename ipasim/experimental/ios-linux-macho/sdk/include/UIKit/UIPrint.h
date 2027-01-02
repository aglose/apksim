// Printing, from the public documentation. There is no printer: what an app prints becomes a PDF in its container.
#ifndef APX_UIPRINT_H
#define APX_UIPRINT_H
#import <UIKit/NSText.h>
#import <UIKit/UIView.h>
@class UIPrinter, UIPrintInfo, UIPrintPaper, UIPrintFormatter, UIPrintPageRenderer, UIPrintInteractionController, UIPrinterPickerController,
    UIViewController, UIBarButtonItem, UIFont, UIColor;
NS_ASSUME_NONNULL_BEGIN
UIKIT_EXTERN NSErrorDomain const UIPrintErrorDomain;
typedef NS_ERROR_ENUM(UIPrintErrorDomain, UIPrintErrorCode) {
  UIPrintingNotAvailableError NS_SWIFT_NAME(notAvailable) = 1, UIPrintNoContentError NS_SWIFT_NAME(noContent),
  UIPrintUnknownImageFormatError NS_SWIFT_NAME(unknownImageFormat), UIPrintJobFailedError NS_SWIFT_NAME(jobFailed),
} NS_SWIFT_NAME(UIPrintError);
typedef NS_ENUM(NSInteger, UIPrinterCutterBehavior) {
  UIPrinterCutterBehaviorNoCut, UIPrinterCutterBehaviorPrinterDefault, UIPrinterCutterBehaviorCutAfterEachPage,
  UIPrinterCutterBehaviorCutAfterEachCopy, UIPrinterCutterBehaviorCutAfterEachJob,
} NS_SWIFT_NAME(UIPrinter.CutterBehavior);
typedef NS_ENUM(NSInteger, UIPrintRenderingQuality) { UIPrintRenderingQualityBest, UIPrintRenderingQualityResponsive };
typedef NS_OPTIONS(NSInteger, UIPrinterJobTypes) {
  UIPrinterJobTypeUnknown = 0, UIPrinterJobTypeDocument = 1 << 0, UIPrinterJobTypeEnvelope = 1 << 1, UIPrinterJobTypeLabel = 1 << 2,
  UIPrinterJobTypePhoto = 1 << 3, UIPrinterJobTypeReceipt = 1 << 4, UIPrinterJobTypeRoll = 1 << 5, UIPrinterJobTypeLargeFormat = 1 << 6,
  UIPrinterJobTypePostcard = 1 << 7,
} NS_SWIFT_NAME(UIPrinter.JobTypes);
typedef NS_ENUM(NSInteger, UIPrintInfoOutputType) {
  UIPrintInfoOutputGeneral, UIPrintInfoOutputPhoto, UIPrintInfoOutputGrayscale, UIPrintInfoOutputPhotoGrayscale,
} NS_SWIFT_NAME(UIPrintInfo.OutputType);
typedef NS_ENUM(NSInteger, UIPrintInfoOrientation) {
  UIPrintInfoOrientationPortrait, UIPrintInfoOrientationLandscape,
} NS_SWIFT_NAME(UIPrintInfo.Orientation);
typedef NS_ENUM(NSInteger, UIPrintInfoDuplex) {
  UIPrintInfoDuplexNone, UIPrintInfoDuplexLongEdge, UIPrintInfoDuplexShortEdge,
} NS_SWIFT_NAME(UIPrintInfo.Duplex);
typedef void (^UIPrintInteractionCompletionHandler)(UIPrintInteractionController *printInteractionController, BOOL completed,
                                                    NSError *_Nullable error) NS_SWIFT_NAME(UIPrintInteractionController.CompletionHandler);
typedef void (^UIPrinterPickerCompletionHandler)(UIPrinterPickerController *printerPickerController, BOOL userDidSelect,
                                                 NSError *_Nullable error) NS_SWIFT_NAME(UIPrinterPickerController.CompletionHandler);
@protocol UIPrintInteractionControllerDelegate, UIPrinterPickerControllerDelegate;

// A printer that an extension of the app knows. The picker lists it; nothing can be printed on it.
NS_SWIFT_UI_ACTOR
@interface UIPrinterDestination : NSObject <NSSecureCoding>
@property (copy, readwrite) NSURL *URL NS_SWIFT_NAME(url);
@property (copy, readwrite, nullable) NSString *displayName;
@property (copy, readwrite, nullable) NSData *txtRecord;
- (instancetype)initWithURL:(NSURL *)url NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(url:));
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@end
NS_SWIFT_UI_ACTOR
@interface UIPrintServiceExtension : NSObject
- (NSArray<UIPrinterDestination *> *)printerDestinationsForPrintInfo:(UIPrintInfo *)printInfo NS_SWIFT_NAME(printerDestinations(for:));
@end
NS_SWIFT_UI_ACTOR
@interface UIPrinterPickerController : NSObject
+ (UIPrinterPickerController *)printerPickerControllerWithInitiallySelectedPrinter:(nullable UIPrinter *)printer;
@property (nonatomic, weak, nullable) id<UIPrinterPickerControllerDelegate> delegate;
- (BOOL)presentAnimated:(BOOL)animated completionHandler:(nullable UIPrinterPickerCompletionHandler)completion;
- (BOOL)presentFromBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated
    completionHandler:(nullable UIPrinterPickerCompletionHandler)completion;
- (BOOL)presentFromRect:(CGRect)rect inView:(UIView *)view animated:(BOOL)animated
    completionHandler:(nullable UIPrinterPickerCompletionHandler)completion;
- (void)dismissAnimated:(BOOL)animated;
@property (nonatomic, readonly, nullable) UIPrinter *selectedPrinter;
@end

NS_SWIFT_UI_ACTOR
@protocol UIPrinterPickerControllerDelegate <NSObject>
@optional
- (BOOL)printerPickerController:(UIPrinterPickerController *)printerPickerController shouldShowPrinter:(UIPrinter *)printer;
- (void)printerPickerControllerDidSelectPrinter:(UIPrinterPickerController *)printerPickerController;
- (nullable UIViewController *)printerPickerControllerParentViewController:(UIPrinterPickerController *)printerPickerController;
- (void)printerPickerControllerWillPresent:(UIPrinterPickerController *)printerPickerController;
- (void)printerPickerControllerDidPresent:(UIPrinterPickerController *)printerPickerController;
- (void)printerPickerControllerWillDismiss:(UIPrinterPickerController *)printerPickerController;
- (void)printerPickerControllerDidDismiss:(UIPrinterPickerController *)printerPickerController;
@end

NS_SWIFT_UI_ACTOR
@interface UIPrintInteractionController : NSObject
@property (class, nonatomic, readonly) UIPrintInteractionController *sharedPrintController NS_SWIFT_NAME(shared);
@property (nonatomic, weak, nullable) id<UIPrintInteractionControllerDelegate> delegate;
@property (class, nonatomic, readonly, getter=isPrintingAvailable) BOOL printingAvailable;
+ (BOOL)canPrintData:(NSData *)data;
+ (BOOL)canPrintURL:(NSURL *)url;
@property (class, nonatomic, readonly) NSSet<NSString *> *printableUTIs;
@property (nonatomic, copy, nullable) id printingItem;
@property (nonatomic, copy, nullable) NSArray *printingItems;
@property (nonatomic, strong, nullable) UIPrintPageRenderer *printPageRenderer;
@property (nonatomic, strong, nullable) UIPrintFormatter *printFormatter;
- (BOOL)presentAnimated:(BOOL)animated completionHandler:(nullable UIPrintInteractionCompletionHandler)completion;
- (BOOL)presentFromBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated
    completionHandler:(nullable UIPrintInteractionCompletionHandler)completion;
- (BOOL)presentFromRect:(CGRect)rect inView:(UIView *)view animated:(BOOL)animated
    completionHandler:(nullable UIPrintInteractionCompletionHandler)completion;
- (void)dismissAnimated:(BOOL)animated;
- (BOOL)printToPrinter:(UIPrinter *)printer completionHandler:(nullable UIPrintInteractionCompletionHandler)completion;
@property (nonatomic, strong, nullable) UIPrintInfo *printInfo;
@property (nonatomic, readonly, nullable) UIPrintPaper *printPaper;
@property (nonatomic) BOOL showsNumberOfCopies;
@property (nonatomic) BOOL showsPaperSelectionForLoadedPapers;
@property (nonatomic) BOOL showsPaperOrientation;
@property (nonatomic) BOOL showsPageRange;
@end

NS_SWIFT_UI_ACTOR
@protocol UIPrintInteractionControllerDelegate <NSObject>
@optional
- (nullable UIViewController *)printInteractionControllerParentViewController:(UIPrintInteractionController *)printInteractionController;
- (UIPrintPaper *)printInteractionController:(UIPrintInteractionController *)printInteractionController
    choosePaper:(NSArray<UIPrintPaper *> *)paperList;
- (CGFloat)printInteractionController:(UIPrintInteractionController *)printInteractionController
    cutLengthForPaper:(UIPrintPaper *)paper;
- (UIPrinterCutterBehavior)printInteractionController:(UIPrintInteractionController *)printInteractionController
    chooseCutterBehavior:(NSArray<NSNumber *> *)availableBehaviors;
- (void)printInteractionControllerWillPresentPrinterOptions:(UIPrintInteractionController *)printInteractionController;
- (void)printInteractionControllerDidPresentPrinterOptions:(UIPrintInteractionController *)printInteractionController;
- (void)printInteractionControllerWillDismissPrinterOptions:(UIPrintInteractionController *)printInteractionController;
- (void)printInteractionControllerDidDismissPrinterOptions:(UIPrintInteractionController *)printInteractionController;
- (void)printInteractionControllerWillStartJob:(UIPrintInteractionController *)printInteractionController;
- (void)printInteractionControllerDidFinishJob:(UIPrintInteractionController *)printInteractionController;
@end

NS_SWIFT_UI_ACTOR
@interface UIPrintPageRenderer : NSObject
@property (nonatomic, readonly) NSInteger numberOfPages;
@property (nonatomic, readonly) CGRect paperRect;
@property (nonatomic, readonly) CGRect printableRect;
@property (nonatomic) CGFloat headerHeight;
@property (nonatomic) CGFloat footerHeight;
- (void)addPrintFormatter:(UIPrintFormatter *)formatter startingAtPageAtIndex:(NSInteger)pageIndex;
- (nullable NSArray<UIPrintFormatter *> *)printFormattersForPageAtIndex:(NSInteger)pageIndex;
@property (copy, nullable) NSArray<UIPrintFormatter *> *printFormatters;
- (void)prepareForDrawingPages:(NSRange)range;
- (void)drawPageAtIndex:(NSInteger)pageIndex inRect:(CGRect)printableRect;
- (void)drawHeaderForPageAtIndex:(NSInteger)pageIndex inRect:(CGRect)headerRect;
- (void)drawContentForPageAtIndex:(NSInteger)pageIndex inRect:(CGRect)contentRect;
- (void)drawPrintFormatter:(UIPrintFormatter *)printFormatter forPageAtIndex:(NSInteger)pageIndex;
- (void)drawFooterForPageAtIndex:(NSInteger)pageIndex inRect:(CGRect)footerRect;
- (UIPrintRenderingQuality)currentRenderingQualityForRequestedRenderingQuality:(UIPrintRenderingQuality)requestedRenderingQuality;
@end

NS_SWIFT_UI_ACTOR
@interface UIPrinter : NSObject
+ (UIPrinter *)printerWithURL:(NSURL *)url;
@property (copy, readonly) NSURL *URL;
@property (copy, readonly) NSString *displayName;
@property (copy, readonly, nullable) NSString *displayLocation;
@property (copy, readonly, nullable) NSString *makeAndModel;
@property (readonly) UIPrinterJobTypes supportedJobTypes;
@property (readonly) BOOL supportsColor;
@property (readonly) BOOL supportsDuplex;
- (void)contactPrinter:(nullable void (^)(BOOL available))completionHandler;
@end

NS_SWIFT_UI_ACTOR
@interface UIPrintInfo : NSObject <NSCopying, NSCoding>
+ (UIPrintInfo *)printInfo;
+ (UIPrintInfo *)printInfoWithDictionary:(nullable NSDictionary *)dictionary;
@property (nonatomic, readonly) NSDictionary *dictionaryRepresentation;
@property (nonatomic) UIPrintInfoDuplex duplex;
@property (nonatomic, copy) NSString *jobName;
@property (nonatomic) UIPrintInfoOrientation orientation;
@property (nonatomic) UIPrintInfoOutputType outputType;
@property (nonatomic, copy, nullable) NSString *printerID;
@end

@interface UIPrintPaper : NSObject
@property (readonly) CGSize paperSize;
@property (readonly) CGRect printableRect;
+ (UIPrintPaper *)bestPaperForPageSize:(CGSize)contentSize withPapersFromArray:(NSArray<UIPrintPaper *> *)paperList;
- (CGRect)printRect;
@end

NS_SWIFT_UI_ACTOR
@interface UIPrintFormatter : NSObject <NSCopying>
@property (nonatomic) UIEdgeInsets perPageContentInsets;
@property (nonatomic) CGFloat maximumContentHeight;
@property (nonatomic) CGFloat maximumContentWidth;
@property (nonatomic) UIEdgeInsets contentInsets;
@property (nonatomic) NSInteger startPage;
@property (nonatomic, readonly) NSInteger pageCount;
- (void)drawInRect:(CGRect)rect forPageAtIndex:(NSInteger)pageIndex;
- (CGRect)rectForPageAtIndex:(NSInteger)pageIndex;
- (void)removeFromPrintPageRenderer;
@property (nonatomic, weak, readonly, nullable) UIPrintPageRenderer *printPageRenderer;
@property (nonatomic, readonly) BOOL requiresMainThread;
@end

NS_SWIFT_UI_ACTOR
@interface UIViewPrintFormatter : UIPrintFormatter
@property (nonatomic, readonly) UIView *view;
@end

NS_SWIFT_UI_ACTOR
@interface UISimpleTextPrintFormatter : UIPrintFormatter
- (instancetype)initWithAttributedText:(NSAttributedString *)attributedText;
- (instancetype)initWithText:(NSString *)text;
@property (nonatomic, copy, nullable) NSAttributedString *attributedText;
@property (nonatomic, copy, nullable) NSString *text;
@property (nonatomic, strong, nullable) UIFont *font;
@property (nonatomic, strong, nullable) UIColor *color;
@property (nonatomic) NSTextAlignment textAlignment;
@end

NS_SWIFT_UI_ACTOR
@interface UIMarkupTextPrintFormatter : UIPrintFormatter
- (instancetype)initWithMarkupText:(NSString *)markupText;
@property (nonatomic, copy, nullable) NSString *markupText;
@end

@interface UIView (UIPrintFormatter)
- (UIViewPrintFormatter *)viewPrintFormatter;
@end
NS_ASSUME_NONNULL_END
#endif
