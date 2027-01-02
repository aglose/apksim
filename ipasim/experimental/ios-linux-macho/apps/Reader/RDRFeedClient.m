#import "RDRFeedClient.h"

@interface RDRFeedClient ()
@property (nonatomic, copy) NSURL *feedURL;
@property (nonatomic, strong) NSURLSession *session;
@end

@implementation RDRFeedClient

- (instancetype)initWithFeedURL:(NSURL *)feedURL {
    if ((self = [super init])) {
        _feedURL = [feedURL copy];
        NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration defaultSessionConfiguration];
        configuration.timeoutIntervalForRequest = 20;
        configuration.HTTPAdditionalHeaders = @{
            @"Accept" : @"application/json",
            @"User-Agent" : [NSString stringWithFormat:@"Reader/%@", [NSBundle mainBundle].infoDictionary[@"CFBundleShortVersionString"]],
        };
        _session = [NSURLSession sessionWithConfiguration:configuration];
    }
    return self;
}

- (void)dealloc {
    [_session finishTasksAndInvalidate];
}

- (NSURL *)URLForPage:(NSInteger)page {
    if (page <= 1) {
        return self.feedURL;
    }
    NSURLComponents *components = [NSURLComponents componentsWithURL:self.feedURL resolvingAgainstBaseURL:YES];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray arrayWithArray:components.queryItems ?: @[]];
    [items addObject:[NSURLQueryItem queryItemWithName:@"page" value:@(page).stringValue]];
    components.queryItems = items;
    return components.URL;
}

- (NSURLSessionTask *)fetchPage:(NSInteger)page completion:(RDRFeedCompletion)completion {
    NSURL *url = [self URLForPage:page];
    NSURLSessionDataTask *task = [self.session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) {
            return;
        }
        RDRFeedPage *result = nil;
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        if (!error && (status < 200 || status > 299)) {
            NSString *format = NSLocalizedString(@"The server answered with an error (%ld).", nil);
            error = [NSError errorWithDomain:RDRErrorDomain
                                        code:RDRErrorBadResponse
                                    userInfo:@{ NSLocalizedDescriptionKey : [NSString stringWithFormat:format, (long)status] }];
        }
        if (!error) {
            result = [[RDRFeedPage alloc] initWithData:data baseURL:response.URL ?: url error:&error];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(result, error);
        });
    }];
    [task resume];
    return task;
}

@end
