#import <PassKit/PassKit.h>
#include "apx.h"

// Public constant values from a small Xcode program.
PKPaymentNetwork const PKPaymentNetworkAmex = @"AmEx";
PKPaymentNetwork const PKPaymentNetworkDiscover = @"Discover";
PKPaymentNetwork const PKPaymentNetworkMaestro = @"Maestro";
PKPaymentNetwork const PKPaymentNetworkMasterCard = @"MasterCard";
PKPaymentNetwork const PKPaymentNetworkVisa = @"Visa";
PKContactField const PKContactFieldEmailAddress = @"email";
PKContactField const PKContactFieldPostalAddress = @"post";
// UNDOCUMENTED: what these four say.
PKContactField const PKContactFieldName = @"name", PKContactFieldPhoneNumber = @"phone", PKContactFieldPhoneticName = @"phoneticName";
NSString *const PKPaymentErrorContactFieldUserInfoKey = @"PKPaymentErrorContactField";
NSErrorDomain const PKPaymentErrorDomain = @"PKPaymentErrorDomain";
NSString *const PKPaymentErrorPostalAddressUserInfoKey = @"PKPaymentErrorPostalAddress";
PKPaymentNetwork const PKPaymentNetworkBancontact = @"Bancontact";
PKPaymentNetwork const PKPaymentNetworkCartesBancaires = @"CartesBancaires";
PKPaymentNetwork const PKPaymentNetworkChinaUnionPay = @"ChinaUnionPay";
PKPaymentNetwork const PKPaymentNetworkDankort = @"Dankort";
PKPaymentNetwork const PKPaymentNetworkEftpos = @"Eftpos";
PKPaymentNetwork const PKPaymentNetworkElectron = @"Electron";
PKPaymentNetwork const PKPaymentNetworkElo = @"Elo";
PKPaymentNetwork const PKPaymentNetworkGirocard = @"girocard";
PKPaymentNetwork const PKPaymentNetworkIDCredit = @"iD";
PKPaymentNetwork const PKPaymentNetworkInterac = @"Interac";
PKPaymentNetwork const PKPaymentNetworkJCB = @"JCB";
PKPaymentNetwork const PKPaymentNetworkMada = @"mada";
PKPaymentNetwork const PKPaymentNetworkMir = @"Mir";
PKPaymentNetwork const PKPaymentNetworkPagoBancomat = @"PagoBancomat";
PKPaymentNetwork const PKPaymentNetworkPrivateLabel = @"PrivateLabel";
PKPaymentNetwork const PKPaymentNetworkQuicPay = @"QUICPay";
PKPaymentNetwork const PKPaymentNetworkSuica = @"Suica";
PKPaymentNetwork const PKPaymentNetworkVPay = @"VPay";

@implementation PKPaymentSummaryItem
+ (instancetype)summaryItemWithLabel:(NSString *)label amount:(NSDecimalNumber *)amount {
  return [self summaryItemWithLabel:label amount:amount type:PKPaymentSummaryItemTypeFinal];
}
+ (instancetype)summaryItemWithLabel:(NSString *)label amount:(NSDecimalNumber *)amount type:(PKPaymentSummaryItemType)type {
  PKPaymentSummaryItem *item = [self new];
  item.label = label;
  item.amount = amount;
  item.type = type;
  return item;
}
@end

@implementation PKRecurringPaymentSummaryItem
- (instancetype)init {
  if ((self = [super init])) {
    _intervalUnit = NSCalendarUnitMonth;
    _intervalCount = 1;
  }
  return self;
}
@end
@implementation PKShippingMethod
@end
@implementation PKDeferredPaymentSummaryItem
@end
@implementation PKAutomaticReloadPaymentSummaryItem
@end
@implementation PKContact
@end
@implementation PKLabeledValue
- (instancetype)initWithLabel:(NSString *)label value:(NSString *)value {
  if ((self = [super init])) {
    _label = [label copy];
    _value = [value copy];
  }
  return self;
}
@end
@implementation PKDateComponentsRange
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithStartDateComponents:(NSDateComponents *)start endDateComponents:(NSDateComponents *)end {
  if (!start || !end) return nil;
  if ((self = [super init])) {
    _startDateComponents = [start copy];
    _endDateComponents = [end copy];
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithStartDateComponents:[coder decodeObjectOfClass:NSDateComponents.class forKey:@"start"]
                         endDateComponents:[coder decodeObjectOfClass:NSDateComponents.class forKey:@"end"]];
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_startDateComponents forKey:@"start"];
  [coder encodeObject:_endDateComponents forKey:@"end"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSUInteger)hash { return _startDateComponents.hash ^ _endDateComponents.hash; }
- (BOOL)isEqual:(PKDateComponentsRange *)o {
  return [o isKindOfClass:PKDateComponentsRange.class] && [_startDateComponents isEqual:o->_startDateComponents] && [_endDateComponents isEqual:o->_endDateComponents];
}
@end
@implementation PKAutomaticReloadPaymentRequest
- (instancetype)initWithPaymentDescription:(NSString *)description
                    automaticReloadBilling:(PKAutomaticReloadPaymentSummaryItem *)billing managementURL:(NSURL *)url {
  if ((self = [super init])) {
    _paymentDescription = [description copy];
    _automaticReloadBilling = billing;
    _managementURL = url;
  }
  return self;
}
@end
@implementation PKDeferredPaymentRequest
- (instancetype)initWithPaymentDescription:(NSString *)description deferredBilling:(PKDeferredPaymentSummaryItem *)billing managementURL:(NSURL *)url {
  if ((self = [super init])) {
    _paymentDescription = [description copy];
    _deferredBilling = billing;
    _managementURL = url;
  }
  return self;
}
@end
@implementation PKPaymentTokenContext
- (instancetype)initWithMerchantIdentifier:(NSString *)merchantIdentifier externalIdentifier:(NSString *)externalIdentifier merchantName:(NSString *)merchantName
                            merchantDomain:(NSString *)merchantDomain amount:(NSDecimalNumber *)amount {
  if ((self = [super init])) {
    _merchantIdentifier = [merchantIdentifier copy];
    _externalIdentifier = [externalIdentifier copy];
    _merchantName = [merchantName copy];
    _merchantDomain = [merchantDomain copy];
    _amount = [amount copy];
  }
  return self;
}
@end
@implementation PKPaymentOrderDetails
- (instancetype)initWithOrderTypeIdentifier:(NSString *)orderTypeIdentifier orderIdentifier:(NSString *)orderIdentifier
                              webServiceURL:(NSURL *)webServiceURL authenticationToken:(NSString *)authenticationToken {
  if ((self = [super init])) {
    _orderTypeIdentifier = [orderTypeIdentifier copy];
    _orderIdentifier = [orderIdentifier copy];
    _webServiceURL = [webServiceURL copy];
    _authenticationToken = [authenticationToken copy];
  }
  return self;
}
@end

@implementation PKRecurringPaymentRequest
- (instancetype)initWithPaymentDescription:(NSString *)description regularBilling:(PKRecurringPaymentSummaryItem *)billing
                            managementURL:(NSURL *)url {
  if ((self = [super init])) {
    _paymentDescription = [description copy];
    _regularBilling = billing;
    _managementURL = [url copy];
  }
  return self;
}
@end

@implementation PKPaymentRequest
+ (NSArray *)availableNetworks { return @[]; }
- (instancetype)init {
  if ((self = [super init])) {
    _merchantIdentifier = _countryCode = _currencyCode = @"";
    _supportedNetworks = @[];
    _paymentSummaryItems = @[];
    _multiTokenContexts = @[];
    _shippingContactEditingMode = PKShippingContactEditingModeAvailable;
  }
  return self;
}
static NSError *paymentError(PKPaymentErrorCode code, NSString *key, NSString *value, NSString *description) {
  NSMutableDictionary *info = [NSMutableDictionary new];
  if (key && value) info[key] = value;
  if (description) info[NSLocalizedDescriptionKey] = description;
  return [NSError errorWithDomain:PKPaymentErrorDomain code:code userInfo:info];
}
+ (NSError *)paymentContactInvalidErrorWithContactField:(PKContactField)field localizedDescription:(NSString *)description {
  return paymentError(PKPaymentShippingContactInvalidError, PKPaymentErrorContactFieldUserInfoKey, field, description);
}
static NSError *addressError(PKPaymentErrorCode code, NSString *key, NSString *description) {
  NSMutableDictionary *info = [paymentError(code, PKPaymentErrorContactFieldUserInfoKey, PKContactFieldPostalAddress, description).userInfo mutableCopy];
  if (key) info[PKPaymentErrorPostalAddressUserInfoKey] = key;
  return [NSError errorWithDomain:PKPaymentErrorDomain code:code userInfo:info];
}
+ (NSError *)paymentShippingAddressInvalidErrorWithKey:(NSString *)key localizedDescription:(NSString *)description {
  return addressError(PKPaymentShippingContactInvalidError, key, description);
}
+ (NSError *)paymentBillingAddressInvalidErrorWithKey:(NSString *)key localizedDescription:(NSString *)description {
  return addressError(PKPaymentBillingContactInvalidError, key, description);
}
+ (NSError *)paymentShippingAddressUnserviceableErrorWithLocalizedDescription:(NSString *)description {
  return paymentError(PKPaymentShippingAddressUnserviceableError, nil, nil, description);
}
+ (NSError *)paymentCouponCodeInvalidErrorWithLocalizedDescription:(NSString *)description {
  return paymentError(PKPaymentCouponCodeInvalidError, nil, nil, description);
}
+ (NSError *)paymentCouponCodeExpiredErrorWithLocalizedDescription:(NSString *)description {
  return paymentError(PKPaymentCouponCodeExpiredError, nil, nil, description);
}
@end

@implementation PKPaymentMethod
@end
@implementation PKPaymentToken
@end
@implementation PKPayment
@end

// The base has `errors` for those of its kinds that show the property.
@interface PKPaymentRequestUpdate ()
@property(nonatomic, copy, null_resettable) NSArray<NSError *> *errors;
@end
@implementation PKPaymentRequestUpdate
- (instancetype)init { return [self initWithPaymentSummaryItems:@[]]; }
- (instancetype)initWithPaymentSummaryItems:(NSArray *)items { return [self _apxInitWithErrors:nil items:items methods:nil]; }
- (instancetype)_apxInitWithErrors:(NSArray *)errors items:(NSArray *)items methods:(NSArray *)methods __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    self.errors = errors;
    _status = errors.count ? PKPaymentAuthorizationStatusFailure : PKPaymentAuthorizationStatusSuccess;
    _paymentSummaryItems = [items copy] ?: @[];
    _shippingMethods = [methods copy] ?: @[];
  }
  return self;
}
- (void)setErrors:(NSArray *)errors { _errors = [errors copy] ?: @[]; }
@end
@implementation PKPaymentRequestPaymentMethodUpdate
@dynamic errors;
- (instancetype)initWithErrors:(NSArray *)errors paymentSummaryItems:(NSArray *)items { return [self _apxInitWithErrors:errors items:items methods:nil]; }
@end
@implementation PKPaymentRequestShippingMethodUpdate
@end
@implementation PKPaymentRequestShippingContactUpdate
@dynamic errors;
- (instancetype)initWithErrors:(NSArray *)errors paymentSummaryItems:(NSArray *)items shippingMethods:(NSArray *)methods {
  return [self _apxInitWithErrors:errors items:items methods:methods];
}
@end
@implementation PKPaymentRequestCouponCodeUpdate
@dynamic errors;
- (instancetype)initWithErrors:(NSArray *)errors paymentSummaryItems:(NSArray *)items shippingMethods:(NSArray *)methods {
  return [self _apxInitWithErrors:errors items:items methods:methods];
}
@end
@implementation PKPaymentAuthorizationResult
- (instancetype)initWithStatus:(PKPaymentAuthorizationStatus)status errors:(NSArray *)errors {
  if ((self = [super init])) {
    _status = status;
    self.errors = errors;
  }
  return self;
}
- (void)setErrors:(NSArray *)errors { _errors = [errors copy] ?: @[]; }
@end

@implementation PKPaymentMerchantSession {
  NSDictionary *_session;
}
- (instancetype)initWithDictionary:(NSDictionary *)dictionary {
  if ((self = [super init])) _session = [dictionary copy];
  return self;
}
@end

@implementation PKPaymentRequestMerchantSessionUpdate
- (instancetype)initWithStatus:(PKPaymentAuthorizationStatus)status merchantSession:(PKPaymentMerchantSession *)session {
  if ((self = [super init])) {
    _status = status;
    _session = session;
  }
  return self;
}
@end

// There is no payment service. Never show a prompt or call an authorization delegate.
@implementation PKPaymentAuthorizationController
+ (BOOL)canMakePayments { return NO; }
+ (BOOL)canMakePaymentsUsingNetworks:(NSArray *)networks { return NO; }
+ (BOOL)canMakePaymentsUsingNetworks:(NSArray *)networks capabilities:(PKMerchantCapability)capabilities { return NO; }
- (instancetype)initWithPaymentRequest:(PKPaymentRequest *)request { return [super init]; }
- (void)presentWithCompletion:(void (^)(BOOL))completion {
  apx_gap("PassKit: payment authorization unavailable");
  if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(NO); });
}
- (void)dismissWithCompletion:(void (^)(void))completion {
  if (completion) dispatch_async(dispatch_get_main_queue(), completion);
}
@end

@implementation PKPaymentAuthorizationViewController
+ (BOOL)canMakePayments { return NO; }
+ (BOOL)canMakePaymentsUsingNetworks:(NSArray *)networks { return NO; }
+ (BOOL)canMakePaymentsUsingNetworks:(NSArray *)networks capabilities:(PKMerchantCapability)capabilities { return NO; }
- (instancetype)initWithPaymentRequest:(PKPaymentRequest *)request {
  apx_gap("PassKit: payment authorization unavailable");
  return nil;
}
@end

// Its place, its size and its taps are there, so that a screen with one is laid out and answers. What it says is a plain
// title, not Apple's mark. GUESS: the size it wants.
@implementation PKPaymentButton {
  UILabel *_title;
}
+ (instancetype)buttonWithType:(PKPaymentButtonType)type style:(PKPaymentButtonStyle)style {
  return [[self alloc] initWithPaymentButtonType:type paymentButtonStyle:style];
}
- (instancetype)initWithPaymentButtonType:(PKPaymentButtonType)type paymentButtonStyle:(PKPaymentButtonStyle)style {
  apx_gap("PassKit: a payment button shows a plain title");
  if ((self = [super initWithFrame:CGRectMake(0, 0, 100, 44)])) {
    BOOL black = style == PKPaymentButtonStyleBlack ||
                 (style == PKPaymentButtonStyleAutomatic && self.traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark);
    NSString *verb = type == PKPaymentButtonTypeBuy ? @"Buy with " : type == PKPaymentButtonTypeSetUp ? @"Set up " :
                     type == PKPaymentButtonTypeInStore ? @"Pay with " : type == PKPaymentButtonTypeDonate ? @"Donate with " : @"";
    self.backgroundColor = black ? UIColor.blackColor : UIColor.whiteColor;
    if (style == PKPaymentButtonStyleWhiteOutline) {
      self.layer.borderWidth = 1;
      self.layer.borderColor = UIColor.blackColor.CGColor;
    }
    self.cornerRadius = 4;
    self.clipsToBounds = YES;
    _title = [[UILabel alloc] initWithFrame:self.bounds];
    _title.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _title.text = [verb stringByAppendingString:@"Apple Pay"];
    _title.textAlignment = NSTextAlignmentCenter;
    _title.adjustsFontSizeToFitWidth = YES;
    _title.textColor = black ? UIColor.whiteColor : UIColor.blackColor;
    [self addSubview:_title];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = _title.text;
  }
  return self;
}
- (void)setCornerRadius:(CGFloat)radius {
  _cornerRadius = radius;
  self.layer.cornerRadius = radius;
}
- (CGSize)intrinsicContentSize { return CGSizeMake(MAX(100, _title.intrinsicContentSize.width + 24), 44); }
- (CGSize)sizeThatFits:(CGSize)size { return self.intrinsicContentSize; }
@end
