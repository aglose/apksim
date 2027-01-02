#import "ACClient.h"

NSErrorDomain const ACErrorDomain = @"ACErrorDomain";
NSString * const ACErrorFieldKey = @"ACErrorField";

static NSError *ACMakeError(ACError code, NSString *message, NSString *field)
{
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    info[NSLocalizedDescriptionKey] = message;
    info[ACErrorFieldKey] = field;
    return [NSError errorWithDomain:ACErrorDomain code:code userInfo:info];
}

@implementation ACTokens

- (instancetype)initWithJSON:(NSDictionary *)json
{
    if ((self = [super init])) {
        _access = [json[@"access"] copy];
        _refresh = [json[@"refresh"] copy];
        if (!_access || !_refresh) {
            return nil;
        }
    }
    return self;
}

- (NSDictionary *)JSON
{
    return @{ @"access" : self.access, @"refresh" : self.refresh };
}

- (id)copyWithZone:(NSZone *)zone
{
    return self; // immutable
}

@end

@interface ACClient () <NSURLSessionTaskDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, copy) NSString *deviceID;
@property (nonatomic, strong) NSMutableArray<void (^)(NSError *error)> *refreshWaiters;
@end

@implementation ACClient

- (instancetype)initWithBaseURL:(NSURL *)baseURL deviceID:(NSString *)deviceID
{
    if ((self = [super init])) {
        _baseURL = baseURL;
        _deviceID = [deviceID copy];
        _refreshWaiters = [NSMutableArray array];
        [self openSession];
    }
    return self;
}

- (void)openSession
{
    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration defaultSessionConfiguration];
    configuration.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyAlways;
    configuration.HTTPAdditionalHeaders = @{ @"X-Device" : self.deviceID, @"Accept-Language" : [NSLocale preferredLanguages].firstObject ?: @"en" };
    self.session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:[NSOperationQueue mainQueue]];
}

- (void)invalidate
{
    [self.session invalidateAndCancel]; // it keeps its delegate, this object, until then
}

#pragma mark - Requests

- (NSMutableURLRequest *)requestForPath:(NSString *)path
{
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:path relativeToURL:self.baseURL]];
    request.timeoutInterval = 20;
    return request;
}

/// What the answer means: the parsed body, or an error with the server's own words.
- (nullable NSDictionary *)JSONWithData:(NSData *)data response:(NSURLResponse *)response error:(NSError **)error
{
    NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
    id json = data.length > 0 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : @{};
    if (![json isKindOfClass:[NSDictionary class]]) {
        json = nil;
    }
    if (status >= 200 && status < 300 && json) {
        return json;
    }
    if (status >= 400 && status < 500) {
        *error = ACMakeError(ACErrorRefused, json[@"message"] ?: NSLocalizedString(@"The server refused.", nil), json[@"field"]);
    } else {
        *error = ACMakeError(ACErrorServer, NSLocalizedString(@"The server has a problem. Try again later.", nil), nil);
    }
    return nil;
}

- (void)post:(NSString *)path JSON:(NSDictionary *)json completion:(ACJSONCompletion)completion
{
    NSMutableURLRequest *request = [self requestForPath:path];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:json options:0 error:NULL];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSDictionary *answer = error ? nil : [self JSONWithData:data response:response error:&error];
        completion(answer, error);
    }] resume];
}

- (void)get:(NSString *)path completion:(ACJSONCompletion)completion
{
    [self get:path mayRenew:YES completion:completion];
}

- (void)get:(NSString *)path mayRenew:(BOOL)mayRenew completion:(ACJSONCompletion)completion
{
    NSString *token = self.tokens.access;
    if (!token) {
        completion(nil, ACMakeError(ACErrorSessionExpired, NSLocalizedString(@"You are not logged in.", nil), nil));
        return;
    }
    NSMutableURLRequest *request = [self requestForPath:path];
    request.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (!error && ((NSHTTPURLResponse *)response).statusCode == 401 && mayRenew) {
            [self renewToken:token completion:^(NSError *renewError) {
                if (renewError) {
                    completion(nil, renewError);
                } else {
                    [self get:path mayRenew:NO completion:completion];
                }
            }];
            return;
        }
        NSDictionary *answer = error ? nil : [self JSONWithData:data response:response error:&error];
        completion(answer, error);
    }] resume];
}

/// One renewal for all requests that failed with the same token.
- (void)renewToken:(NSString *)token completion:(void (^)(NSError *error))completion
{
    if (self.tokens && ![token isEqualToString:self.tokens.access]) {
        completion(nil); // done while this request was on its way
        return;
    }
    [self.refreshWaiters addObject:completion];
    if (self.refreshWaiters.count > 1) {
        return;
    }
    [self post:@"/api/refresh" JSON:@{ @"refresh" : self.tokens.refresh ?: @"" } completion:^(NSDictionary *json, NSError *error) {
        ACTokens *tokens = [[ACTokens alloc] initWithJSON:json];
        BOOL expired = [error.domain isEqualToString:ACErrorDomain] && error.code == ACErrorRefused;
        if (tokens) {
            self.tokens = tokens;
            [self.delegate client:self didRenewTokens:tokens];
        } else if (expired) {
            error = ACMakeError(ACErrorSessionExpired, NSLocalizedString(@"Your session has expired.", nil), nil);
        } else if (!error) {
            error = ACMakeError(ACErrorServer, NSLocalizedString(@"The server has a problem. Try again later.", nil), nil);
        }
        NSArray<void (^)(NSError *)> *waiters = [self.refreshWaiters copy];
        [self.refreshWaiters removeAllObjects];
        for (void (^waiter)(NSError *) in waiters) {
            waiter(tokens ? nil : error);
        }
        if (expired) {
            [self.delegate clientSessionDidExpire:self];
        }
    }];
}

- (void)loadPage:(NSString *)path completion:(void (^)(NSString *, NSError *))completion
{
    NSURLRequest *request = [self requestForPath:path];
    [[self.session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        NSString *text = nil;
        if (error) {
            // as it is
        } else if (http.statusCode >= 300 && http.statusCode < 400) {
            NSURL *target = [NSURL URLWithString:http.allHeaderFields[@"Location"] ?: @"" relativeToURL:http.URL];
            NSString *format = NSLocalizedString(@"This page has moved to %@, which is not part of this service.", nil);
            error = ACMakeError(ACErrorMoved, [NSString stringWithFormat:format, target.host], nil);
        } else if (http.statusCode != 200) {
            error = ACMakeError(ACErrorServer, [NSHTTPURLResponse localizedStringForStatusCode:http.statusCode], nil);
        } else {
            CFStringEncoding encoding = http.textEncodingName ? CFStringConvertIANACharSetNameToEncoding((__bridge CFStringRef)http.textEncodingName) : kCFStringEncodingInvalidId;
            NSStringEncoding chosen = encoding == kCFStringEncodingInvalidId ? NSUTF8StringEncoding : CFStringConvertEncodingToNSStringEncoding(encoding);
            text = [[NSString alloc] initWithData:data encoding:chosen] ?: @"";
        }
        completion(text, error);
    }] resume];
}

- (void)resetWithCompletion:(void (^)(void))completion
{
    self.tokens = nil;
    [self.session resetWithCompletionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.session invalidateAndCancel];
            [self openSession];
            completion();
        });
    }];
}

#pragma mark - NSURLSessionTaskDelegate

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completionHandler
{
    if (![challenge.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodHTTPBasic]) {
        completionHandler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
        return;
    }
    if (challenge.previousFailureCount == 0 && challenge.proposedCredential.hasPassword) {
        completionHandler(NSURLSessionAuthChallengeUseCredential, challenge.proposedCredential); // from the last time
        return;
    }
    NSString *realm = challenge.protectionSpace.realm ?: @"";
    [self.delegate client:self needsPINForRealm:realm failures:challenge.previousFailureCount completion:^(NSString *user, NSString *PIN) {
        if (!PIN) {
            completionHandler(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
            return;
        }
        completionHandler(NSURLSessionAuthChallengeUseCredential,
                          [NSURLCredential credentialWithUser:user password:PIN persistence:NSURLCredentialPersistenceForSession]);
    }];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completionHandler
{
    BOOL sameSite = [request.URL.host isEqualToString:self.baseURL.host] && [request.URL.port ?: @80 isEqual:self.baseURL.port ?: @80];
    completionHandler(sameSite ? request : nil); // nil: the task ends with the redirect itself
}

@end
