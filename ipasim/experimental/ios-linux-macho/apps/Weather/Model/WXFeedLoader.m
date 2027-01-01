#import "WXFeedLoader.h"

static NSString * const WXBaseURLKey = @"FeedBaseURL";

@implementation WXFeedLoader

@synthesize delegate = _delegate;

+ (NSURL *)baseURL
{
    NSString *string = [[NSUserDefaults standardUserDefaults] stringForKey:WXBaseURLKey];
    return [NSURL URLWithString:string ? string : @"https://weather.invalid"];
}

+ (void)setBaseURL:(NSURL *)url
{
    [[NSUserDefaults standardUserDefaults] setObject:[url absoluteString] forKey:WXBaseURLKey];
}

- (void)dealloc
{
    [_task cancel];
    [_task release];
    [super dealloc];
}

- (BOOL)isLoading
{
    return _task != nil;
}

- (void)cancel
{
    [_task cancel];
    [_task release];
    _task = nil;
}

- (void)load:(NSString *)path parameters:(NSArray *)items
{
    [self cancel];
    NSURLComponents *components = [NSURLComponents componentsWithURL:[[self class] baseURL] resolvingAgainstBaseURL:NO];
    [components setPath:path];
    [components setQueryItems:items];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[components URL]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:15.0];
    [request setValue:@"application/xml" forHTTPHeaderField:@"Accept"];

    NSNumber *generation = [NSNumber numberWithUnsignedInteger:++_generation];
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        WXFeedParser *parser = nil;
        if (error == nil && [(NSHTTPURLResponse *)response statusCode] != 200) {
            NSString *message = [NSString stringWithFormat:NSLocalizedString(@"The weather service answered: %@.", nil),
                [NSHTTPURLResponse localizedStringForStatusCode:[(NSHTTPURLResponse *)response statusCode]]];
            error = [NSError errorWithDomain:@"WXFeedErrorDomain" code:2 userInfo:[NSDictionary dictionaryWithObject:message forKey:NSLocalizedDescriptionKey]];
        }
        if (error == nil) {
            parser = [[[WXFeedParser alloc] init] autorelease];
            if (![parser parseData:data error:&error])
                parser = nil;
        }
        NSDictionary *result = [NSDictionary dictionaryWithObjectsAndKeys:
            generation, @"generation",
            parser ? (id)parser : (id)error, @"result", nil];
        [self performSelectorOnMainThread:@selector(taskDidFinish:) withObject:result waitUntilDone:NO];
    }];
    _task = [task retain];
    [_task resume];
}

- (void)taskDidFinish:(NSDictionary *)info
{
    if (_task == nil || [[info objectForKey:@"generation"] unsignedIntegerValue] != _generation)
        return; // cancelled or replaced
    [_task release];
    _task = nil;
    id result = [info objectForKey:@"result"];
    if ([result isKindOfClass:[WXFeedParser class]])
        [_delegate feedLoader:self didFinishWithParser:result];
    else
        [_delegate feedLoader:self didFailWithError:result];
}

- (void)loadForecastForCity:(WXCity *)city
{
    [self load:@"/forecast.xml" parameters:[NSArray arrayWithObject:[NSURLQueryItem queryItemWithName:@"city" value:[city identifier]]]];
}

- (void)loadForecastForCoordinate:(CLLocationCoordinate2D)coordinate
{
    [self load:@"/forecast.xml" parameters:[NSArray arrayWithObjects:
        [NSURLQueryItem queryItemWithName:@"lat" value:[NSString stringWithFormat:@"%.3f", coordinate.latitude]],
        [NSURLQueryItem queryItemWithName:@"lon" value:[NSString stringWithFormat:@"%.3f", coordinate.longitude]], nil]];
}

- (void)loadCitiesMatching:(NSString *)text
{
    [self load:@"/cities.xml" parameters:[NSArray arrayWithObject:[NSURLQueryItem queryItemWithName:@"q" value:text]]];
}

@end
