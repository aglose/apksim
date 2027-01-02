// What a bank's app and one that asks for an identity card use. There is no chip that would hold either, so each class says so. PassKit.h imports it.
// UNDOCUMENTED: the numbers of the enums, in the order of the documentation.
#ifndef APX_PKCARDS_H
#define APX_PKCARDS_H
#import <PassKit/PassKit.h>
NS_ASSUME_NONNULL_BEGIN
// ---- Adding a card ----
typedef NSString *PKEncryptionScheme NS_TYPED_ENUM;
FOUNDATION_EXPORT PKEncryptionScheme const PKEncryptionSchemeECC_V2, PKEncryptionSchemeRSA_V2;
typedef NS_ENUM(NSInteger, PKAddPaymentPassStyle) { PKAddPaymentPassStylePayment, PKAddPaymentPassStyleAccess };
typedef NS_ENUM(NSInteger, PKAddPaymentPassError) {
  PKAddPaymentPassErrorUnsupported, PKAddPaymentPassErrorUserCancelled, PKAddPaymentPassErrorSystemCancelled
};
@interface PKAddPaymentPassRequestConfiguration : NSObject
- (nullable instancetype)initWithEncryptionScheme:(PKEncryptionScheme)encryptionScheme;
@property (nonatomic, copy, readonly) PKEncryptionScheme encryptionScheme;
@property (nonatomic) PKAddPaymentPassStyle style;
@property (nonatomic, copy, nullable) NSString *cardholderName, *primaryAccountSuffix, *localizedDescription, *primaryAccountIdentifier;
@property (nonatomic, copy) NSArray<PKLabeledValue *> *cardDetails;
@property (nonatomic, copy, nullable) PKPaymentNetwork paymentNetwork;
@property (nonatomic, copy) NSSet<NSString *> *productIdentifiers;
@property (nonatomic) BOOL requiresFelicaSecureElement;
@end
@interface PKAddPaymentPassRequest : NSObject
@property (nonatomic, copy, nullable) NSData *encryptedPassData, *activationData, *ephemeralPublicKey, *wrappedKey;
@end
@class PKAddPaymentPassViewController, PKAddSecureElementPassViewController;
NS_SWIFT_UI_ACTOR
@protocol PKAddPaymentPassViewControllerDelegate <NSObject>
- (void)addPaymentPassViewController:(PKAddPaymentPassViewController *)controller generateRequestWithCertificateChain:(NSArray<NSData *> *)certificates
                               nonce:(NSData *)nonce nonceSignature:(NSData *)nonceSignature
                   completionHandler:(void (^)(PKAddPaymentPassRequest *request))handler;
- (void)addPaymentPassViewController:(PKAddPaymentPassViewController *)controller didFinishAddingPaymentPass:(nullable PKPaymentPass *)pass
                               error:(nullable NSError *)error;
@end
NS_SWIFT_UI_ACTOR
@interface PKAddPaymentPassViewController : UIViewController
+ (BOOL)canAddPaymentPass;  // NO
- (nullable instancetype)initWithRequestConfiguration:(PKAddPaymentPassRequestConfiguration *)configuration
                                             delegate:(nullable id<PKAddPaymentPassViewControllerDelegate>)delegate;
@property (nonatomic, weak, nullable) id<PKAddPaymentPassViewControllerDelegate> delegate;
@end

FOUNDATION_EXPORT NSErrorDomain const PKAddSecureElementPassErrorDomain;
typedef NS_ERROR_ENUM(PKAddSecureElementPassErrorDomain, PKAddSecureElementPassErrorCode) {
  PKAddSecureElementPassGenericError, PKAddSecureElementPassUnknownError = PKAddSecureElementPassGenericError, PKAddSecureElementPassUserCanceledError,
  PKAddSecureElementPassUnavailableError, PKAddSecureElementPassInvalidConfigurationError, PKAddSecureElementPassDeviceNotSupportedError,
  PKAddSecureElementPassDeviceNotReadyError, PKAddSecureElementPassOSVersionNotSupportedError
};
@interface PKAddSecureElementPassConfiguration : NSObject
@property (nonatomic, copy, nullable) NSString *issuerIdentifier, *localizedDescription;
@end
typedef NS_OPTIONS(NSUInteger, PKRadioTechnology) { PKRadioTechnologyNFC = 1 << 0, PKRadioTechnologyBluetooth = 1 << 1 };
@interface PKAddCarKeyPassConfiguration : PKAddSecureElementPassConfiguration
@property (nonatomic, copy) NSString *password;
@property (nonatomic) PKRadioTechnology supportedRadioTechnologies;
@property (nonatomic, copy, nullable) NSString *manufacturerIdentifier, *productPlanIdentifier, *provisioningTemplateIdentifier;
@end
NS_SWIFT_UI_ACTOR
@protocol PKAddSecureElementPassViewControllerDelegate <NSObject>
- (void)addSecureElementPassViewController:(PKAddSecureElementPassViewController *)controller
        didFinishAddingSecureElementPasses:(nullable NSArray<PKSecureElementPass *> *)passes error:(nullable NSError *)error;
@optional
- (void)addSecureElementPassViewController:(PKAddSecureElementPassViewController *)controller
          didFinishAddingSecureElementPass:(nullable PKSecureElementPass *)pass error:(nullable NSError *)error;
@end
NS_SWIFT_UI_ACTOR
@interface PKAddSecureElementPassViewController : UIViewController
+ (BOOL)canAddSecureElementPassWithConfiguration:(PKAddSecureElementPassConfiguration *)configuration;  // NO
- (nullable instancetype)initWithConfiguration:(PKAddSecureElementPassConfiguration *)configuration
                                      delegate:(nullable id<PKAddSecureElementPassViewControllerDelegate>)delegate;
@property (nonatomic, weak, nullable) id<PKAddSecureElementPassViewControllerDelegate> delegate;
@end

// ---- Paying somebody out ----
@interface PKDisbursementSummaryItem : PKPaymentSummaryItem
@end
@interface PKInstantFundsOutFeeSummaryItem : PKPaymentSummaryItem
@end
FOUNDATION_EXPORT NSErrorDomain const PKDisbursementErrorDomain;
typedef NS_ERROR_ENUM(PKDisbursementErrorDomain, PKDisbursementErrorCode) {
  PKDisbursementUnknownError = -1, PKDisbursementUnsupportedCardError = 1, PKDisbursementRecipientContactInvalidError
};
@interface PKDisbursementRequest : NSObject  // PKPaymentAuthorizationController takes payments only
@property (nonatomic, copy) NSString *merchantIdentifier, *currencyCode, *regionCode;
@property (nonatomic, copy) NSArray<PKPaymentSummaryItem *> *summaryItems;
@property (nonatomic, copy) NSArray<PKPaymentNetwork> *supportedNetworks;
@property (nonatomic) PKMerchantCapability merchantCapabilities;
@property (nonatomic, strong) NSArray<PKContactField> *requiredRecipientContactFields;
@property (nonatomic, strong, nullable) PKContact *recipientContact;
@property (nonatomic, copy, nullable) NSData *applicationData;
+ (NSError *)disbursementContactInvalidErrorWithContactField:(PKContactField)field localizedDescription:(nullable NSString *)localizedDescription;
+ (NSError *)disbursementCardUnsupportedError;
@end

// ---- Identity cards ----
@interface PKIdentityElement : NSObject <NSCopying>
@property (class, nonatomic, readonly) PKIdentityElement *givenNameElement, *familyNameElement, *nameElement, *portraitElement, *addressElement,
    *issuingAuthorityElement, *documentIssueDateElement, *documentExpirationDateElement, *documentNumberElement, *drivingPrivilegesElement, *ageElement,
    *dateOfBirthElement, *sexElement, *heightElement, *weightElement, *eyeColorElement, *hairColorElement, *nationalityElement, *placeOfBirthElement,
    *signatureUsualMarkElement, *organDonorStatusElement, *veteranStatusElement, *documentDHSComplianceStatusElement, *dhsTemporaryLawfulStatusElement;
+ (instancetype)ageThresholdElementWithAge:(NSInteger)age NS_SWIFT_NAME(age(atLeast:));
@end
@interface PKIdentityIntentToStore : NSObject <NSCopying>
@property (class, nonatomic, readonly) PKIdentityIntentToStore *willNotStoreIntent NS_SWIFT_NAME(willNotStore), *mayStoreIntent NS_SWIFT_NAME(mayStore);
+ (instancetype)mayStoreIntentForDays:(NSInteger)days NS_SWIFT_NAME(mayStore(days:));
@end
@protocol PKIdentityDocumentDescriptor <NSObject>
@property (nonatomic, readonly) NSArray<PKIdentityElement *> *elements;
@property (nonatomic, copy) NSArray<NSData *> *issuerIdentifiers;
- (nullable PKIdentityIntentToStore *)intentToStoreForElement:(PKIdentityElement *)element NS_SWIFT_NAME(intentToStore(element:));
- (void)addElements:(NSArray<PKIdentityElement *> *)elements withIntentToStore:(PKIdentityIntentToStore *)intentToStore NS_SWIFT_NAME(addElements(_:intentToStore:));
@end
@interface PKIdentityDriversLicenseDescriptor : NSObject <PKIdentityDocumentDescriptor>
@end
@interface PKIdentityNationalIDCardDescriptor : NSObject <PKIdentityDocumentDescriptor>
@property (nonatomic, copy, nullable) NSString *regionCode;
@end
@interface PKIdentityPhotoIDDescriptor : NSObject <PKIdentityDocumentDescriptor>
@end
@interface PKIdentityAnyOfDescriptor : NSObject <PKIdentityDocumentDescriptor>
- (instancetype)initWithDescriptors:(NSArray<id<PKIdentityDocumentDescriptor>> *)descriptors;
@property (nonatomic, readonly) NSArray<id<PKIdentityDocumentDescriptor>> *descriptors;
@end
@interface PKIdentityRequest : NSObject
@property (nonatomic, strong, nullable) id<PKIdentityDocumentDescriptor> descriptor;
@property (nonatomic, copy, nullable) NSData *nonce;
@property (nonatomic, copy, nullable) NSString *merchantIdentifier, *usageDescriptionKey;
@end
@interface PKIdentityDocument : NSObject  // never made
@property (nonatomic, readonly) NSData *encryptedData;
@end
FOUNDATION_EXPORT NSErrorDomain const PKIdentityErrorDomain;
typedef NS_ERROR_ENUM(PKIdentityErrorDomain, PKIdentityError) {
  PKIdentityErrorUnknown, PKIdentityErrorNotSupported, PKIdentityErrorCancelled, PKIdentityErrorNetworkUnavailable, PKIdentityErrorNoElementsRequested,
  PKIdentityErrorRequestAlreadyInProgress, PKIdentityErrorInvalidNonce, PKIdentityErrorInvalidElement, PKIdentityErrorRegionNotSupported
};
@interface PKIdentityAuthorizationController : NSObject
- (void)checkCanRequestDocument:(id<PKIdentityDocumentDescriptor>)descriptor completion:(void (^)(BOOL canRequest))completion
    NS_SWIFT_ASYNC_NAME(canRequestDocument(_:));
- (void)requestDocument:(PKIdentityRequest *)request completion:(void (^)(PKIdentityDocument *_Nullable document, NSError *_Nullable error))completion;
- (void)cancelRequest;
@end
typedef NS_ENUM(NSInteger, PKIdentityButtonLabel) {
  PKIdentityButtonLabelVerifyIdentity, PKIdentityButtonLabelVerify, PKIdentityButtonLabelVerifyAge, PKIdentityButtonLabelContinue
} NS_SWIFT_NAME(PKIdentityButton.Label);
typedef NS_ENUM(NSInteger, PKIdentityButtonStyle) { PKIdentityButtonStyleBlack, PKIdentityButtonStyleBlackOutline } NS_SWIFT_NAME(PKIdentityButton.Style);
NS_SWIFT_UI_ACTOR
@interface PKIdentityButton : UIControl
+ (instancetype)buttonWithLabel:(PKIdentityButtonLabel)label style:(PKIdentityButtonStyle)style;
- (instancetype)initWithLabel:(PKIdentityButtonLabel)label style:(PKIdentityButtonStyle)style;
@property (nonatomic) CGFloat cornerRadius;
@end
NS_ASSUME_NONNULL_END
#import <PassKit/PKProvisioning.h>  // at the end, as it needs the classes above
#endif
