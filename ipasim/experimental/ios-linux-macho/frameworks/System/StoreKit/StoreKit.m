#import <StoreKit/StoreKit.h>
#import "ApxSystem_Private.h"

NSErrorDomain const SKErrorDomain = @"SKErrorDomain";
NSString *const SKStoreProductParameterITunesItemIdentifier = @"id";
NSString *const SKStoreProductParameterAffiliateToken = @"at", *const SKStoreProductParameterCampaignToken = @"ct",
                *const SKStoreProductParameterProviderToken = @"pt",
                *const SKStoreProductParameterAdvertisingPartnerToken = @"advp",
                *const SKStoreProductParameterCustomProductPageIdentifier = @"ppid",
                *const SKStoreProductParameterProductIdentifier = @"SKStoreProductParameterProductIdentifier",
                *const SKStoreProductParameterAdNetworkAttributionSignature =
                    @"SKStoreProductParameterAdNetworkAttributionSignature",
                *const SKStoreProductParameterAdNetworkCampaignIdentifier =
                    @"SKStoreProductParameterAdNetworkCampaignIdentifier",
                *const SKStoreProductParameterAdNetworkIdentifier = @"SKStoreProductParameterAdNetworkIdentifier",
                *const SKStoreProductParameterAdNetworkNonce = @"SKStoreProductParameterAdNetworkNonce",
                *const SKStoreProductParameterAdNetworkSourceAppStoreIdentifier =
                    @"SKStoreProductParameterAdNetworkSourceAppStoreIdentifier",
                *const SKStoreProductParameterAdNetworkSourceIdentifier =
                    @"SKStoreProductParameterAdNetworkSourceIdentifier",
                *const SKStoreProductParameterAdNetworkTimestamp = @"SKStoreProductParameterAdNetworkTimestamp",
                *const SKStoreProductParameterAdNetworkVersion = @"SKStoreProductParameterAdNetworkVersion";
NSString *const SKReceiptPropertyIsExpired = @"SKReceiptPropertyIsExpired",
                *const SKReceiptPropertyIsRevoked = @"SKReceiptPropertyIsRevoked",
                *const SKReceiptPropertyIsVolumePurchase = @"SKReceiptPropertyIsVolumePurchase";
NSString *const SKAdNetworkCoarseConversionValueHigh = @"high",
                *const SKAdNetworkCoarseConversionValueMedium = @"medium",
                *const SKAdNetworkCoarseConversionValueLow = @"low";
NSString *const SKCloudServiceSetupOptionsActionKey = @"SKCloudServiceSetupOptionsActionKey",
                *const SKCloudServiceSetupOptionsAffiliateTokenKey = @"SKCloudServiceSetupOptionsAffiliateTokenKey",
                *const SKCloudServiceSetupOptionsCampaignTokenKey = @"SKCloudServiceSetupOptionsCampaignTokenKey",
                *const SKCloudServiceSetupOptionsITunesItemIdentifierKey =
                    @"SKCloudServiceSetupOptionsITunesItemIdentifierKey",
                *const SKCloudServiceSetupOptionsMessageIdentifierKey =
                    @"SKCloudServiceSetupOptionsMessageIdentifierKey",
                *const SKCloudServiceSetupActionSubscribe = @"SKCloudServiceSetupActionSubscribe",
                *const SKCloudServiceSetupMessageIdentifierAddMusic = @"SKCloudServiceSetupMessageIdentifierAddMusic",
                *const SKCloudServiceSetupMessageIdentifierConnect = @"SKCloudServiceSetupMessageIdentifierConnect",
                *const SKCloudServiceSetupMessageIdentifierJoin = @"SKCloudServiceSetupMessageIdentifierJoin",
                *const SKCloudServiceSetupMessageIdentifierPlayMusic = @"SKCloudServiceSetupMessageIdentifierPlayMusic";
NSString *const SKStorefrontCountryCodeDidChangeNotification = @"SKStorefrontCountryCodeDidChangeNotification",
                *const SKStorefrontIdentifierDidChangeNotification = @"SKStorefrontIdentifierDidChangeNotification",
                *const SKCloudServiceCapabilitiesDidChangeNotification =
                    @"SKCloudServiceCapabilitiesDidChangeNotification";
NSString *const SKANErrorDomain = @"SKANErrorDomain";

@implementation SKProductSubscriptionPeriod
@end
@implementation SKProductDiscount
@end
@implementation SKProduct
- (NSArray *)discounts { return @[]; }
@end
@implementation SKRequest {
  id _answer;
}
- (void)_apxAnswer {}  // on the main thread
- (void)start {
  __weak SKRequest *weak = self;
  ApxCancel(_answer);
  _answer = ApxAfter(0.1, ^{ [weak _apxAnswer]; });
}
- (void)cancel { ApxCancel(_answer); }
- (void)_apxFinish {
  if ([_delegate respondsToSelector:@selector(requestDidFinish:)]) [_delegate requestDidFinish:self];
}
@end
@implementation SKProductsResponse
- (instancetype)initApxInvalid:(NSArray *)identifiers {
  if ((self = [super init])) {
    _products = @[];
    _invalidProductIdentifiers = identifiers;
  }
  return self;
}
@end
@implementation SKProductsRequest {
  NSSet *_identifiers;
}
@dynamic delegate;
- (instancetype)initWithProductIdentifiers:(NSSet *)identifiers {
  if ((self = [super init])) _identifiers = [identifiers copy];
  return self;
}
- (void)_apxAnswer {
  apx_log("StoreKit: there is no store here, so every product identifier is invalid");
  id<SKProductsRequestDelegate> d = self.delegate;
  [d productsRequest:self
      didReceiveResponse:[[SKProductsResponse alloc] initApxInvalid:_identifiers.allObjects ?: @[]]];
  [self _apxFinish];
}
@end
@implementation SKReceiptRefreshRequest
- (instancetype)initWithReceiptProperties:(NSDictionary *)properties { return [super init]; }
- (void)_apxAnswer {
  NSError *e = [NSError errorWithDomain:SKErrorDomain code:SKErrorUnknown
                               userInfo:@{NSLocalizedDescriptionKey : @"Cannot connect to iTunes Store"}];
  if ([self.delegate respondsToSelector:@selector(request:didFailWithError:)])
    [self.delegate request:self didFailWithError:e];
}
@end

// Opaque input for a purchase request. Nothing here verifies a signature or grants a discount.
@implementation SKPaymentDiscount
- (instancetype)initWithIdentifier:(NSString *)identifier keyIdentifier:(NSString *)keyIdentifier
                             nonce:(NSUUID *)nonce signature:(NSString *)signature timestamp:(NSNumber *)timestamp {
  if ((self = [super init])) {
    _identifier = [identifier copy];
    _keyIdentifier = [keyIdentifier copy];
    _nonce = [nonce copy];
    _signature = [signature copy];
    _timestamp = [timestamp copy];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }  // immutable
@end

@interface SKPayment ()
@property (nonatomic, copy, readwrite, nullable) SKPaymentDiscount *paymentDiscount;
@property (nonatomic, copy, readwrite) NSString *productIdentifier;
@property (nonatomic, copy, readwrite) NSString *applicationUsername;
@property (nonatomic, readwrite) NSInteger quantity;
@end
@implementation SKPayment
+ (instancetype)paymentWithProduct:(SKProduct *)product {
  SKPayment *p = [self new];
  p.productIdentifier = product.productIdentifier ?: @"";
  return p;
}
- (instancetype)init {
  if ((self = [super init])) _quantity = 1;
  return self;
}
- (id)_apxAs:(Class)type {
  SKPayment *p = [type new];
  p.productIdentifier = _productIdentifier;
  p.applicationUsername = _applicationUsername;
  p.quantity = _quantity;
  p.paymentDiscount = _paymentDiscount;
  return p;
}
- (id)copyWithZone:(NSZone *)zone { return [self _apxAs:[SKPayment class]]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxAs:[SKMutablePayment class]]; }
@end
@implementation SKMutablePayment
@dynamic productIdentifier, applicationUsername, quantity, paymentDiscount;
@end
@interface SKPaymentTransaction ()
@property (nonatomic, readwrite) SKPayment *payment;
@property (nonatomic, readwrite) NSError *error;
@property (nonatomic, readwrite) SKPaymentTransactionState transactionState;
@end
@implementation SKPaymentTransaction
@end
@implementation SKPaymentQueue {
  NSMutableArray *_transactions;
  NSHashTable *_observers;
}
+ (instancetype)defaultQueue {
  static SKPaymentQueue *queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    queue = [self new];
    queue->_transactions = [NSMutableArray array];
    queue->_observers = [NSHashTable weakObjectsHashTable];
  });
  return queue;
}
+ (BOOL)canMakePayments { return YES; }
- (NSArray *)transactions { return [_transactions copy]; }
- (NSArray *)transactionObservers { return _observers.allObjects; }
- (void)addTransactionObserver:(id<SKPaymentTransactionObserver>)observer { [_observers addObject:observer]; }
- (void)removeTransactionObserver:(id<SKPaymentTransactionObserver>)observer { [_observers removeObject:observer]; }
- (void)_apxTell:(SKPaymentTransaction *)t {
  for (id<SKPaymentTransactionObserver> o in self.transactionObservers)
    [o paymentQueue:self updatedTransactions:@[ t ]];
}
- (void)addPayment:(SKPayment *)payment {
  if (!payment.productIdentifier)
    [NSException raise:NSInvalidArgumentException format:@"Invalid product identifier: (null)"];
  apx_gap("StoreKit: payments (they fail)");
  SKPaymentTransaction *t = [SKPaymentTransaction new];
  t.payment = [payment copy];
  [_transactions addObject:t];
  ApxOnMain(^{ [self _apxTell:t]; });
  ApxAfter(0.5, ^{
    t.transactionState = SKPaymentTransactionStateFailed;
    t.error = [NSError errorWithDomain:SKErrorDomain code:SKErrorUnknown
                              userInfo:@{NSLocalizedDescriptionKey : @"Cannot connect to iTunes Store"}];
    [self _apxTell:t];
  });
}
- (void)finishTransaction:(SKPaymentTransaction *)t {
  if (t.transactionState == SKPaymentTransactionStatePurchasing)
    [NSException raise:NSInvalidArgumentException format:@"Cannot finish a purchasing transaction"];
  if (![_transactions containsObject:t]) return;
  [_transactions removeObject:t];
  ApxOnMain(^{
    for (id<SKPaymentTransactionObserver> o in self.transactionObservers)
      if ([o respondsToSelector:@selector(paymentQueue:removedTransactions:)])
        [o paymentQueue:self removedTransactions:@[ t ]];
  });
}
- (void)restoreCompletedTransactionsWithApplicationUsername:(NSString *)name { [self restoreCompletedTransactions]; }
- (void)restoreCompletedTransactions {  // nothing was ever bought
  ApxAfter(0.1, ^{
    for (id<SKPaymentTransactionObserver> o in self.transactionObservers)
      if ([o respondsToSelector:@selector(paymentQueueRestoreCompletedTransactionsFinished:)])
        [o paymentQueueRestoreCompletedTransactionsFinished:self];
  });
}
@end
// iOS decides by itself whether it asks, and tells nobody. Here it never does.
@implementation SKStoreReviewController
+ (void)requestReview { apx_log("SKStoreReviewController: a review was requested"); }
+ (void)requestReviewInScene:(UIWindowScene *)scene { [self requestReview]; }
@end
@implementation SKStoreProductViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  __weak SKStoreProductViewController *weak = self;
  ApxPlaceholder(self, @"App Store", @"Cancel", nil, @"The App Store is not available here.", ^{
    id<SKStoreProductViewControllerDelegate> d = weak.delegate;
    if ([d respondsToSelector:@selector(productViewControllerDidFinish:)]) [d productViewControllerDidFinish:weak];
    else ApxDismiss(weak);
  });
}
- (void)loadProductWithParameters:(NSDictionary *)parameters completionBlock:(void (^)(BOOL, NSError *))block {
  if (block)
    ApxAfter(0.1, ^{
      block(NO, [NSError errorWithDomain:SKErrorDomain code:SKErrorStoreProductNotAvailable userInfo:nil]);
    });
}
@end
