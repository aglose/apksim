#import "ACSession.h"
#import "ACKeychain.h"
#import <LocalAuthentication/LocalAuthentication.h>

static NSString * const kServerKey = @"ServerAddress";
static NSString * const kEmailKey = @"LastEmail";
static NSString * const kBiometricsKey = @"UnlockWithBiometrics";
static NSString * const kDeviceAccount = @"device-id";

@interface ACSession () <ACClientDelegate>
@property (nonatomic, readwrite) ACSessionState state;
@property (nonatomic, strong, readwrite) ACClient *client;
@property (nonatomic, strong) ACKeychain *tokenKeychain;
@property (nonatomic, copy) NSString *deviceID;
@property (nonatomic, strong) NSHashTable<id<ACSessionObserver>> *observers;
@end

@implementation ACSession

- (instancetype)init
{
    if ((self = [super init])) {
        _observers = [NSHashTable weakObjectsHashTable];
        _tokenKeychain = [[ACKeychain alloc] initWithService:@"dev.apksim.tests.Account.tokens"];
        _deviceID = [self loadDeviceID];
        [[NSUserDefaults standardUserDefaults] registerDefaults:@{ kServerKey : @"https://account.example.com" }];
        [self openClient];
        [self restore];
    }
    return self;
}

/// Made once; stays through logging out, so that the server knows the device again.
- (NSString *)loadDeviceID
{
    ACKeychain *keychain = [[ACKeychain alloc] initWithService:@"dev.apksim.tests.Account.device"];
    NSData *data = [keychain dataForAccount:kDeviceAccount error:NULL];
    if (data) {
        return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    }
    NSString *identifier = [NSUUID UUID].UUIDString;
    NSError *error = nil;
    if (![keychain setData:[identifier dataUsingEncoding:NSUTF8StringEncoding] forAccount:kDeviceAccount error:&error]) {
        NSLog(@"Account: %@", error);
    }
    return identifier;
}

- (void)openClient
{
    [self.client invalidate];
    self.client = [[ACClient alloc] initWithBaseURL:[NSURL URLWithString:self.serverAddress] deviceID:self.deviceID];
    self.client.delegate = self;
}

- (void)restore
{
    NSString *account = [self.tokenKeychain accounts].firstObject;
    NSData *data = account ? [self.tokenKeychain dataForAccount:account error:NULL] : nil;
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    self.client.tokens = [[ACTokens alloc] initWithJSON:json];
    if (self.client.tokens) {
        _state = self.unlocksWithBiometrics ? ACSessionStateLocked : ACSessionStateLoggedIn;
    }
}

- (NSString *)serverAddress
{
    return [[NSUserDefaults standardUserDefaults] stringForKey:kServerKey];
}

- (void)setServerAddress:(NSString *)address
{
    if ([address isEqualToString:self.serverAddress]) {
        return;
    }
    [[NSUserDefaults standardUserDefaults] setObject:address forKey:kServerKey];
    [self openClient];
}

- (NSString *)lastEmail
{
    return [[NSUserDefaults standardUserDefaults] stringForKey:kEmailKey];
}

- (void)addObserver:(id<ACSessionObserver>)observer
{
    [self.observers addObject:observer];
}

- (void)setState:(ACSessionState)state
{
    if (state == _state) {
        return;
    }
    _state = state;
    for (id<ACSessionObserver> observer in self.observers.allObjects) {
        [observer session:self didChangeState:state];
    }
}

#pragma mark - Logging in and out

- (void)saveTokens:(ACTokens *)tokens
{
    NSData *data = [NSJSONSerialization dataWithJSONObject:tokens.JSON options:0 error:NULL];
    NSError *error = nil;
    if (![self.tokenKeychain setData:data forAccount:self.lastEmail ?: @"" error:&error]) {
        NSLog(@"Account: the tokens could not be saved: %@", error);
    }
}

- (void)authenticate:(NSString *)path JSON:(NSDictionary *)json completion:(void (^)(NSError *))completion
{
    [self.client post:path JSON:json completion:^(NSDictionary *answer, NSError *error) {
        ACTokens *tokens = [[ACTokens alloc] initWithJSON:answer];
        if (!tokens) {
            completion(error ?: [NSError errorWithDomain:ACErrorDomain code:ACErrorServer userInfo:nil]);
            return;
        }
        [[NSUserDefaults standardUserDefaults] setObject:json[@"email"] forKey:kEmailKey];
        self.client.tokens = tokens;
        [self saveTokens:tokens];
        completion(nil);
        self.state = ACSessionStateLoggedIn;
    }];
}

- (void)logInWithEmail:(NSString *)email password:(NSString *)password completion:(void (^)(NSError *))completion
{
    [self authenticate:@"/api/login" JSON:@{ @"email" : email, @"password" : password } completion:completion];
}

- (void)registerName:(NSString *)name email:(NSString *)email password:(NSString *)password completion:(void (^)(NSError *))completion
{
    [self authenticate:@"/api/register" JSON:@{ @"name" : name, @"email" : email, @"password" : password } completion:completion];
}

- (void)forget
{
    for (NSString *account in [self.tokenKeychain accounts]) {
        [self.tokenKeychain removeAccount:account error:NULL];
    }
    NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
    for (NSHTTPCookie *cookie in [storage cookiesForURL:self.client.baseURL]) {
        [storage deleteCookie:cookie];
    }
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kBiometricsKey];
    [self.client resetWithCompletion:^{}];
}

- (void)logOut
{
    NSString *refresh = self.client.tokens.refresh;
    // Tells the server, and forgets everything whether it hears it or not.
    [self.client post:@"/api/logout" JSON:@{ @"refresh" : refresh ?: @"" } completion:^(NSDictionary *json, NSError *error) {
        [self forget];
        self.state = ACSessionStateLoggedOut;
    }];
}

- (void)finishExpiry
{
    self.state = ACSessionStateLoggedOut;
}

- (NSArray<NSString *> *)cookieNames
{
    NSArray<NSHTTPCookie *> *cookies = [[NSHTTPCookieStorage sharedHTTPCookieStorage] cookiesForURL:self.client.baseURL];
    return [[cookies valueForKey:@"name"] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
}

#pragma mark - Face or finger

- (LAContext *)evaluableContext
{
    LAContext *context = [[LAContext alloc] init];
    context.localizedFallbackTitle = @""; // the lock screen has its own button for the password
    return [context canEvaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics error:NULL] ? context : nil;
}

- (BOOL)biometricsAvailable
{
    return [self evaluableContext] != nil;
}

- (NSString *)biometricsName
{
    LAContext *context = [[LAContext alloc] init];
    [context canEvaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics error:NULL]; // sets the type
    return context.biometryType == LABiometryTypeTouchID ? @"Touch ID" : @"Face ID";
}

- (BOOL)unlocksWithBiometrics
{
    return [[NSUserDefaults standardUserDefaults] boolForKey:kBiometricsKey];
}

- (void)evaluateWithReason:(NSString *)reason completion:(void (^)(NSError *))completion
{
    LAContext *context = [self evaluableContext];
    if (!context) {
        completion([NSError errorWithDomain:LAErrorDomain code:LAErrorBiometryNotEnrolled userInfo:nil]);
        return;
    }
    [context evaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics localizedReason:reason reply:^(BOOL success, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ // answers on a queue of its own
            completion(success ? nil : error);
        });
    }];
}

- (void)changeUnlocksWithBiometrics:(BOOL)flag completion:(void (^)(BOOL))completion
{
    [self evaluateWithReason:NSLocalizedString(@"Confirm that this is you.", nil) completion:^(NSError *error) {
        if (!error) {
            [[NSUserDefaults standardUserDefaults] setBool:flag forKey:kBiometricsKey];
        }
        completion(error == nil);
    }];
}

- (void)unlockWithCompletion:(void (^)(NSError *))completion
{
    [self evaluateWithReason:NSLocalizedString(@"Open your account.", nil) completion:^(NSError *error) {
        completion(error);
        if (!error && self.state == ACSessionStateLocked) {
            self.state = ACSessionStateLoggedIn;
        }
    }];
}

- (void)lock
{
    if (self.state == ACSessionStateLoggedIn && self.unlocksWithBiometrics) {
        self.state = ACSessionStateLocked;
    }
}

#pragma mark - ACClientDelegate

- (void)client:(ACClient *)client didRenewTokens:(ACTokens *)tokens
{
    [self saveTokens:tokens];
}

- (void)clientSessionDidExpire:(ACClient *)client
{
    [self forget];
    for (id<ACSessionObserver> observer in self.observers.allObjects) {
        if ([observer respondsToSelector:@selector(sessionDidExpire:)]) {
            [observer sessionDidExpire:self];
        }
    }
}

- (void)client:(ACClient *)client needsPINForRealm:(NSString *)realm failures:(NSInteger)failures completion:(void (^)(NSString *, NSString *))completion
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:realm
                                                                   message:failures > 0 ? NSLocalizedString(@"That PIN was wrong. Try again.", nil) : NSLocalizedString(@"Enter your PIN.", nil)
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.secureTextEntry = YES;
        field.keyboardType = UIKeyboardTypeNumberPad;
        field.placeholder = NSLocalizedString(@"PIN", nil);
        field.accessibilityIdentifier = @"pin";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        completion(nil, nil);
    }]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Open", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        completion(self.lastEmail, weakAlert.textFields.firstObject.text ?: @"");
    }]];
    UIViewController *top = [UIApplication sharedApplication].delegate.window.rootViewController;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) {
        top = top.presentedViewController;
    }
    [top presentViewController:alert animated:YES completion:nil];
}

@end
