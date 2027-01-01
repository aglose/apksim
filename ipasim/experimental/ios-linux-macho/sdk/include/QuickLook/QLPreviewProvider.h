// What a preview extension implements. QLPreviewController runs the one in the app's own PlugIns folder for the types that it names.
#ifndef APX_QLPREVIEWPROVIDER_H
#define APX_QLPREVIEWPROVIDER_H
#import <QuickLook/QuickLook.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
NS_ASSUME_NONNULL_BEGIN
@class PDFDocument, QLPreviewReply;
@interface QLFilePreviewRequest : NSObject
@property (nonatomic, readonly) NSURL *fileURL;
@end
@interface QLPreviewReplyAttachment : NSObject
- (instancetype)initWithData:(NSData *)data contentType:(UTType *)contentType;
@property (readonly) NSData *data;
@property (readonly) UTType *contentType;
@end
@interface QLPreviewReply : NSObject
- (instancetype)initWithContextSize:(CGSize)contextSize isBitmap:(BOOL)isBitmap
    drawingBlock:(BOOL (^)(CGContextRef context, QLPreviewReply *reply, NSError **error))drawingBlock NS_SWIFT_NAME(init(contextSize:isBitmap:drawUsing:));
- (instancetype)initWithFileURL:(NSURL *)fileURL;
- (instancetype)initWithDataOfContentType:(UTType *)contentType contentSize:(CGSize)contentSize
    dataCreationBlock:(NSData *_Nullable (^)(QLPreviewReply *reply, NSError **error))dataCreationBlock
    NS_SWIFT_NAME(init(dataOfContentType:contentSize:createDataUsing:));
- (instancetype)initForPDFWithPageSize:(CGSize)defaultPageSize
    documentCreationBlock:(PDFDocument *_Nullable (^)(QLPreviewReply *reply, NSError **error))documentCreationBlock
    NS_SWIFT_NAME(init(forPDFWithPageSize:createDocumentUsing:));
@property NSStringEncoding stringEncoding;
@property (copy) NSDictionary<NSString *, QLPreviewReplyAttachment *> *attachments;
@property (copy) NSString *title;
@end
@protocol QLPreviewingController <NSObject>
@optional
- (void)preparePreviewOfFileAtURL:(NSURL *)url completionHandler:(void (^)(NSError *_Nullable))handler NS_SWIFT_NAME(preparePreviewOfFile(at:completionHandler:));
- (void)preparePreviewOfSearchableItemWithIdentifier:(NSString *)identifier queryString:(nullable NSString *)queryString
    completionHandler:(void (^)(NSError *_Nullable))handler NS_SWIFT_NAME(preparePreviewOfSearchableItem(identifier:queryString:completionHandler:));
- (void)providePreviewForFileRequest:(QLFilePreviewRequest *)request
    completionHandler:(void (^)(QLPreviewReply *_Nullable reply, NSError *_Nullable error))handler NS_SWIFT_NAME(providePreview(for:completionHandler:));
@end
@interface QLPreviewProvider : NSObject  // the superclass of a provider that gives data and no view
@end

@interface QLPreviewSceneOptions : NSObject
@property (nonatomic) NSInteger initialPreviewIndex;
@end
NS_SWIFT_UI_ACTOR
@interface QLPreviewSceneActivationConfiguration : UIWindowSceneActivationConfiguration  // there is one window: UIKit runs no such configuration
- (instancetype)initWithItemsAtURLs:(NSArray<NSURL *> *)urls options:(nullable QLPreviewSceneOptions *)options NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithUserActivity:(NSUserActivity *)userActivity NS_UNAVAILABLE;
@end
NS_ASSUME_NONNULL_END
#endif
