// Cards and identity documents need a chip that is not here: whether they can be added is NO, and who tries hears why.
#import <PassKit/PassKit.h>
#import "ApxSystem_Private.h"

PKEncryptionScheme const PKEncryptionSchemeECC_V2 = @"ECC_V2";  // UNDOCUMENTED: the texts, which a bank's server would see
PKEncryptionScheme const PKEncryptionSchemeRSA_V2 = @"RSA_V2";
NSErrorDomain const PKAddSecureElementPassErrorDomain = @"PKAddSecureElementPassErrorDomain";
NSErrorDomain const PKDisbursementErrorDomain = @"PKDisbursementErrorDomain";
NSErrorDomain const PKIdentityErrorDomain = @"PKIdentityErrorDomain";

// ---- Adding a card ----
@implementation PKAddPaymentPassRequestConfiguration
- (instancetype)initWithEncryptionScheme:(PKEncryptionScheme)scheme {
  if (!([scheme isEqual:PKEncryptionSchemeECC_V2] || [scheme isEqual:PKEncryptionSchemeRSA_V2]) || !(self = [super init])) return nil;
  _encryptionScheme = [scheme copy], _cardDetails = @[], _productIdentifiers = [NSSet set];
  return self;
}
@end
@implementation PKAddPaymentPassRequest
@end
@implementation PKAddSecureElementPassConfiguration
@end
@implementation PKAddCarKeyPassConfiguration
@end
static void noCard(UIViewController *vc, void (^close)(void)) {
  apx_gap("PassKit: a card cannot be added, as there is no chip to hold it");
  ApxPlaceholder(vc, @"Wallet", @"Cancel", nil, @"This device cannot hold a card.", close);
}
@implementation PKAddPaymentPassViewController
+ (BOOL)canAddPaymentPass { return NO; }
- (instancetype)initWithRequestConfiguration:(PKAddPaymentPassRequestConfiguration *)configuration delegate:(id<PKAddPaymentPassViewControllerDelegate>)delegate {
  if (!configuration || !(self = [super initWithNibName:nil bundle:nil])) return nil;
  _delegate = delegate;
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  __weak PKAddPaymentPassViewController *weak = self;
  noCard(self, ^{
    // UNDOCUMENTED: the domain of these errors, called as their type is
    NSError *error = [NSError errorWithDomain:@"PKAddPaymentPassError" code:PKAddPaymentPassErrorUnsupported userInfo:nil];
    [weak.delegate addPaymentPassViewController:weak didFinishAddingPaymentPass:nil error:error];
  });
}
@end
@implementation PKAddSecureElementPassViewController
+ (BOOL)canAddSecureElementPassWithConfiguration:(PKAddSecureElementPassConfiguration *)configuration { return NO; }
- (instancetype)initWithConfiguration:(PKAddSecureElementPassConfiguration *)configuration delegate:(id<PKAddSecureElementPassViewControllerDelegate>)delegate {
  if (!configuration || !(self = [super initWithNibName:nil bundle:nil])) return nil;
  _delegate = delegate;
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  __weak PKAddSecureElementPassViewController *weak = self;
  noCard(self, ^{
    NSError *error = [NSError errorWithDomain:PKAddSecureElementPassErrorDomain code:PKAddSecureElementPassDeviceNotSupportedError userInfo:nil];
    [weak.delegate addSecureElementPassViewController:weak didFinishAddingSecureElementPasses:nil error:error];
  });
}
@end

// ---- Paying somebody out ----
@implementation PKDisbursementSummaryItem
@end
@implementation PKInstantFundsOutFeeSummaryItem
@end
@implementation PKDisbursementRequest
- (instancetype)init {
  if ((self = [super init])) _merchantIdentifier = _currencyCode = _regionCode = @"", _summaryItems = @[], _supportedNetworks = @[], _requiredRecipientContactFields = @[];
  return self;
}
+ (NSError *)disbursementContactInvalidErrorWithContactField:(PKContactField)field localizedDescription:(NSString *)description {
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  info[PKPaymentErrorContactFieldUserInfoKey] = field, info[NSLocalizedDescriptionKey] = description;
  return [NSError errorWithDomain:PKDisbursementErrorDomain code:PKDisbursementRecipientContactInvalidError userInfo:info];
}
+ (NSError *)disbursementCardUnsupportedError {
  return [NSError errorWithDomain:PKDisbursementErrorDomain code:PKDisbursementUnsupportedCardError userInfo:nil];
}
@end

// ---- Identity cards ----
@implementation PKIdentityElement {
  NSString *_name;
}
+ (instancetype)_apxNamed:(NSString *)name {
  PKIdentityElement *e = [self new];
  e->_name = name;
  return e;
}
#define ELEMENT(name) + (PKIdentityElement *)name##Element { return [self _apxNamed:@#name]; }
ELEMENT(givenName) ELEMENT(familyName) ELEMENT(name) ELEMENT(portrait) ELEMENT(address) ELEMENT(issuingAuthority) ELEMENT(documentIssueDate)
ELEMENT(documentExpirationDate) ELEMENT(documentNumber) ELEMENT(drivingPrivileges) ELEMENT(age) ELEMENT(dateOfBirth) ELEMENT(sex) ELEMENT(height)
ELEMENT(weight) ELEMENT(eyeColor) ELEMENT(hairColor) ELEMENT(nationality) ELEMENT(placeOfBirth) ELEMENT(signatureUsualMark) ELEMENT(organDonorStatus)
ELEMENT(veteranStatus) ELEMENT(documentDHSComplianceStatus) ELEMENT(dhsTemporaryLawfulStatus)
+ (instancetype)ageThresholdElementWithAge:(NSInteger)age { return [self _apxNamed:[NSString stringWithFormat:@"age %ld", (long)age]]; }
- (BOOL)isEqual:(PKIdentityElement *)o { return self == o || ([o isKindOfClass:[PKIdentityElement class]] && [o->_name isEqual:_name]); }
- (NSUInteger)hash { return _name.hash; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)description { return [NSString stringWithFormat:@"<PKIdentityElement: %@>", _name]; }
@end
@implementation PKIdentityIntentToStore {
  NSInteger _days;  // -1: not at all, 0: for as long as wanted
}
+ (instancetype)_apxFor:(NSInteger)days {
  PKIdentityIntentToStore *i = [self new];
  i->_days = days;
  return i;
}
+ (PKIdentityIntentToStore *)willNotStoreIntent { return [self _apxFor:-1]; }
+ (PKIdentityIntentToStore *)mayStoreIntent { return [self _apxFor:0]; }
+ (instancetype)mayStoreIntentForDays:(NSInteger)days { return [self _apxFor:MAX(days, 1)]; }
- (BOOL)isEqual:(PKIdentityIntentToStore *)o { return self == o || ([o isKindOfClass:[PKIdentityIntentToStore class]] && o->_days == _days); }
- (NSUInteger)hash { return _days; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
#define DESCRIPTOR                                                                                          \
  {                                                                                                         \
    NSMutableArray<PKIdentityElement *> *_all;                                                              \
    NSMutableDictionary<PKIdentityElement *, PKIdentityIntentToStore *> *_intents;                          \
  }                                                                                                         \
  @synthesize issuerIdentifiers = _issuerIdentifiers;                                                       \
  -(instancetype)init {                                                                                     \
    if ((self = [super init])) _all = [NSMutableArray array], _intents = [NSMutableDictionary dictionary], _issuerIdentifiers = @[]; \
    return self;                                                                                            \
  }                                                                                                         \
  -(NSArray<PKIdentityElement *> *)elements { return [_all copy]; }                                         \
  -(PKIdentityIntentToStore *)intentToStoreForElement : (PKIdentityElement *)element { return _intents[element]; } \
  -(void)addElements : (NSArray<PKIdentityElement *> *)elements withIntentToStore : (PKIdentityIntentToStore *)intent { \
    for (PKIdentityElement * e in elements) {                                                               \
      if (!_intents[e]) [_all addObject:e];                                                                 \
      _intents[e] = intent;                                                                                 \
    }                                                                                                       \
  }
@implementation PKIdentityDriversLicenseDescriptor DESCRIPTOR
@end
@implementation PKIdentityNationalIDCardDescriptor DESCRIPTOR
@end
@implementation PKIdentityPhotoIDDescriptor DESCRIPTOR
@end
@implementation PKIdentityAnyOfDescriptor DESCRIPTOR
- (instancetype)initWithDescriptors:(NSArray<id<PKIdentityDocumentDescriptor>> *)descriptors {
  if ((self = [self init])) _descriptors = [descriptors copy];
  return self;
}
@end
@implementation PKIdentityRequest
@end
@implementation PKIdentityDocument
@end
@implementation PKIdentityAuthorizationController
- (void)checkCanRequestDocument:(id<PKIdentityDocumentDescriptor>)descriptor completion:(void (^)(BOOL))completion {
  ApxOnMain(^{ completion(NO); });
}
- (void)requestDocument:(PKIdentityRequest *)request completion:(void (^)(PKIdentityDocument *, NSError *))completion {
  apx_gap("PassKit: there is no identity document to ask for");
  ApxOnMain(^{ completion(nil, [NSError errorWithDomain:PKIdentityErrorDomain code:PKIdentityErrorNotSupported userInfo:nil]); });
}
- (void)cancelRequest {}
@end
@implementation PKIdentityButton {
  UILabel *_title;
}
+ (instancetype)buttonWithLabel:(PKIdentityButtonLabel)label style:(PKIdentityButtonStyle)style { return [[self alloc] initWithLabel:label style:style]; }
- (instancetype)initWithLabel:(PKIdentityButtonLabel)label style:(PKIdentityButtonStyle)style {
  if (!(self = [super initWithFrame:CGRectMake(0, 0, 240, 44)])) return nil;  // UNDOCUMENTED: the size it wants
  NSArray *verbs = @[ @"Verify Identity", @"Verify", @"Verify Age", @"Continue" ];
  _title = [[UILabel alloc] initWithFrame:self.bounds];
  _title.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _title.text = [NSString stringWithFormat:@"%@ with Apple Wallet", verbs[label >= 0 && label < 4 ? label : 0]];
  _title.textAlignment = NSTextAlignmentCenter;
  _title.adjustsFontSizeToFitWidth = YES;
  _title.textColor = UIColor.whiteColor;
  [self addSubview:_title];
  self.backgroundColor = UIColor.blackColor;
  self.layer.borderWidth = style == PKIdentityButtonStyleBlackOutline ? 1 : 0;
  self.layer.borderColor = UIColor.lightGrayColor.CGColor;
  self.cornerRadius = 4;
  self.isAccessibilityElement = YES;
  self.accessibilityTraits = UIAccessibilityTraitButton;
  self.accessibilityLabel = _title.text;
  return self;
}
- (CGFloat)cornerRadius { return self.layer.cornerRadius; }
- (void)setCornerRadius:(CGFloat)radius { self.layer.cornerRadius = radius; }
- (CGSize)intrinsicContentSize { return CGSizeMake(_title.intrinsicContentSize.width + 24, 44); }
- (CGSize)sizeThatFits:(CGSize)size { return self.intrinsicContentSize; }
@end
