// From the public documentation (frameworks/System/LinkPresentation).
#ifndef LINKPRESENTATION_H
#define LINKPRESENTATION_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class LPMetadataProvider, LPLinkMetadata, LPLinkView;

FOUNDATION_EXPORT NSErrorDomain const LPErrorDomain;
typedef NS_ERROR_ENUM(LPErrorDomain, LPErrorCode) {
  LPErrorUnknown = 1, LPErrorMetadataFetchFailed, LPErrorMetadataFetchCancelled, LPErrorMetadataFetchTimedOut,
  LPErrorMetadataFetchNotAllowed,
} NS_SWIFT_NAME(LPError);

@interface LPMetadataProvider : NSObject
- (void)startFetchingMetadataForURL:(NSURL *)URL
    completionHandler:(void (^)(LPLinkMetadata *_Nullable metadata, NSError *_Nullable error))completionHandler;
- (void)cancel;
@property (nonatomic) BOOL shouldFetchSubresources;
@property (nonatomic) NSTimeInterval timeout;
- (void)startFetchingMetadataForRequest:(NSURLRequest *)request
    completionHandler:(void (^)(LPLinkMetadata *_Nullable metadata, NSError *_Nullable error))completionHandler;
@end

@interface LPLinkMetadata : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, retain, nullable) NSURL *URL;
@property (nonatomic, retain, nullable) NSURL *originalURL;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, retain, nullable) NSItemProvider *iconProvider;
@property (nonatomic, retain, nullable) NSItemProvider *imageProvider;
@property (nonatomic, retain, nullable) NSURL *remoteVideoURL;
@property (nonatomic, retain, nullable) NSItemProvider *videoProvider;
@end

NS_SWIFT_UI_ACTOR
@interface LPLinkView : UIView
- (instancetype)initWithMetadata:(LPLinkMetadata *)metadata NS_SWIFT_NAME(init(metadata:));
- (instancetype)initWithURL:(NSURL *)URL NS_SWIFT_NAME(init(url:));
@property (nonatomic, copy) LPLinkMetadata *metadata;
@end

NS_ASSUME_NONNULL_END
#endif
