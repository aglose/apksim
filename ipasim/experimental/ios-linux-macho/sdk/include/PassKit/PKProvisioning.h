// The extensions of banks and shops that Wallet asks, passes that can be shared, and passes with a balance. PKCards.h imports it, whose classes it needs.
// There is no Wallet and no chip: the control command `wallet` asks the extensions in its place, and what needs the chip says that there is none.
// UNDOCUMENTED: the numbers of the enums, in the order of the documentation.
#ifndef APX_PKPROVISIONING_H
#define APX_PKPROVISIONING_H
#import <PassKit/PassKit.h>
NS_ASSUME_NONNULL_BEGIN
// ---- A bank's cards, offered to Wallet ----
@interface PKIssuerProvisioningExtensionStatus : NSObject
@property (nonatomic, assign) BOOL requiresAuthentication, passEntriesAvailable, remotePassEntriesAvailable;
@end
@interface PKIssuerProvisioningExtensionPassEntry : NSObject
@property (nonatomic, readonly) NSString *identifier, *title;
@property (nonatomic, readonly) CGImageRef art;
@end
@interface PKIssuerProvisioningExtensionPaymentPassEntry : PKIssuerProvisioningExtensionPassEntry
- (nullable instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title art:(CGImageRef)art
                    addRequestConfiguration:(PKAddPaymentPassRequestConfiguration *)configuration;
@property (nonatomic, readonly) PKAddPaymentPassRequestConfiguration *addRequestConfiguration;
@end
@interface PKIssuerProvisioningExtensionHandler : NSObject
- (void)statusWithCompletion:(void (^)(PKIssuerProvisioningExtensionStatus *status))completion;
- (void)passEntriesWithCompletion:(void (^)(NSArray<PKIssuerProvisioningExtensionPassEntry *> *entries))completion;
- (void)remotePassEntriesWithCompletion:(void (^)(NSArray<PKIssuerProvisioningExtensionPassEntry *> *entries))completion;
- (void)generateAddPaymentPassRequestForPassEntryWithIdentifier:(NSString *)identifier configuration:(PKAddPaymentPassRequestConfiguration *)configuration
    certificateChain:(NSArray<NSData *> *)certificates nonce:(NSData *)nonce nonceSignature:(NSData *)nonceSignature
    completionHandler:(void (^)(PKAddPaymentPassRequest *_Nullable request))completion;
@end
typedef NS_ENUM(NSInteger, PKIssuerProvisioningExtensionAuthorizationResult) {
  PKIssuerProvisioningExtensionAuthorizationResultAuthorized, PKIssuerProvisioningExtensionAuthorizationResultCanceled
};
@protocol PKIssuerProvisioningExtensionAuthorizationProviding <NSObject>  // of the controller that signs the user in
@property (nonatomic, copy, nullable) void (^completionHandler)(PKIssuerProvisioningExtensionAuthorizationResult result);
@end

// ---- Paying with a code that is shown ----
typedef NS_ENUM(NSInteger, PKBarcodeEventConfigurationDataType) {
  PKBarcodeEventConfigurationDataTypeSigningCertificate, PKBarcodeEventConfigurationDataTypeSigningKeyMaterial, PKBarcodeEventConfigurationDataTypeUnknown
};
@interface PKBarcodeEventConfigurationRequest : NSObject
@property (nonatomic, readonly) NSString *deviceAccountIdentifier;
@property (nonatomic, readonly) NSData *configurationData;
@property (nonatomic, readonly) PKBarcodeEventConfigurationDataType configurationDataType;
@end
@interface PKBarcodeEventMetadataRequest : NSObject
@property (nonatomic, copy, readonly) NSString *deviceAccountIdentifier, *lastUsedBarcodeIdentifier;
@end
@interface PKBarcodeEventMetadataResponse : NSObject
- (instancetype)initWithPaymentInformation:(NSData *)paymentInformation;
@property (nonatomic, copy) NSData *paymentInformation;
@end
@interface PKBarcodeEventSignatureRequest : NSObject
@property (nonatomic, copy, readonly) NSString *deviceAccountIdentifier, *transactionIdentifier, *barcodeIdentifier, *rawMerchantName, *merchantName, *currencyCode, *transactionStatus;
@property (nonatomic, strong, readonly) NSDate *transactionDate;
@property (nonatomic, strong, readonly) NSNumber *amount;
@property (nonatomic, copy, readonly) NSData *partialSignature;
@end
@interface PKBarcodeEventSignatureResponse : NSObject
- (instancetype)initWithSignedData:(NSData *)signedData;
@property (nonatomic, copy) NSData *signedData;
@end
typedef void (^PKInformationRequestCompletionBlock)(PKBarcodeEventMetadataResponse *response);
typedef void (^PKSignatureRequestCompletionBlock)(PKBarcodeEventSignatureResponse *response);
@protocol PKPaymentInformationRequestHandling
- (void)handleInformationRequest:(PKBarcodeEventMetadataRequest *)infoRequest completion:(PKInformationRequestCompletionBlock)completion;
- (void)handleSignatureRequest:(PKBarcodeEventSignatureRequest *)signatureRequest completion:(PKSignatureRequestCompletionBlock)completion;
- (void)handleConfigurationRequest:(PKBarcodeEventConfigurationRequest *)configurationRequest completion:(void (^)(void))completion;
@end
@interface PKPaymentInformationEventExtension : NSObject
@end

// ---- Passes with a balance, and of public transport: all of them live in the chip, so a pass has no such properties ----
typedef NSString *PKStoredValuePassBalanceType NS_TYPED_ENUM NS_SWIFT_NAME(PKStoredValuePassBalance.BalanceType);
FOUNDATION_EXPORT PKStoredValuePassBalanceType const PKStoredValuePassBalanceTypeCash, PKStoredValuePassBalanceTypeLoyaltyPoints;
@interface PKStoredValuePassBalance : NSObject  // never made
@property (nonatomic, strong, readonly) NSDecimalNumber *amount;
@property (nonatomic, copy, readonly, nullable) NSString *currencyCode;
@property (nonatomic, copy, readonly) PKStoredValuePassBalanceType balanceType;
@property (nonatomic, strong, readonly, nullable) NSDate *expiryDate;
- (BOOL)isEqualToBalance:(PKStoredValuePassBalance *)balance;
@end
@interface PKStoredValuePassProperties : NSObject
+ (nullable instancetype)passPropertiesForPass:(PKPass *)pass;  // nil
@property (nonatomic, assign, readonly, getter=isBlacklisted) BOOL blacklisted;
@property (nonatomic, copy, readonly, nullable) NSDate *expirationDate;
@property (nonatomic, copy, readonly) NSArray<PKStoredValuePassBalance *> *balances;
@end
@interface PKTransitPassProperties : PKStoredValuePassProperties
@property (nonatomic, copy, readonly) NSDecimalNumber *transitBalance;
@property (nonatomic, copy, readonly) NSString *transitBalanceCurrencyCode;
@property (nonatomic, assign, readonly, getter=isInStation) BOOL inStation;
@end
@interface PKSuicaPassProperties : PKTransitPassProperties
@property (nonatomic, assign, readonly, getter=isInShinkansenStation) BOOL inShinkansenStation;
@property (nonatomic, assign, readonly, getter=isBalanceAllowedForCommute) BOOL balanceAllowedForCommute;
@property (nonatomic, assign, readonly, getter=isLowBalanceGateNotificationEnabled) BOOL lowBalanceGateNotificationEnabled;
@property (nonatomic, assign, readonly, getter=isGreenCarTicketUsed) BOOL greenCarTicketUsed;
@end

// ---- Passes of the chip that an app describes, to add or to share them ----
@interface PKAddPassMetadataPreview : NSObject
- (instancetype)initWithPassThumbnail:(CGImageRef)passThumbnail localizedDescription:(NSString *)description;
@property (nonatomic, assign, readonly, nullable) CGImageRef passThumbnailImage;
@property (nonatomic, strong, readonly, nullable) NSString *localizedDescription;
@end
NS_SWIFT_NAME(PKShareablePassMetadata.Preview)
@interface PKShareablePassMetadataPreview : PKAddPassMetadataPreview
- (instancetype)initWithTemplateIdentifier:(NSString *)templateIdentifier;
@property (nonatomic, strong, nullable) NSString *ownerDisplayName;
@property (nonatomic, strong, readonly, nullable) NSString *provisioningTemplateIdentifier;
@end
@interface PKShareablePassMetadata : NSObject
- (nullable instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credentialIdentifier sharingInstanceIdentifier:(NSString *)sharingInstanceIdentifier
                                           cardTemplateIdentifier:(NSString *)templateIdentifier preview:(PKShareablePassMetadataPreview *)preview;
- (nullable instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credentialIdentifier sharingInstanceIdentifier:(NSString *)sharingInstanceIdentifier
                                      cardConfigurationIdentifier:(NSString *)templateIdentifier preview:(PKShareablePassMetadataPreview *)preview;
- (nullable instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credentialIdentifier cardConfigurationIdentifier:(NSString *)cardConfigurationIdentifier
    sharingInstanceIdentifier:(NSString *)sharingInstanceIdentifier passThumbnailImage:(CGImageRef)passThumbnailImage ownerDisplayName:(NSString *)ownerDisplayName
    localizedDescription:(NSString *)localizedDescription;
- (nullable instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credentialIdentifier sharingInstanceIdentifier:(NSString *)sharingInstanceIdentifier
    passThumbnailImage:(CGImageRef)passThumbnailImage ownerDisplayName:(NSString *)ownerDisplayName localizedDescription:(NSString *)localizedDescription
    accountHash:(NSString *)accountHash templateIdentifier:(NSString *)templateIdentifier relyingPartyIdentifier:(NSString *)relyingPartyIdentifier
    requiresUnifiedAccessCapableDevice:(BOOL)requiresUnifiedAccessCapableDevice;
@property (nonatomic, strong, readonly) NSString *credentialIdentifier, *sharingInstanceIdentifier, *cardTemplateIdentifier, *cardConfigurationIdentifier, *templateIdentifier;
@property (nonatomic, strong, readonly) PKShareablePassMetadataPreview *preview;
@property (nonatomic, readonly) CGImageRef passThumbnailImage;
@property (nonatomic, strong, readonly) NSString *localizedDescription, *ownerDisplayName;
@property (nonatomic, strong) NSString *accountHash, *relyingPartyIdentifier, *serverEnvironmentIdentifier;
@property (nonatomic, assign) BOOL requiresUnifiedAccessCapableDevice;
@end
typedef NS_ENUM(NSUInteger, PKAddShareablePassConfigurationPrimaryAction) {
  PKAddShareablePassConfigurationPrimaryActionAdd, PKAddShareablePassConfigurationPrimaryActionShare
} NS_SWIFT_NAME(PKAddShareablePassConfiguration.PrimaryAction);
@interface PKAddShareablePassConfiguration : PKAddSecureElementPassConfiguration  // Apple's servers make one: every request fails
+ (void)configurationForPassMetadata:(NSArray<PKShareablePassMetadata *> *)passMetadata primaryAction:(PKAddShareablePassConfigurationPrimaryAction)action
                          completion:(void (^)(PKAddShareablePassConfiguration *_Nullable configuration, NSError *_Nullable error))completion;
+ (void)configurationForPassMetadata:(NSArray<PKShareablePassMetadata *> *)passMetadata provisioningPolicyIdentifier:(NSString *)provisioningPolicyIdentifier
                       primaryAction:(PKAddShareablePassConfigurationPrimaryAction)action
                          completion:(void (^)(PKAddShareablePassConfiguration *_Nullable configuration, NSError *_Nullable error))completion;
@property (nonatomic, readonly) PKAddShareablePassConfigurationPrimaryAction primaryAction;
@property (nonatomic, readonly) NSArray<PKShareablePassMetadata *> *credentialsMetadata;
@property (nonatomic, readonly) NSString *provisioningPolicyIdentifier;
@end
typedef NS_ENUM(NSInteger, PKAddIdentityDocumentType) { PKAddIdentityDocumentTypeIDCard, PKAddIdentityDocumentTypeMDL, PKAddIdentityDocumentTypePhotoID };
@interface PKIdentityDocumentMetadata : NSObject
@property (nonatomic, strong, readonly) NSString *credentialIdentifier, *sharingInstanceIdentifier, *cardTemplateIdentifier, *cardConfigurationIdentifier, *issuingCountryCode;
@property (nonatomic, strong) NSString *serverEnvironmentIdentifier;
@property (nonatomic, assign, readonly) PKAddIdentityDocumentType documentType;
@end
@interface PKAddIdentityDocumentMetadata : PKIdentityDocumentMetadata
- (nullable instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credentialIdentifier sharingInstanceIdentifier:(NSString *)sharingInstanceIdentifier
    cardTemplateIdentifier:(NSString *)templateIdentifier issuingCountryCode:(NSString *)issuingCountryCode documentType:(PKAddIdentityDocumentType)documentType
    preview:(PKAddPassMetadataPreview *)preview;
@property (nonatomic, strong, readonly) PKAddPassMetadataPreview *preview;
@end
@interface PKJapanIndividualNumberCardMetadata : PKIdentityDocumentMetadata
- (nullable instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credentialIdentifier sharingInstanceIdentifier:(NSString *)sharingInstanceIdentifier
                                           cardTemplateIdentifier:(NSString *)templateIdentifier preview:(PKAddPassMetadataPreview *)preview;
- (nullable instancetype)initWithProvisioningCredentialIdentifier:(NSString *)credentialIdentifier sharingInstanceIdentifier:(NSString *)sharingInstanceIdentifier
                                      cardConfigurationIdentifier:(NSString *)cardConfigurationIdentifier preview:(PKAddPassMetadataPreview *)preview;
@property (nonatomic, copy, nullable) NSString *authenticationPassword, *signingPassword;
@property (nonatomic, strong) PKAddPassMetadataPreview *preview;
@end
@interface PKAddIdentityDocumentConfiguration : PKAddSecureElementPassConfiguration
+ (void)configurationForMetadata:(PKIdentityDocumentMetadata *)metadata
                      completion:(void (^)(PKAddIdentityDocumentConfiguration *_Nullable configuration, NSError *_Nullable error))completion;
@property (nonatomic, readonly) PKIdentityDocumentMetadata *metadata;
@end
FOUNDATION_EXPORT NSErrorDomain const PKShareSecureElementPassErrorDomain;
typedef NS_ERROR_ENUM(PKShareSecureElementPassErrorDomain, PKShareSecureElementPassErrorCode) { PKShareSecureElementPassSetupError, PKShareSecureElementPassUnknownError };
typedef NS_ENUM(NSInteger, PKShareSecureElementPassResult) {
  PKShareSecureElementPassResultCanceled, PKShareSecureElementPassResultFailed, PKShareSecureElementPassResultShared
};
@class PKShareSecureElementPassViewController;
NS_SWIFT_UI_ACTOR
@protocol PKShareSecureElementPassViewControllerDelegate <NSObject>
- (void)shareSecureElementPassViewController:(PKShareSecureElementPassViewController *)controller didFinishWithResult:(PKShareSecureElementPassResult)result;
@optional
- (void)shareSecureElementPassViewController:(PKShareSecureElementPassViewController *)controller didCreateShareURL:(nullable NSURL *)universalShareURL
                              activationCode:(nullable NSString *)activationCode;
@end
NS_SWIFT_UI_ACTOR
@interface PKShareSecureElementPassViewController : UIViewController
- (nullable instancetype)initWithSecureElementPass:(PKSecureElementPass *)pass delegate:(nullable id<PKShareSecureElementPassViewControllerDelegate>)delegate;
@property (nonatomic, weak, nullable) id<PKShareSecureElementPassViewControllerDelegate> delegate;
@property (nonatomic, assign) BOOL promptToShareURL;
@end

// ---- A car that is opened by a key of the chip ----
FOUNDATION_EXPORT NSErrorDomain const PKVehicleConnectionErrorDomain;
typedef NS_ERROR_ENUM(PKVehicleConnectionErrorDomain, PKVehicleConnectionErrorCode) {
  PKVehicleConnectionErrorCodeSessionNotActive, PKVehicleConnectionErrorCodeSessionUnableToStart, PKVehicleConnectionErrorCodeUnknown
};
typedef NS_ENUM(NSInteger, PKVehicleConnectionSessionConnectionState) {
  PKVehicleConnectionSessionConnectionStateConnected, PKVehicleConnectionSessionConnectionStateConnecting, PKVehicleConnectionSessionConnectionStateDisconnected,
  PKVehicleConnectionSessionConnectionStateFailedToConnect
} NS_SWIFT_NAME(PKVehicleConnectionSession.ConnectionState);
@protocol PKVehicleConnectionDelegate <NSObject>
- (void)sessionDidChangeConnectionState:(PKVehicleConnectionSessionConnectionState)newState;
- (void)sessionDidReceiveData:(NSData *)data;
@end
@interface PKVehicleConnectionSession : NSObject  // never made
+ (void)sessionForPass:(PKSecureElementPass *)pass delegate:(id<PKVehicleConnectionDelegate>)delegate
            completion:(void (^)(PKVehicleConnectionSession *_Nullable session, NSError *_Nullable error))completion;
@property (nonatomic, weak, readonly, nullable) id<PKVehicleConnectionDelegate> delegate;
@property (nonatomic, assign, readonly) PKVehicleConnectionSessionConnectionState connectionStatus;
- (BOOL)sendData:(NSData *)message error:(NSError **)error;
- (void)invalidate;
@end

// ---- More of the library ----
typedef NS_ENUM(NSInteger, PKPassLibraryAuthorizationStatus) {
  PKPassLibraryAuthorizationStatusAuthorized, PKPassLibraryAuthorizationStatusDenied, PKPassLibraryAuthorizationStatusNotDetermined,
  PKPassLibraryAuthorizationStatusRestricted
} NS_SWIFT_NAME(PKPassLibrary.AuthorizationStatus);
typedef NS_ENUM(NSInteger, PKPassLibraryCapability) { PKPassLibraryCapabilityBackgroundAddPasses } NS_SWIFT_NAME(PKPassLibrary.Capability);
@interface PKPassLibrary (ApxMore)
- (PKPassLibraryAuthorizationStatus)authorizationStatusForCapability:(PKPassLibraryCapability)capability;
- (void)requestAuthorizationForCapability:(PKPassLibraryCapability)capability completion:(void (^)(PKPassLibraryAuthorizationStatus status))completion;
- (void)addPassesWithData:(NSArray<NSData *> *)passesData completionHandler:(nullable void (^)(PKPassLibraryAddPassesStatus status))completionHandler;
- (void)addPassesFromArchiveWithData:(NSData *)passesArchiveData completionHandler:(nullable void (^)(PKPassLibraryAddPassesStatus status))completionHandler;
- (void)addPassesFromArchiveAtFileURL:(NSURL *)passesArchiveFileURL completionHandler:(nullable void (^)(PKPassLibraryAddPassesStatus status))completionHandler;
- (NSSet<PKSecureElementPass *> *)passesWithReaderIdentifier:(NSString *)readerIdentifier;
- (void)openPaymentSetupWithMerchantIdentifier:(NSString *)merchantIdentifier;
- (void)serviceProviderDataForSecureElementPass:(PKSecureElementPass *)secureElementPass
                                     completion:(void (^)(NSData *_Nullable serviceProviderData, NSError *_Nullable error))completion;
- (void)encryptedServiceProviderDataForSecureElementPass:(PKSecureElementPass *)secureElementPass
                                              completion:(void (^)(NSDictionary *_Nullable encryptedServiceProviderData, NSError *_Nullable error))completion;
- (void)signData:(NSData *)signData withSecureElementPass:(PKSecureElementPass *)secureElementPass
      completion:(void (^)(NSData *_Nullable signedData, NSData *_Nullable signature, NSError *_Nullable error))completion;
@end
NS_ASSUME_NONNULL_END
#endif
