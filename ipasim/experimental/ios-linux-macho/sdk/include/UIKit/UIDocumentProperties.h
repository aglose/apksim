// What the title menu of a navigation item says about the document (iOS 16).
#ifndef APX_UIDOCUMENTPROPERTIES_H
#define APX_UIDOCUMENTPROPERTIES_H
#import <UIKit/UIDragAndDrop.h>
NS_ASSUME_NONNULL_BEGIN
@class LPLinkMetadata, UIActivityViewController;
NS_SWIFT_UI_ACTOR
@interface UIDocumentProperties : NSObject
- (instancetype)initWithURL:(NSURL *)url;
- (instancetype)initWithMetadata:(LPLinkMetadata *)metadata;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (nonatomic, strong) LPLinkMetadata *metadata;
@property (nonatomic, copy, nullable) NSArray<UIDragItem *> * (^dragItemsProvider)(id<UIDragSession> session);
@property (nonatomic, copy, nullable) UIActivityViewController * (^activityViewControllerProvider)(void);
@property (nonatomic) BOOL wantsIconRepresentation;
// SwiftUI's own way to share, which takes time to make the items: instead of the provider's sheet.
@property (nonatomic, copy, nullable) void (^_apxShares)(UIView *source);
@end
NS_ASSUME_NONNULL_END
#endif
