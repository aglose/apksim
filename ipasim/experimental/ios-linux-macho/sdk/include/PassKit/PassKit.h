#ifndef APX_PASSKIT_H
#define APX_PASSKIT_H
#import <UIKit/UIKit.h>
#import <Contacts/Contacts.h>
NS_ASSUME_NONNULL_BEGIN

typedef NSString *PKPaymentNetwork NS_TYPED_EXTENSIBLE_ENUM;
typedef NSString *PKContactField NS_TYPED_EXTENSIBLE_ENUM;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkAmex;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkDiscover;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkMaestro;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkMasterCard;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkVisa;
FOUNDATION_EXPORT PKContactField const PKContactFieldEmailAddress;
FOUNDATION_EXPORT PKContactField const PKContactFieldPostalAddress;
FOUNDATION_EXPORT PKContactField const PKContactFieldName, PKContactFieldPhoneNumber, PKContactFieldPhoneticName;
FOUNDATION_EXPORT NSString *const PKPaymentErrorPostalAddressUserInfoKey;
FOUNDATION_EXPORT NSString *const PKPaymentErrorContactFieldUserInfoKey;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkBancontact;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkCartesBancaires;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkChinaUnionPay;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkDankort;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkEftpos;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkElectron;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkElo;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkGirocard;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkIDCredit;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkInterac;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkJCB;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkMada;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkMir;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkPagoBancomat;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkPrivateLabel;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkQuicPay;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkSuica;
FOUNDATION_EXPORT PKPaymentNetwork const PKPaymentNetworkVPay;

typedef NS_OPTIONS(NSUInteger, PKMerchantCapability) {
  PKMerchantCapability3DS = 1, PKMerchantCapabilityEMV = 2, PKMerchantCapabilityCredit = 4, PKMerchantCapabilityDebit = 8
};
typedef NS_ENUM(NSInteger, PKPaymentSummaryItemType) { PKPaymentSummaryItemTypeFinal, PKPaymentSummaryItemTypePending };
typedef NS_ENUM(NSInteger, PKPaymentAuthorizationStatus) {
  PKPaymentAuthorizationStatusSuccess, PKPaymentAuthorizationStatusFailure, PKPaymentAuthorizationStatusInvalidBillingPostalAddress,
  PKPaymentAuthorizationStatusInvalidShippingPostalAddress, PKPaymentAuthorizationStatusInvalidShippingContact,
  PKPaymentAuthorizationStatusPINRequired, PKPaymentAuthorizationStatusPINIncorrect, PKPaymentAuthorizationStatusPINLockout
};
typedef NS_ENUM(NSInteger, PKPaymentButtonType) {
  PKPaymentButtonTypePlain, PKPaymentButtonTypeBuy, PKPaymentButtonTypeSetUp, PKPaymentButtonTypeInStore, PKPaymentButtonTypeDonate,
  // UNDOCUMENTED: the numbers of the rest
  PKPaymentButtonTypeAddMoney, PKPaymentButtonTypeBook, PKPaymentButtonTypeCheckout, PKPaymentButtonTypeContinue, PKPaymentButtonTypeContribute,
  PKPaymentButtonTypeOrder, PKPaymentButtonTypeReload, PKPaymentButtonTypeRent, PKPaymentButtonTypeSubscribe, PKPaymentButtonTypeSupport,
  PKPaymentButtonTypeTip, PKPaymentButtonTypeTopUp
};
typedef NS_ENUM(NSInteger, PKPaymentButtonStyle) { PKPaymentButtonStyleWhite, PKPaymentButtonStyleWhiteOutline, PKPaymentButtonStyleBlack, PKPaymentButtonStyleAutomatic };

typedef NS_ENUM(NSUInteger, PKShippingType) { PKShippingTypeShipping, PKShippingTypeDelivery, PKShippingTypeStorePickup, PKShippingTypeServicePickup };
typedef NS_ENUM(NSUInteger, PKShippingContactEditingMode) {
  PKShippingContactEditingModeAvailable = 1, PKShippingContactEditingModeStorePickup, PKShippingContactEditingModeEnabled = PKShippingContactEditingModeAvailable
};
typedef NS_ENUM(NSUInteger, PKPaymentMethodType) {
  PKPaymentMethodTypeUnknown, PKPaymentMethodTypeDebit, PKPaymentMethodTypeCredit, PKPaymentMethodTypePrepaid, PKPaymentMethodTypeStore, PKPaymentMethodTypeEMoney
};
typedef NS_ENUM(NSInteger, PKApplePayLaterAvailability) {
  PKApplePayLaterAvailable, PKApplePayLaterUnavailableItemIneligible, PKApplePayLaterUnavailableRecurringTransaction
};
typedef SInt16 PKMerchantCategoryCode NS_TYPED_EXTENSIBLE_ENUM;
FOUNDATION_EXPORT NSErrorDomain const PKPaymentErrorDomain;
typedef NS_ERROR_ENUM(PKPaymentErrorDomain, PKPaymentErrorCode) {
  PKPaymentUnknownError = -1, PKPaymentShippingContactInvalidError = 1, PKPaymentBillingContactInvalidError,
  PKPaymentShippingAddressUnserviceableError, PKPaymentCouponCodeInvalidError, PKPaymentCouponCodeExpiredError
};

@interface PKContact : NSObject
@property(nonatomic, strong, nullable) NSPersonNameComponents *name;
@property(nonatomic, strong, nullable) CNPostalAddress *postalAddress;
@property(nonatomic, strong, nullable) NSString *emailAddress;
@property(nonatomic, strong, nullable) CNPhoneNumber *phoneNumber;
@property(nonatomic, strong, nullable) NSString *supplementarySubLocality;
@end
@interface PKLabeledValue : NSObject
- (instancetype)initWithLabel:(NSString *)label value:(NSString *)value;
@property(nonatomic, copy, readonly) NSString *label, *value;
@end
@interface PKDateComponentsRange : NSObject <NSCopying, NSSecureCoding>
- (nullable instancetype)initWithStartDateComponents:(NSDateComponents *)start endDateComponents:(NSDateComponents *)end NS_SWIFT_NAME(init(start:end:));
@property(nonatomic, copy, readonly) NSDateComponents *startDateComponents, *endDateComponents;
@end

@interface PKPaymentSummaryItem : NSObject
@property(nonatomic, copy) NSString *label;
@property(nonatomic, copy) NSDecimalNumber *amount;
@property(nonatomic) PKPaymentSummaryItemType type;
+ (instancetype)summaryItemWithLabel:(NSString *)label amount:(NSDecimalNumber *)amount;
+ (instancetype)summaryItemWithLabel:(NSString *)label amount:(NSDecimalNumber *)amount type:(PKPaymentSummaryItemType)type;
@end

@interface PKRecurringPaymentSummaryItem : PKPaymentSummaryItem
@property(nonatomic, copy, nullable) NSDate *startDate, *endDate;
@property(nonatomic) NSCalendarUnit intervalUnit;
@property(nonatomic) NSInteger intervalCount;
@end

@interface PKShippingMethod : PKPaymentSummaryItem
@property(nonatomic, copy, nullable) NSString *identifier, *detail;
@property(nonatomic, copy, nullable) PKDateComponentsRange *dateComponentsRange;
@end
@interface PKDeferredPaymentSummaryItem : PKPaymentSummaryItem
@property(nonatomic, copy) NSDate *deferredDate;
@end
@interface PKAutomaticReloadPaymentSummaryItem : PKPaymentSummaryItem
@property(nonatomic, strong) NSDecimalNumber *thresholdAmount;
@end
@interface PKAutomaticReloadPaymentRequest : NSObject
- (instancetype)initWithPaymentDescription:(NSString *)description
                    automaticReloadBilling:(PKAutomaticReloadPaymentSummaryItem *)billing managementURL:(NSURL *)url;
@property(nonatomic, copy) NSString *paymentDescription;
@property(nonatomic, strong) PKAutomaticReloadPaymentSummaryItem *automaticReloadBilling;
@property(nonatomic, copy, nullable) NSString *billingAgreement;
@property(nonatomic, strong) NSURL *managementURL;
@property(nonatomic, strong, nullable) NSURL *tokenNotificationURL;
@end
@interface PKDeferredPaymentRequest : NSObject
- (instancetype)initWithPaymentDescription:(NSString *)description deferredBilling:(PKDeferredPaymentSummaryItem *)billing managementURL:(NSURL *)url;
@property(nonatomic, copy) NSString *paymentDescription;
@property(nonatomic, strong) PKDeferredPaymentSummaryItem *deferredBilling;
@property(nonatomic, copy, nullable) NSString *billingAgreement;
@property(nonatomic, strong) NSURL *managementURL;
@property(nonatomic, strong, nullable) NSURL *tokenNotificationURL;
@property(nonatomic, strong, nullable) NSDate *freeCancellationDate;
@property(nonatomic, strong, nullable) NSTimeZone *freeCancellationDateTimeZone;
@end
@interface PKPaymentTokenContext : NSObject
- (instancetype)initWithMerchantIdentifier:(NSString *)merchantIdentifier externalIdentifier:(NSString *)externalIdentifier merchantName:(NSString *)merchantName
                            merchantDomain:(nullable NSString *)merchantDomain amount:(NSDecimalNumber *)amount;
@property(nonatomic, copy) NSString *merchantIdentifier, *externalIdentifier, *merchantName;
@property(nonatomic, copy, nullable) NSString *merchantDomain;
@property(nonatomic, copy) NSDecimalNumber *amount;
@end
@interface PKPaymentOrderDetails : NSObject
- (instancetype)initWithOrderTypeIdentifier:(NSString *)orderTypeIdentifier orderIdentifier:(NSString *)orderIdentifier
                              webServiceURL:(NSURL *)webServiceURL authenticationToken:(NSString *)authenticationToken;
@property(nonatomic, copy) NSString *orderTypeIdentifier, *orderIdentifier, *authenticationToken;
@property(nonatomic, copy) NSURL *webServiceURL;
@end

@interface PKRecurringPaymentRequest : NSObject
@property(nonatomic, copy) NSString *paymentDescription;
@property(nonatomic, strong) PKRecurringPaymentSummaryItem *regularBilling;
@property(nonatomic, strong, nullable) PKRecurringPaymentSummaryItem *trialBilling;
@property(nonatomic, copy, nullable) NSString *billingAgreement;
@property(nonatomic, copy) NSURL *managementURL;
@property(nonatomic, copy, nullable) NSURL *tokenNotificationURL;
- (instancetype)initWithPaymentDescription:(NSString *)description regularBilling:(PKRecurringPaymentSummaryItem *)billing
                            managementURL:(NSURL *)url;
@end

@interface PKPaymentRequest : NSObject
+ (NSArray<PKPaymentNetwork> *)availableNetworks;
@property(nonatomic, copy) NSString *merchantIdentifier, *countryCode, *currencyCode;
@property(nonatomic) PKMerchantCapability merchantCapabilities;
@property(nonatomic, copy) NSArray<PKPaymentNetwork> *supportedNetworks;
@property(nonatomic, copy) NSArray<PKPaymentSummaryItem *> *paymentSummaryItems;
@property(nonatomic, copy, nullable) NSSet<PKContactField> *requiredBillingContactFields, *requiredShippingContactFields;
@property(nonatomic, copy, nullable) NSData *applicationData;
@property(nonatomic, strong, nullable) PKRecurringPaymentRequest *recurringPaymentRequest;
@property(nonatomic, strong, nullable) PKAutomaticReloadPaymentRequest *automaticReloadPaymentRequest;
@property(nonatomic, strong, nullable) PKDeferredPaymentRequest *deferredPaymentRequest;
@property(nonatomic, copy) NSArray<PKPaymentTokenContext *> *multiTokenContexts;
@property(nonatomic, strong, nullable) PKContact *billingContact, *shippingContact;
@property(nonatomic, copy, nullable) NSArray<PKShippingMethod *> *shippingMethods;
@property(nonatomic) PKShippingType shippingType;
@property(nonatomic) PKShippingContactEditingMode shippingContactEditingMode;
@property(nonatomic, copy, nullable) NSSet<NSString *> *supportedCountries;
@property(nonatomic) PKMerchantCategoryCode merchantCategoryCode;
@property(nonatomic) BOOL supportsCouponCode;
@property(nonatomic, copy, nullable) NSString *couponCode;
@property(nonatomic) PKApplePayLaterAvailability applePayLaterAvailability;
+ (NSError *)paymentContactInvalidErrorWithContactField:(PKContactField)field localizedDescription:(nullable NSString *)description;
+ (NSError *)paymentShippingAddressInvalidErrorWithKey:(NSString *)postalAddressKey localizedDescription:(nullable NSString *)description;
+ (NSError *)paymentBillingAddressInvalidErrorWithKey:(NSString *)postalAddressKey localizedDescription:(nullable NSString *)description;
+ (NSError *)paymentShippingAddressUnserviceableErrorWithLocalizedDescription:(nullable NSString *)description;
+ (NSError *)paymentCouponCodeInvalidErrorWithLocalizedDescription:(nullable NSString *)description;
+ (NSError *)paymentCouponCodeExpiredErrorWithLocalizedDescription:(nullable NSString *)description;
@end

@class PKPass, PKSecureElementPass, PKPaymentPass;
@interface PKPaymentMethod : NSObject
@property(nonatomic, copy, readonly, nullable) NSString *displayName;
@property(nonatomic, copy, readonly, nullable) PKPaymentNetwork network;
@property(nonatomic, readonly) PKPaymentMethodType type;
@property(nonatomic, copy, readonly, nullable) PKSecureElementPass *secureElementPass;
@property(nonatomic, copy, readonly, nullable) PKPaymentPass *paymentPass;
@property(nonatomic, copy, readonly, nullable) CNContact *billingAddress;
@end
@interface PKPaymentToken : NSObject
@property(nonatomic, strong, readonly) PKPaymentMethod *paymentMethod;
@property(nonatomic, copy, readonly) NSString *transactionIdentifier;
@property(nonatomic, copy, readonly) NSData *paymentData;
@end
@interface PKPayment : NSObject  // what somebody authorized: nobody can here
@property(nonatomic, strong, readonly) PKPaymentToken *token;
@property(nonatomic, strong, readonly, nullable) PKContact *billingContact, *shippingContact;
@property(nonatomic, strong, readonly, nullable) PKShippingMethod *shippingMethod;
@end
@interface PKPaymentAuthorizationResult : NSObject
@property(nonatomic) PKPaymentAuthorizationStatus status;
@property(nonatomic, copy, null_resettable) NSArray<NSError *> *errors;
@property(nonatomic, strong, nullable) PKPaymentOrderDetails *orderDetails;
- (instancetype)initWithStatus:(PKPaymentAuthorizationStatus)status errors:(nullable NSArray<NSError *> *)errors;
@end

@interface PKPaymentMerchantSession : NSObject
- (instancetype)initWithDictionary:(NSDictionary *)dictionary;
@end

@interface PKPaymentRequestMerchantSessionUpdate : NSObject
@property(nonatomic) PKPaymentAuthorizationStatus status;
@property(nonatomic, strong, nullable) PKPaymentMerchantSession *session;
- (instancetype)initWithStatus:(PKPaymentAuthorizationStatus)status merchantSession:(nullable PKPaymentMerchantSession *)session;
@end

@interface PKPaymentRequestUpdate : NSObject
- (instancetype)initWithPaymentSummaryItems:(NSArray<PKPaymentSummaryItem *> *)items;
@property(nonatomic) PKPaymentAuthorizationStatus status;
@property(nonatomic, copy) NSArray<PKPaymentSummaryItem *> *paymentSummaryItems;
@property(nonatomic, copy) NSArray<PKShippingMethod *> *shippingMethods;
@property(nonatomic, copy, nullable) NSArray<PKPaymentTokenContext *> *multiTokenContexts;
@property(nonatomic, strong, nullable) PKRecurringPaymentRequest *recurringPaymentRequest;
@property(nonatomic, strong, nullable) PKAutomaticReloadPaymentRequest *automaticReloadPaymentRequest;
@property(nonatomic, strong, nullable) PKDeferredPaymentRequest *deferredPaymentRequest;
@end
@interface PKPaymentRequestPaymentMethodUpdate : PKPaymentRequestUpdate
- (instancetype)initWithErrors:(nullable NSArray<NSError *> *)errors paymentSummaryItems:(NSArray<PKPaymentSummaryItem *> *)items;
@property(nonatomic, copy, null_resettable) NSArray<NSError *> *errors;
@end
@interface PKPaymentRequestShippingMethodUpdate : PKPaymentRequestUpdate
@end
@interface PKPaymentRequestShippingContactUpdate : PKPaymentRequestUpdate
- (instancetype)initWithErrors:(nullable NSArray<NSError *> *)errors paymentSummaryItems:(NSArray<PKPaymentSummaryItem *> *)items
               shippingMethods:(NSArray<PKShippingMethod *> *)methods;
@property(nonatomic, copy, null_resettable) NSArray<NSError *> *errors;
@end
@interface PKPaymentRequestCouponCodeUpdate : PKPaymentRequestUpdate
- (instancetype)initWithErrors:(nullable NSArray<NSError *> *)errors paymentSummaryItems:(NSArray<PKPaymentSummaryItem *> *)items
               shippingMethods:(NSArray<PKShippingMethod *> *)methods;
@property(nonatomic, copy, null_resettable) NSArray<NSError *> *errors;
@end

@class PKPaymentAuthorizationController, PKPaymentAuthorizationViewController;
@protocol PKPaymentAuthorizationControllerDelegate <NSObject>
- (void)paymentAuthorizationControllerDidFinish:(PKPaymentAuthorizationController *)controller;
@optional
- (void)paymentAuthorizationController:(PKPaymentAuthorizationController *)controller didAuthorizePayment:(PKPayment *)payment
                               handler:(void (^)(PKPaymentAuthorizationResult *result))completion;
- (void)paymentAuthorizationControllerWillAuthorizePayment:(PKPaymentAuthorizationController *)controller;
- (void)paymentAuthorizationController:(PKPaymentAuthorizationController *)controller
       didRequestMerchantSessionUpdate:(void (^)(PKPaymentRequestMerchantSessionUpdate *update))handler;
- (void)paymentAuthorizationController:(PKPaymentAuthorizationController *)controller didChangeCouponCode:(NSString *)couponCode
                               handler:(void (^)(PKPaymentRequestCouponCodeUpdate *update))completion;
- (void)paymentAuthorizationController:(PKPaymentAuthorizationController *)controller didSelectShippingMethod:(PKShippingMethod *)method
                               handler:(void (^)(PKPaymentRequestShippingMethodUpdate *update))completion;
- (void)paymentAuthorizationController:(PKPaymentAuthorizationController *)controller didSelectShippingContact:(PKContact *)contact
                               handler:(void (^)(PKPaymentRequestShippingContactUpdate *update))completion;
- (void)paymentAuthorizationController:(PKPaymentAuthorizationController *)controller didSelectPaymentMethod:(PKPaymentMethod *)method
                               handler:(void (^)(PKPaymentRequestPaymentMethodUpdate *update))completion;
- (nullable UIWindow *)presentationWindowForPaymentAuthorizationController:(PKPaymentAuthorizationController *)controller;
@end
@protocol PKPaymentAuthorizationViewControllerDelegate <NSObject>
- (void)paymentAuthorizationViewControllerDidFinish:(PKPaymentAuthorizationViewController *)controller;
@optional
- (void)paymentAuthorizationViewController:(PKPaymentAuthorizationViewController *)controller didAuthorizePayment:(PKPayment *)payment
                                   handler:(void (^)(PKPaymentAuthorizationResult *result))completion;
- (void)paymentAuthorizationViewControllerWillAuthorizePayment:(PKPaymentAuthorizationViewController *)controller;
- (void)paymentAuthorizationViewController:(PKPaymentAuthorizationViewController *)controller
           didRequestMerchantSessionUpdate:(void (^)(PKPaymentRequestMerchantSessionUpdate *update))handler;
- (void)paymentAuthorizationViewController:(PKPaymentAuthorizationViewController *)controller didChangeCouponCode:(NSString *)couponCode
                                   handler:(void (^)(PKPaymentRequestCouponCodeUpdate *update))completion;
- (void)paymentAuthorizationViewController:(PKPaymentAuthorizationViewController *)controller didSelectShippingMethod:(PKShippingMethod *)method
                                   handler:(void (^)(PKPaymentRequestShippingMethodUpdate *update))completion;
- (void)paymentAuthorizationViewController:(PKPaymentAuthorizationViewController *)controller didSelectShippingContact:(PKContact *)contact
                                   handler:(void (^)(PKPaymentRequestShippingContactUpdate *update))completion;
- (void)paymentAuthorizationViewController:(PKPaymentAuthorizationViewController *)controller didSelectPaymentMethod:(PKPaymentMethod *)method
                                   handler:(void (^)(PKPaymentRequestPaymentMethodUpdate *update))completion;
@end

@interface PKPaymentAuthorizationController : NSObject
+ (BOOL)canMakePayments;
+ (BOOL)canMakePaymentsUsingNetworks:(NSArray<PKPaymentNetwork> *)networks;
+ (BOOL)canMakePaymentsUsingNetworks:(NSArray<PKPaymentNetwork> *)networks capabilities:(PKMerchantCapability)capabilities;
- (instancetype)initWithPaymentRequest:(PKPaymentRequest *)request;
@property(nonatomic, weak, nullable) id<PKPaymentAuthorizationControllerDelegate> delegate;
- (void)presentWithCompletion:(void (^_Nullable)(BOOL success))completion;
- (void)dismissWithCompletion:(void (^_Nullable)(void))completion;
@end

@interface PKPaymentAuthorizationViewController : UIViewController
+ (BOOL)canMakePayments;
+ (BOOL)canMakePaymentsUsingNetworks:(NSArray<PKPaymentNetwork> *)networks;
+ (BOOL)canMakePaymentsUsingNetworks:(NSArray<PKPaymentNetwork> *)networks capabilities:(PKMerchantCapability)capabilities;
- (nullable instancetype)initWithPaymentRequest:(PKPaymentRequest *)request;
@property(nonatomic, weak, nullable) id<PKPaymentAuthorizationViewControllerDelegate> delegate;
@end

@interface PKPaymentButton : UIControl
@property(nonatomic) CGFloat cornerRadius;
+ (instancetype)buttonWithType:(PKPaymentButtonType)type style:(PKPaymentButtonStyle)style;
- (instancetype)initWithPaymentButtonType:(PKPaymentButtonType)type paymentButtonStyle:(PKPaymentButtonStyle)style;
@end

// ---- Passes ----
FOUNDATION_EXPORT NSErrorDomain const PKPassKitErrorDomain;
typedef NS_ERROR_ENUM(PKPassKitErrorDomain, PKPassKitErrorCode) {
  PKUnknownError = -1, PKInvalidDataError = 1, PKUnsupportedVersionError, PKInvalidSignature, PKNotEntitledError
};
typedef NS_ENUM(NSUInteger, PKPassType) {
  PKPassTypeBarcode, PKPassTypeSecureElement, PKPassTypePayment = PKPassTypeSecureElement, PKPassTypeAny = ~(NSUInteger)0
};
@interface PKObject : NSObject
@end
@interface PKPassRelevantDate : NSObject
@property(nonatomic, copy, readonly, nullable) NSDateInterval *interval;
@property(nonatomic, copy, readonly, nullable) NSDate *date;
@end
@interface PKPass : PKObject <NSCopying, NSSecureCoding>
- (nullable instancetype)initWithData:(NSData *)data error:(NSError **)error;
@property(nonatomic, readonly) PKPassType passType;
@property(nonatomic, readonly, nullable) PKSecureElementPass *secureElementPass;
@property(nonatomic, readonly, nullable) PKPaymentPass *paymentPass;
@property(nonatomic, copy, readonly) NSString *serialNumber, *passTypeIdentifier, *organizationName;
@property(nonatomic, copy, readonly) NSString *localizedName, *localizedDescription, *deviceName;
@property(nonatomic, copy, readonly, nullable) NSURL *webServiceURL, *passURL;
@property(nonatomic, copy, readonly, nullable) NSString *authenticationToken;
@property(nonatomic, copy, readonly) UIImage *icon;
@property(nonatomic, copy, readonly, nullable) NSDate *relevantDate;
@property(nonatomic, copy, readonly) NSArray<PKPassRelevantDate *> *relevantDates;
@property(nonatomic, copy, readonly, nullable) NSDictionary *userInfo;
@property(nonatomic, readonly, getter=isRemotePass) BOOL remotePass;
- (nullable id)localizedValueForFieldKey:(NSString *)key;
@end
typedef NS_ENUM(NSInteger, PKSecureElementPassActivationState) {
  PKSecureElementPassActivationStateActivated, PKSecureElementPassActivationStateRequiresActivation, PKSecureElementPassActivationStateActivating,
  PKSecureElementPassActivationStateSuspended, PKSecureElementPassActivationStateDeactivated
};
@interface PKSecureElementPass : PKPass  // a card: there is no chip to hold one, so none is ever made
@property(nonatomic, copy, readonly) NSString *primaryAccountIdentifier, *primaryAccountNumberSuffix;
@property(nonatomic, strong, readonly) NSString *deviceAccountIdentifier, *deviceAccountNumberSuffix;
@property(nonatomic, readonly) PKSecureElementPassActivationState passActivationState;
@property(nonatomic, copy, readonly, nullable) NSString *devicePassIdentifier, *pairedTerminalIdentifier;
@end
@interface PKPaymentPass : PKSecureElementPass
@end

typedef NSString *PKPassLibraryNotificationName NS_TYPED_ENUM;
typedef NSString *PKPassLibraryNotificationKey NS_TYPED_ENUM;
FOUNDATION_EXPORT PKPassLibraryNotificationName const PKPassLibraryDidChangeNotification, PKPassLibraryRemotePaymentPassesDidChangeNotification;
FOUNDATION_EXPORT PKPassLibraryNotificationKey const PKPassLibraryAddedPassesUserInfoKey, PKPassLibraryReplacementPassesUserInfoKey,
    PKPassLibraryRemovedPassInfosUserInfoKey, PKPassLibraryPassTypeIdentifierUserInfoKey, PKPassLibrarySerialNumberUserInfoKey,
    PKPassLibraryRecoveredPassesUserInfoKey;
typedef NS_ENUM(NSInteger, PKPassLibraryAddPassesStatus) { PKPassLibraryDidAddPasses, PKPassLibraryShouldReviewPasses, PKPassLibraryDidCancelAddPasses };
typedef NS_ENUM(NSUInteger, PKAutomaticPassPresentationSuppressionResult) {
  PKAutomaticPassPresentationSuppressionResultNotSupported, PKAutomaticPassPresentationSuppressionResultAlreadyPresenting,
  PKAutomaticPassPresentationSuppressionResultDenied, PKAutomaticPassPresentationSuppressionResultCancelled,
  PKAutomaticPassPresentationSuppressionResultSuccess
};
typedef NSUInteger PKSuppressionRequestToken;
@interface PKPassLibrary : NSObject  // the passes this app added
+ (BOOL)isPassLibraryAvailable;
- (NSArray<PKPass *> *)passes;
- (NSArray<PKPass *> *)passesOfType:(PKPassType)type;
- (nullable PKPass *)passWithPassTypeIdentifier:(NSString *)identifier serialNumber:(NSString *)serialNumber;
- (BOOL)containsPass:(PKPass *)pass;
- (BOOL)replacePassWithPass:(PKPass *)pass;
- (void)removePass:(PKPass *)pass;
- (void)addPasses:(NSArray<PKPass *> *)passes withCompletionHandler:(nullable void (^)(PKPassLibraryAddPassesStatus status))completion;
@property(nonatomic, copy, readonly) NSArray<PKSecureElementPass *> *remoteSecureElementPasses;
@property(nonatomic, readonly, getter=isSecureElementPassActivationAvailable) BOOL secureElementPassActivationAvailable;
- (BOOL)canAddSecureElementPassWithPrimaryAccountIdentifier:(NSString *)identifier;
- (BOOL)canAddFelicaPass;
- (void)activateSecureElementPass:(PKSecureElementPass *)pass withActivationData:(NSData *)data
                       completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion;
- (void)presentSecureElementPass:(PKSecureElementPass *)pass;
- (void)openPaymentSetup;
+ (PKSuppressionRequestToken)requestAutomaticPassPresentationSuppressionWithResponseHandler:
    (void (^)(PKAutomaticPassPresentationSuppressionResult result))handler;
+ (void)endAutomaticPassPresentationSuppressionWithRequestToken:(PKSuppressionRequestToken)token;
+ (BOOL)isSuppressingAutomaticPassPresentation;
@end

@class PKAddPassesViewController;
@protocol PKAddPassesViewControllerDelegate <NSObject>
@optional
- (void)addPassesViewControllerDidFinish:(PKAddPassesViewController *)controller;
@end
@interface PKAddPassesViewController : UIViewController
+ (BOOL)canAddPasses;
- (nullable instancetype)initWithPass:(PKPass *)pass;
- (nullable instancetype)initWithPasses:(NSArray<PKPass *> *)passes;
@property(nonatomic, weak, nullable) id<PKAddPassesViewControllerDelegate> delegate;
@end
typedef NS_ENUM(NSInteger, PKAddPassButtonStyle) { PKAddPassButtonStyleBlack, PKAddPassButtonStyleBlackOutline };
@interface PKAddPassButton : UIButton
+ (instancetype)addPassButtonWithStyle:(PKAddPassButtonStyle)style;
- (instancetype)initWithAddPassButtonStyle:(PKAddPassButtonStyle)style;
@property(nonatomic) PKAddPassButtonStyle addPassButtonStyle;
@end
NS_ASSUME_NONNULL_END
#import <PassKit/PKCards.h>
#endif
