// One immutable state, changed only by dispatching actions through a reducer.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface Product : NSObject
@property (nonatomic, readonly, copy) NSString *identifier, *name, *category, *blurb, *colorHex;
@property (nonatomic, readonly) NSInteger price;  // cents
@property (nonatomic, readonly) double rating;
@property (nonatomic, readonly, copy) NSArray<NSString *> *sizes;
@property (nonatomic, readonly) BOOL onSale;
@end

@interface Catalog : NSObject
@property (class, nonatomic, readonly) Catalog *shared;
@property (nonatomic, readonly, copy) NSArray<NSDictionary<NSString *, NSString *> *> *banners;
@property (nonatomic, readonly, copy) NSArray<NSString *> *categories;
@property (nonatomic, readonly, copy) NSArray<Product *> *products;
- (nullable Product *)productWithIdentifier:(NSString *)identifier;
- (NSString *)priceText:(NSInteger)cents;
@end

typedef NS_ENUM(NSInteger, SortOrder) { SortFeatured, SortPrice, SortRating };

@interface ShopState : NSObject <NSCopying>
@property (nonatomic, readonly, copy) NSArray<NSString *> *cartOrder;                    // line keys: "v1/M"
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSNumber *> *quantities;  // by line key
@property (nonatomic, readonly, copy) NSSet<NSString *> *favourites;
@property (nonatomic, readonly, copy, nullable) NSString *category;  // nil: all
@property (nonatomic, readonly) SortOrder sort;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSString *> *address;
@property (nonatomic, readonly) NSInteger itemCount;
@property (nonatomic, readonly) NSInteger total;
@end

@interface ShopAction : NSObject
@property (nonatomic, readonly, copy) NSString *type;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, id> *payload;
+ (instancetype)setQuantity:(NSInteger)quantity ofLine:(NSString *)line;
+ (instancetype)add:(NSInteger)quantity ofLine:(NSString *)line;
+ (instancetype)toggleFavourite:(NSString *)product;
+ (instancetype)selectCategory:(nullable NSString *)category;
+ (instancetype)sortBy:(SortOrder)order;
+ (instancetype)setAddress:(NSDictionary<NSString *, NSString *> *)address;
+ (instancetype)orderPlaced;
@end

typedef void (^ShopSubscriber)(ShopState *state, ShopState *_Nullable previous);

@interface ShopStore : NSObject
@property (class, nonatomic, readonly) ShopStore *shared;
@property (nonatomic, readonly) ShopState *state;
- (void)dispatch:(ShopAction *)action;
// Calls block now and after each change, until owner goes away.
- (void)subscribe:(id)owner block:(ShopSubscriber)block;
@end

NSString *LineKey(Product *product, NSString *size);
Product *_Nullable LineProduct(NSString *line);
NSString *LineSize(NSString *line);
#define L(key) NSLocalizedString(key, nil)

NS_ASSUME_NONNULL_END
