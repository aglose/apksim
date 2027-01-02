#ifndef APX_UIEVENTATTRIBUTION_H
#define APX_UIEVENTATTRIBUTION_H
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
// The source of a click on an advertisement. Nobody measures such clicks here, and nothing is sent.
NS_SWIFT_SENDABLE
@interface UIEventAttribution : NSObject <NSCopying>
- (instancetype)initWithSourceIdentifier:(uint8_t)sourceIdentifier
                          destinationURL:(NSURL *)destinationURL
                       sourceDescription:(NSString *)sourceDescription
                               purchaser:(NSString *)purchaser NS_DESIGNATED_INITIALIZER;
@property(nonatomic, assign, readonly) uint8_t sourceIdentifier;
@property(nonatomic, copy, readonly) NSURL *destinationURL;
@property(nonatomic, copy, readonly, nullable) NSURL *reportEndpoint;
@property(nonatomic, copy, readonly) NSString *sourceDescription;
@property(nonatomic, copy, readonly) NSString *purchaser;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR
@interface UIEventAttributionView : UIView
@end
NS_ASSUME_NONNULL_END
#endif
