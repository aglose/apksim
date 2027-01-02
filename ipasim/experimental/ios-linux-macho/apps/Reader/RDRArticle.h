#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, RDRBlockKind) {
    RDRBlockKindParagraph,
    RDRBlockKindHeading,
    RDRBlockKindQuote,
    RDRBlockKindLink,
};

/// One piece of an article's body.
@interface RDRBlock : NSObject <NSSecureCoding>
@property (nonatomic, readonly) RDRBlockKind kind;
@property (nonatomic, copy, readonly) NSString *text;
@property (nonatomic, copy, readonly, nullable) NSURL *URL;
@end

@interface RDRArticle : NSObject <NSSecureCoding>
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, copy, readonly, nullable) NSString *author;
@property (nonatomic, copy, readonly, nullable) NSString *summary;
@property (nonatomic, strong, readonly, nullable) NSDate *publishedDate;
@property (nonatomic, copy, readonly, nullable) NSURL *imageURL;
@property (nonatomic, copy, readonly) NSArray<RDRBlock *> *body;

/// nil when the entry has no usable identifier. Every other field may be missing, null or of the wrong type.
- (nullable instancetype)initWithJSONObject:(id)object baseURL:(NSURL *)baseURL;
- (instancetype)init NS_UNAVAILABLE;
@end

/// What the server answers for one page of the feed.
@interface RDRFeedPage : NSObject
@property (nonatomic, copy, readonly, nullable) NSString *feedTitle;
@property (nonatomic, copy, readonly) NSArray<RDRArticle *> *articles;
@property (nonatomic, readonly) NSInteger nextPage; // 0 on the last page
- (nullable instancetype)initWithData:(NSData *)data baseURL:(NSURL *)baseURL error:(NSError **)error;
@end

extern NSErrorDomain const RDRErrorDomain;
typedef NS_ERROR_ENUM(RDRErrorDomain, RDRError) {
    RDRErrorBadResponse = 1,
    RDRErrorBadFeed = 2,
};

NS_ASSUME_NONNULL_END
