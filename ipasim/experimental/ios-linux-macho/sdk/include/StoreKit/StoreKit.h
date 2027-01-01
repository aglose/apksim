#ifndef APX_STOREKIT_H
#define APX_STOREKIT_H
#import <UIKit/UIKit.h>
// A store without products: requests answer that every identifier is invalid, and payments fail.
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const SKErrorDomain;
typedef NS_ENUM(NSInteger, SKErrorCode) {
  SKErrorUnknown,
  SKErrorClientInvalid,
  SKErrorPaymentCancelled,
  SKErrorPaymentInvalid,
  SKErrorPaymentNotAllowed,
  SKErrorStoreProductNotAvailable,
  SKErrorCloudServicePermissionDenied,
  SKErrorCloudServiceNetworkConnectionFailed,
  SKErrorCloudServiceRevoked,
};
// Metadata supplied by the store. The runner does not vend products or offers.
typedef NS_ENUM(NSUInteger, SKProductPeriodUnit) {
  SKProductPeriodUnitDay, SKProductPeriodUnitWeek, SKProductPeriodUnitMonth, SKProductPeriodUnitYear
} NS_SWIFT_NAME(SKProduct.PeriodUnit);
typedef NS_ENUM(NSUInteger, SKProductDiscountType) {
  SKProductDiscountTypeIntroductory, SKProductDiscountTypeSubscription
} NS_SWIFT_NAME(SKProductDiscount.Type);
typedef NS_ENUM(NSUInteger, SKProductDiscountPaymentMode) {
  SKProductDiscountPaymentModePayAsYouGo, SKProductDiscountPaymentModePayUpFront, SKProductDiscountPaymentModeFreeTrial
} NS_SWIFT_NAME(SKProductDiscount.PaymentMode);
@interface SKProductSubscriptionPeriod : NSObject
@property (nonatomic, readonly) NSUInteger numberOfUnits;
@property (nonatomic, readonly) SKProductPeriodUnit unit;
@end
@interface SKProductDiscount : NSObject
@property (nonatomic, readonly, nullable) NSString *identifier;
@property (nonatomic, readonly) SKProductDiscountType type;
@property (nonatomic, readonly) NSDecimalNumber *price;
@property (nonatomic, readonly) NSLocale *priceLocale;
@property (nonatomic, readonly) SKProductDiscountPaymentMode paymentMode;
@property (nonatomic, readonly) NSUInteger numberOfPeriods;
@property (nonatomic, readonly) SKProductSubscriptionPeriod *subscriptionPeriod;
@end
@interface SKProduct : NSObject
@property (nonatomic, readonly, nullable) SKProductSubscriptionPeriod *subscriptionPeriod;
@property (nonatomic, readonly, nullable) NSString *subscriptionGroupIdentifier;
@property (nonatomic, readonly, nullable) SKProductDiscount *introductoryPrice;
@property (nonatomic, readonly) NSArray<SKProductDiscount *> *discounts;
@property (nonatomic, readonly) NSString *localizedDescription;
@property (nonatomic, readonly) NSString *localizedTitle;
@property (nonatomic, readonly) NSDecimalNumber *price;
@property (nonatomic, readonly) NSLocale *priceLocale;
@property (nonatomic, readonly) NSString *productIdentifier;
@end
@class SKRequest, SKProductsRequest;
@protocol SKRequestDelegate <NSObject>
@optional
- (void)requestDidFinish:(SKRequest *)request;
- (void)request:(SKRequest *)request didFailWithError:(NSError *)error;
@end
@interface SKRequest : NSObject
@property (nonatomic, weak, nullable) id<SKRequestDelegate> delegate;
- (void)start;
- (void)cancel;
@end
@interface SKProductsResponse : NSObject
@property (nonatomic, readonly) NSArray<SKProduct *> *products;
@property (nonatomic, readonly) NSArray<NSString *> *invalidProductIdentifiers;
@end
@protocol SKProductsRequestDelegate <SKRequestDelegate>
@required
- (void)productsRequest:(SKProductsRequest *)request didReceiveResponse:(SKProductsResponse *)response;
@end
@interface SKProductsRequest : SKRequest
- (instancetype)initWithProductIdentifiers:(NSSet<NSString *> *)productIdentifiers;
@property (nonatomic, weak, nullable) id<SKProductsRequestDelegate> delegate;
@end
@interface SKReceiptRefreshRequest : SKRequest
- (instancetype)initWithReceiptProperties:(nullable NSDictionary<NSString *, id> *)properties;
@end
@interface SKPaymentDiscount : NSObject <NSCopying>
- (instancetype)initWithIdentifier:(NSString *)identifier keyIdentifier:(NSString *)keyIdentifier
                             nonce:(NSUUID *)nonce signature:(NSString *)signature timestamp:(NSNumber *)timestamp;
@property (nonatomic, copy, readonly) NSString *identifier, *keyIdentifier, *signature;
@property (nonatomic, copy, readonly) NSUUID *nonce;
@property (nonatomic, copy, readonly) NSNumber *timestamp;
@end
@interface SKPayment : NSObject <NSCopying, NSMutableCopying>
@property (nonatomic, copy, readonly, nullable) SKPaymentDiscount *paymentDiscount;
+ (instancetype)paymentWithProduct:(SKProduct *)product;
@property (nonatomic, copy, readonly) NSString *productIdentifier;
@property (nonatomic, copy, readonly, nullable) NSString *applicationUsername;
@property (nonatomic, readonly) NSInteger quantity;
@end
@interface SKMutablePayment : SKPayment
@property (nonatomic, copy, nullable) SKPaymentDiscount *paymentDiscount;
@property (nonatomic, copy) NSString *productIdentifier;
@property (nonatomic, copy, nullable) NSString *applicationUsername;
@property (nonatomic) NSInteger quantity;
@end
typedef NS_ENUM(NSInteger, SKPaymentTransactionState) {
  SKPaymentTransactionStatePurchasing,
  SKPaymentTransactionStatePurchased,
  SKPaymentTransactionStateFailed,
  SKPaymentTransactionStateRestored,
  SKPaymentTransactionStateDeferred,
};
@interface SKPaymentTransaction : NSObject
@property (nonatomic, readonly, nullable) NSError *error;
@property (nonatomic, readonly, nullable) SKPaymentTransaction *originalTransaction;
@property (nonatomic, readonly) SKPayment *payment;
@property (nonatomic, readonly, nullable) NSDate *transactionDate;
@property (nonatomic, readonly, nullable) NSString *transactionIdentifier;
@property (nonatomic, readonly) SKPaymentTransactionState transactionState;
@end
@class SKPaymentQueue;
@protocol SKPaymentTransactionObserver <NSObject>
@required
- (void)paymentQueue:(SKPaymentQueue *)queue updatedTransactions:(NSArray<SKPaymentTransaction *> *)transactions;
@optional
- (void)paymentQueue:(SKPaymentQueue *)queue removedTransactions:(NSArray<SKPaymentTransaction *> *)transactions;
- (void)paymentQueue:(SKPaymentQueue *)queue restoreCompletedTransactionsFailedWithError:(NSError *)error;
- (void)paymentQueueRestoreCompletedTransactionsFinished:(SKPaymentQueue *)queue;
- (BOOL)paymentQueue:(SKPaymentQueue *)queue shouldAddStorePayment:(SKPayment *)payment forProduct:(SKProduct *)product;
@end
@interface SKPaymentQueue : NSObject
+ (instancetype)defaultQueue;
+ (BOOL)canMakePayments;
@property (nonatomic, readonly) NSArray<SKPaymentTransaction *> *transactions;
@property (nonatomic, readonly) NSArray<id<SKPaymentTransactionObserver>> *transactionObservers;
- (void)addPayment:(SKPayment *)payment NS_SWIFT_NAME(add(_:));
- (void)restoreCompletedTransactions;
- (void)restoreCompletedTransactionsWithApplicationUsername:(nullable NSString *)username;
- (void)finishTransaction:(SKPaymentTransaction *)transaction;
- (void)addTransactionObserver:(id<SKPaymentTransactionObserver>)observer NS_SWIFT_NAME(add(_:));
- (void)removeTransactionObserver:(id<SKPaymentTransactionObserver>)observer NS_SWIFT_NAME(remove(_:));
@end
@interface SKStoreReviewController : NSObject
+ (void)requestReview;
+ (void)requestReviewInScene:(UIWindowScene *)windowScene;
@end
FOUNDATION_EXPORT NSString *const SKStoreProductParameterITunesItemIdentifier;
FOUNDATION_EXPORT NSString *const SKStoreProductParameterAffiliateToken, *const SKStoreProductParameterCampaignToken,
    *const SKStoreProductParameterProviderToken, *const SKStoreProductParameterAdvertisingPartnerToken,
    *const SKStoreProductParameterCustomProductPageIdentifier, *const SKStoreProductParameterProductIdentifier,
    *const SKStoreProductParameterAdNetworkAttributionSignature,
    *const SKStoreProductParameterAdNetworkCampaignIdentifier, *const SKStoreProductParameterAdNetworkIdentifier,
    *const SKStoreProductParameterAdNetworkNonce, *const SKStoreProductParameterAdNetworkSourceAppStoreIdentifier,
    *const SKStoreProductParameterAdNetworkSourceIdentifier, *const SKStoreProductParameterAdNetworkTimestamp,
    *const SKStoreProductParameterAdNetworkVersion;
FOUNDATION_EXPORT NSString *const SKReceiptPropertyIsExpired, *const SKReceiptPropertyIsRevoked,
    *const SKReceiptPropertyIsVolumePurchase;
FOUNDATION_EXPORT NSString *const SKAdNetworkCoarseConversionValueHigh, *const SKAdNetworkCoarseConversionValueMedium,
    *const SKAdNetworkCoarseConversionValueLow;
FOUNDATION_EXPORT NSString *const SKCloudServiceSetupOptionsActionKey,
    *const SKCloudServiceSetupOptionsAffiliateTokenKey, *const SKCloudServiceSetupOptionsCampaignTokenKey,
    *const SKCloudServiceSetupOptionsITunesItemIdentifierKey, *const SKCloudServiceSetupOptionsMessageIdentifierKey,
    *const SKCloudServiceSetupActionSubscribe, *const SKCloudServiceSetupMessageIdentifierAddMusic,
    *const SKCloudServiceSetupMessageIdentifierConnect, *const SKCloudServiceSetupMessageIdentifierJoin,
    *const SKCloudServiceSetupMessageIdentifierPlayMusic;
FOUNDATION_EXPORT NSNotificationName const SKStorefrontCountryCodeDidChangeNotification,
    SKStorefrontIdentifierDidChangeNotification, SKCloudServiceCapabilitiesDidChangeNotification;
FOUNDATION_EXPORT NSErrorDomain const SKANErrorDomain;
typedef NS_ERROR_ENUM(SKANErrorDomain, SKANError) {  // UNDOCUMENTED: the numbers
  SKANErrorImpressionMissingRequiredValue, SKANErrorUnsupported, SKANErrorAdNetworkIdMissing, SKANErrorMismatchedSourceAppId,
  SKANErrorImpressionNotFound, SKANErrorInvalidCampaignId, SKANErrorInvalidConversionValue, SKANErrorInvalidSourceAppId,
  SKANErrorInvalidAdvertisedAppId, SKANErrorInvalidVersion, SKANErrorUnknown
};
typedef NSString *SKAdNetworkCoarseConversionValue NS_TYPED_ENUM;
@interface SKAdImpression : NSObject
- (instancetype)initWithSourceAppStoreItemIdentifier:(NSNumber *)sourceAppStoreItemIdentifier
                    advertisedAppStoreItemIdentifier:(NSNumber *)advertisedAppStoreItemIdentifier
                                 adNetworkIdentifier:(NSString *)adNetworkIdentifier
                                adCampaignIdentifier:(NSNumber *)adCampaignIdentifier
                              adImpressionIdentifier:(NSString *)adImpressionIdentifier
                                           timestamp:(NSNumber *)timestamp signature:(NSString *)signature version:(NSString *)version;
@property (nonatomic, strong) NSNumber *sourceAppStoreItemIdentifier, *advertisedAppStoreItemIdentifier, *adCampaignIdentifier, *sourceIdentifier, *timestamp;
@property (nonatomic, strong) NSString *adNetworkIdentifier, *adImpressionIdentifier, *signature, *version;
@property (nonatomic, strong, nullable) NSString *adType, *adDescription, *adPurchaserName;
@end
@interface SKAdNetwork : NSObject  // no store installed the app and none is told
+ (void)startImpression:(SKAdImpression *)impression completionHandler:(nullable void (^)(NSError *_Nullable error))completion;
+ (void)endImpression:(SKAdImpression *)impression completionHandler:(nullable void (^)(NSError *_Nullable error))completion;
+ (void)updatePostbackConversionValue:(NSInteger)value completionHandler:(nullable void (^)(NSError *_Nullable error))completion;
+ (void)updatePostbackConversionValue:(NSInteger)fineValue coarseValue:(SKAdNetworkCoarseConversionValue)coarseValue
                    completionHandler:(nullable void (^)(NSError *_Nullable error))completion;
+ (void)updatePostbackConversionValue:(NSInteger)fineValue coarseValue:(SKAdNetworkCoarseConversionValue)coarseValue lockWindow:(BOOL)lockWindow
                    completionHandler:(nullable void (^)(NSError *_Nullable error))completion;
+ (void)registerAppForAdNetworkAttribution;
+ (void)updateConversionValue:(NSInteger)conversionValue;
@end

typedef NS_ENUM(NSInteger, SKOverlayPosition) { SKOverlayPositionBottom, SKOverlayPositionBottomRaised } NS_SWIFT_NAME(SKOverlay.Position);
NS_SWIFT_NAME(SKOverlay.Configuration) @interface SKOverlayConfiguration : NSObject
@end
NS_SWIFT_NAME(SKOverlay.AppConfiguration) @interface SKOverlayAppConfiguration : SKOverlayConfiguration
- (instancetype)initWithAppIdentifier:(NSString *)appIdentifier position:(SKOverlayPosition)position;
@property (nonatomic, strong) NSString *appIdentifier;
@property (nonatomic, strong, nullable) NSString *campaignToken, *providerToken, *customProductPageIdentifier, *latestReleaseID;
@property (nonatomic) SKOverlayPosition position;
@property (nonatomic) BOOL userDismissible;
- (void)setAdditionalValue:(nullable id)value forKey:(NSString *)key;
- (nullable id)additionalValueForKey:(NSString *)key;
- (void)setAdImpression:(SKAdImpression *)impression;
@end
NS_SWIFT_NAME(SKOverlay.AppClipConfiguration) @interface SKOverlayAppClipConfiguration : SKOverlayConfiguration
- (instancetype)initWithPosition:(SKOverlayPosition)position;
@property (nonatomic, strong, nullable) NSString *campaignToken, *providerToken, *customProductPageIdentifier, *latestReleaseID;
@property (nonatomic) SKOverlayPosition position;
- (void)setAdditionalValue:(nullable id)value forKey:(NSString *)key;
- (nullable id)additionalValueForKey:(NSString *)key;
@end
NS_SWIFT_NAME(SKOverlay.TransitionContext) @interface SKOverlayTransitionContext : NSObject
@property (nonatomic, readonly) CGRect startFrame, endFrame;
- (void)addAnimationBlock:(void (^)(void))block;
@end
@class SKOverlay;
@protocol SKOverlayDelegate <NSObject>
@optional
- (void)storeOverlay:(SKOverlay *)overlay didFailToLoadWithError:(NSError *)error;
- (void)storeOverlay:(SKOverlay *)overlay willStartPresentation:(SKOverlayTransitionContext *)context;
- (void)storeOverlay:(SKOverlay *)overlay didFinishPresentation:(SKOverlayTransitionContext *)context;
- (void)storeOverlay:(SKOverlay *)overlay willStartDismissal:(SKOverlayTransitionContext *)context;
- (void)storeOverlay:(SKOverlay *)overlay didFinishDismissal:(SKOverlayTransitionContext *)context;
@end
@interface SKOverlay : NSObject  // there is no store: it fails to load
- (instancetype)initWithConfiguration:(SKOverlayConfiguration *)configuration;
@property (nonatomic, copy, readonly) SKOverlayConfiguration *configuration;
@property (nonatomic, weak, nullable) id<SKOverlayDelegate> delegate;
- (void)presentInScene:(UIWindowScene *)scene;
+ (void)dismissOverlayInScene:(UIWindowScene *)scene;
@end
@interface SKArcadeService : NSObject
+ (void)arcadeSubscriptionStatusWithNonce:(uint64_t)nonce
                            resultHandler:(void (^)(NSData *_Nullable subscriptionStatus, uint32_t subscriptionStatusLength, NSData *_Nullable cmacOfNonce,
                                                    uint32_t cmacOfNonceLength, NSError *_Nullable error))resultHandler;
+ (void)registerArcadeAppWithRandomFromLib:(NSData *)randomFromLib randomFromLibLength:(uint32_t)length
                             resultHandler:(void (^)(NSData *_Nullable randomFromFP, uint32_t randomFromFPLength, NSData *_Nullable cmacOfAppPID,
                                                     uint32_t cmacOfAppPIDLength, NSError *_Nullable error))resultHandler;
+ (void)repairArcadeApp;
@end
@class SKStoreProductViewController;
@protocol SKStoreProductViewControllerDelegate <NSObject>
@optional
- (void)productViewControllerDidFinish:(SKStoreProductViewController *)viewController;
@end
@interface SKStoreProductViewController : UIViewController
@property (nonatomic, weak, nullable) id<SKStoreProductViewControllerDelegate> delegate;
- (void)loadProductWithParameters:(NSDictionary<NSString *, id> *)parameters
                  completionBlock:(nullable void (^)(BOOL result, NSError *_Nullable error))block;
@end
NS_ASSUME_NONNULL_END
#endif
