#import "RDRArticle.h"

NSErrorDomain const RDRErrorDomain = @"RDRErrorDomain";

/// A non-blank string, or nil for null, numbers, missing keys...
static NSString *RDRStringOrNil(id value) {
    if (![value isKindOfClass:[NSString class]]) {
        return nil;
    }
    NSString *trimmed = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return trimmed.length > 0 ? trimmed : nil;
}

static NSDate *RDRDateOrNil(id value) {
    static NSISO8601DateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSISO8601DateFormatter alloc] init];
    });
    if ([value isKindOfClass:[NSNumber class]]) {
        return [NSDate dateWithTimeIntervalSince1970:[value doubleValue]];
    }
    NSString *string = RDRStringOrNil(value);
    return string ? [formatter dateFromString:string] : nil;
}

@implementation RDRBlock

- (instancetype)initWithJSONObject:(id)object baseURL:(NSURL *)baseURL {
    if (![object isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSString *text = RDRStringOrNil(object[@"text"]);
    if (!text) {
        return nil;
    }
    if ((self = [super init])) {
        static NSDictionary<NSString *, NSNumber *> *kinds;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            kinds = @{
                @"p" : @(RDRBlockKindParagraph),
                @"h" : @(RDRBlockKindHeading),
                @"quote" : @(RDRBlockKindQuote),
                @"link" : @(RDRBlockKindLink),
            };
        });
        _text = [text copy];
        NSString *type = RDRStringOrNil(object[@"type"]);
        _kind = type ? kinds[type].integerValue : RDRBlockKindParagraph;
        NSString *href = RDRStringOrNil(object[@"href"]);
        _URL = href ? [[NSURL URLWithString:href relativeToURL:baseURL] absoluteURL] : nil;
    }
    return self;
}

+ (BOOL)supportsSecureCoding {
    return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _kind = [coder decodeIntegerForKey:@"kind"];
        _text = [[coder decodeObjectOfClass:[NSString class] forKey:@"text"] copy] ?: @"";
        _URL = [coder decodeObjectOfClass:[NSURL class] forKey:@"url"];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeInteger:self.kind forKey:@"kind"];
    [coder encodeObject:self.text forKey:@"text"];
    [coder encodeObject:self.URL forKey:@"url"];
}

@end

@implementation RDRArticle

- (instancetype)initWithJSONObject:(id)object baseURL:(NSURL *)baseURL {
    if (![object isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    id identifier = object[@"id"];
    if ([identifier isKindOfClass:[NSNumber class]]) {
        identifier = [identifier stringValue];
    }
    identifier = RDRStringOrNil(identifier);
    if (!identifier) {
        return nil;
    }
    if ((self = [super init])) {
        _identifier = [identifier copy];
        _title = [RDRStringOrNil(object[@"title"]) ?: NSLocalizedString(@"Untitled", nil) copy];
        _author = [RDRStringOrNil(object[@"author"]) copy];
        _summary = [RDRStringOrNil(object[@"summary"]) copy];
        _publishedDate = RDRDateOrNil(object[@"published_at"]);
        NSString *image = RDRStringOrNil(object[@"image"]);
        _imageURL = image ? [[NSURL URLWithString:image relativeToURL:baseURL] absoluteURL] : nil;

        NSMutableArray<RDRBlock *> *body = [NSMutableArray array];
        id blocks = object[@"body"];
        if ([blocks isKindOfClass:[NSArray class]]) {
            for (id entry in blocks) {
                RDRBlock *block = [[RDRBlock alloc] initWithJSONObject:entry baseURL:baseURL];
                if (block) {
                    [body addObject:block];
                }
            }
        }
        _body = [body copy];
    }
    return self;
}

+ (BOOL)supportsSecureCoding {
    return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _identifier = [coder decodeObjectOfClass:[NSString class] forKey:@"id"];
        _title = [coder decodeObjectOfClass:[NSString class] forKey:@"title"];
        _author = [coder decodeObjectOfClass:[NSString class] forKey:@"author"];
        _summary = [coder decodeObjectOfClass:[NSString class] forKey:@"summary"];
        _publishedDate = [coder decodeObjectOfClass:[NSDate class] forKey:@"published"];
        _imageURL = [coder decodeObjectOfClass:[NSURL class] forKey:@"image"];
        NSSet *classes = [NSSet setWithObjects:[NSArray class], [RDRBlock class], nil];
        _body = [coder decodeObjectOfClasses:classes forKey:@"body"] ?: @[];
        if (!_identifier || !_title) {
            return nil;
        }
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.identifier forKey:@"id"];
    [coder encodeObject:self.title forKey:@"title"];
    [coder encodeObject:self.author forKey:@"author"];
    [coder encodeObject:self.summary forKey:@"summary"];
    [coder encodeObject:self.publishedDate forKey:@"published"];
    [coder encodeObject:self.imageURL forKey:@"image"];
    [coder encodeObject:self.body forKey:@"body"];
}

- (BOOL)isEqual:(id)object {
    return [object isKindOfClass:[RDRArticle class]] && [self.identifier isEqualToString:[object identifier]];
}

- (NSUInteger)hash {
    return self.identifier.hash;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<%@ %@ \"%@\">", NSStringFromClass([self class]), self.identifier, self.title];
}

@end

@implementation RDRFeedPage

- (instancetype)initWithData:(NSData *)data baseURL:(NSURL *)baseURL error:(NSError **)error {
    NSError *parseError = nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&parseError];
    id entries = [root isKindOfClass:[NSDictionary class]] ? root[@"articles"] : nil;
    if (![entries isKindOfClass:[NSArray class]]) {
        if (error) {
            NSMutableDictionary *info = [NSMutableDictionary dictionary];
            info[NSLocalizedDescriptionKey] = NSLocalizedString(@"This address does not serve a news feed.", nil);
            info[NSUnderlyingErrorKey] = parseError;
            *error = [NSError errorWithDomain:RDRErrorDomain code:RDRErrorBadFeed userInfo:info];
        }
        return nil;
    }
    if ((self = [super init])) {
        NSMutableArray<RDRArticle *> *articles = [NSMutableArray arrayWithCapacity:[entries count]];
        [entries enumerateObjectsUsingBlock:^(id entry, NSUInteger index, BOOL *stop) {
            RDRArticle *article = [[RDRArticle alloc] initWithJSONObject:entry baseURL:baseURL];
            if (article) {
                [articles addObject:article];
            } else {
                NSLog(@"Reader: skipping entry %lu, which has no identifier", (unsigned long)index);
            }
        }];
        _articles = [articles copy];
        _feedTitle = [RDRStringOrNil(root[@"title"]) copy];
        id next = root[@"next_page"];
        _nextPage = [next isKindOfClass:[NSNumber class]] ? [next integerValue] : 0;
    }
    return self;
}

@end
