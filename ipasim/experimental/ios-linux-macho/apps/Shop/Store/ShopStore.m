#import "ShopStore.h"

@implementation Product
- (instancetype)initWithJSON:(NSDictionary *)json {
  if ((self = [super init])) {
    _identifier = [json[@"id"] copy];
    _name = [json[@"name"] copy];
    _category = [json[@"category"] copy];
    _blurb = [json[@"blurb"] copy];
    _colorHex = [json[@"color"] copy];
    _price = [json[@"price"] integerValue];
    _rating = [json[@"rating"] doubleValue];
    _sizes = [json[@"sizes"] copy];
    _onSale = [json[@"sale"] boolValue];
    if (_onSale) _price /= 2;
  }
  return self;
}
@end

@implementation Catalog {
  NSDictionary<NSString *, Product *> *_byIdentifier;
  NSNumberFormatter *_formatter;
}

+ (Catalog *)shared {
  static Catalog *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [Catalog new]; });
  return shared;
}

- (instancetype)init {
  if (!(self = [super init])) return nil;
  NSError *error = nil;
  NSURL *url = [NSBundle.mainBundle URLForResource:@"catalog" withExtension:@"json"];
  NSDictionary *json = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:url] options:0 error:&error];
  NSAssert(json, @"catalog.json: %@", error);
  _banners = [json[@"banners"] copy];
  _categories = [json[@"categories"] copy];
  NSMutableArray *products = [NSMutableArray array];
  for (NSDictionary *item in json[@"products"]) [products addObject:[[Product alloc] initWithJSON:item]];
  _products = [products copy];
  _byIdentifier = [NSDictionary dictionaryWithObjects:products forKeys:[products valueForKey:@"identifier"]];
  _formatter = [NSNumberFormatter new];
  _formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];  // the shop's prices, not the customer's
  _formatter.numberStyle = NSNumberFormatterCurrencyStyle;
  _formatter.currencyCode = json[@"currency"];
  return self;
}

- (Product *)productWithIdentifier:(NSString *)identifier { return _byIdentifier[identifier]; }

- (NSString *)priceText:(NSInteger)cents {
  NSDecimalNumber *amount = [NSDecimalNumber decimalNumberWithMantissa:(unsigned long long)ABS(cents) exponent:-2 isNegative:cents < 0];
  return [_formatter stringFromNumber:amount];
}

@end

NSString *LineKey(Product *product, NSString *size) { return [NSString stringWithFormat:@"%@/%@", product.identifier, size]; }
Product *LineProduct(NSString *line) { return [Catalog.shared productWithIdentifier:[line componentsSeparatedByString:@"/"][0]]; }
NSString *LineSize(NSString *line) { return [line substringFromIndex:[line rangeOfString:@"/"].location + 1]; }

@interface ShopState ()
@property (nonatomic, copy) NSArray<NSString *> *cartOrder;
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *quantities;
@property (nonatomic, copy) NSSet<NSString *> *favourites;
@property (nonatomic, copy, nullable) NSString *category;
@property (nonatomic) SortOrder sort;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *address;
@end

@implementation ShopState

- (instancetype)init {
  if ((self = [super init])) {
    _cartOrder = @[];
    _quantities = @{};
    _favourites = [NSSet set];
    _address = @{};
  }
  return self;
}

- (id)copyWithZone:(NSZone *)zone {
  ShopState *copy = [[ShopState allocWithZone:zone] init];
  copy.cartOrder = self.cartOrder;
  copy.quantities = self.quantities;
  copy.favourites = self.favourites;
  copy.category = self.category;
  copy.sort = self.sort;
  copy.address = self.address;
  return copy;
}

- (NSInteger)itemCount { return [[self.quantities.allValues valueForKeyPath:@"@sum.self"] integerValue]; }

- (NSInteger)total {
  __block NSInteger total = 0;
  [self.quantities enumerateKeysAndObjectsUsingBlock:^(NSString *line, NSNumber *quantity, BOOL *stop) {
    total += LineProduct(line).price * quantity.integerValue;
  }];
  return total;
}

- (NSDictionary *)propertyList {
  return @{@"cart" : self.cartOrder, @"quantities" : self.quantities, @"favourites" : self.favourites.allObjects, @"address" : self.address};
}

- (void)readPropertyList:(NSDictionary *)list {
  self.cartOrder = list[@"cart"] ?: @[];
  self.quantities = list[@"quantities"] ?: @{};
  self.favourites = [NSSet setWithArray:list[@"favourites"] ?: @[]];
  self.address = list[@"address"] ?: @{};
}

@end

static NSString *const ActionQuantity = @"cart/quantity", *const ActionAdd = @"cart/add", *const ActionOrdered = @"cart/ordered",
                       *const ActionFavourite = @"favourite/toggle", *const ActionCategory = @"browse/category",
                       *const ActionSort = @"browse/sort", *const ActionAddress = @"account/address";

@implementation ShopAction
+ (instancetype)type:(NSString *)type payload:(NSDictionary *)payload {
  ShopAction *action = [self new];
  action->_type = [type copy];
  action->_payload = [payload copy];
  return action;
}
+ (instancetype)setQuantity:(NSInteger)quantity ofLine:(NSString *)line {
  return [self type:ActionQuantity payload:@{@"line" : line, @"quantity" : @(quantity)}];
}
+ (instancetype)add:(NSInteger)quantity ofLine:(NSString *)line { return [self type:ActionAdd payload:@{@"line" : line, @"quantity" : @(quantity)}]; }
+ (instancetype)toggleFavourite:(NSString *)product { return [self type:ActionFavourite payload:@{@"product" : product}]; }
+ (instancetype)selectCategory:(NSString *)category { return [self type:ActionCategory payload:category ? @{@"category" : category} : @{}]; }
+ (instancetype)sortBy:(SortOrder)order { return [self type:ActionSort payload:@{@"sort" : @(order)}]; }
+ (instancetype)setAddress:(NSDictionary *)address { return [self type:ActionAddress payload:address]; }
+ (instancetype)orderPlaced { return [self type:ActionOrdered payload:@{}]; }
@end

static ShopState *Reduce(ShopState *old, ShopAction *action) {
  typedef void (^Case)(ShopState *state, NSDictionary *payload);
  static NSDictionary<NSString *, Case> *cases;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    void (^setQuantity)(ShopState *, NSString *, NSInteger) = ^(ShopState *state, NSString *line, NSInteger quantity) {
      NSMutableDictionary *quantities = [state.quantities mutableCopy];
      quantities[line] = quantity > 0 ? @(MIN(quantity, 99)) : nil;
      if (quantity <= 0) {
        state.cartOrder = [state.cartOrder filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF != %@", line]];
      } else if (![state.cartOrder containsObject:line]) {
        state.cartOrder = [state.cartOrder arrayByAddingObject:line];
      }
      state.quantities = quantities;
    };
    cases = @{
      ActionQuantity : ^(ShopState *state, NSDictionary *p) { setQuantity(state, p[@"line"], [p[@"quantity"] integerValue]); },
      ActionAdd : ^(ShopState *state, NSDictionary *p) {
        setQuantity(state, p[@"line"], state.quantities[p[@"line"]].integerValue + [p[@"quantity"] integerValue]);
      },
      ActionOrdered : ^(ShopState *state, NSDictionary *p) {
        state.cartOrder = @[];
        state.quantities = @{};
      },
      ActionFavourite : ^(ShopState *state, NSDictionary *p) {
        NSMutableSet *favourites = [state.favourites mutableCopy];
        if ([favourites containsObject:p[@"product"]]) [favourites removeObject:p[@"product"]];
        else [favourites addObject:p[@"product"]];
        state.favourites = favourites;
      },
      ActionCategory : ^(ShopState *state, NSDictionary *p) { state.category = p[@"category"]; },
      ActionSort : ^(ShopState *state, NSDictionary *p) { state.sort = [p[@"sort"] integerValue]; },
      ActionAddress : ^(ShopState *state, NSDictionary *p) { state.address = p; },
    };
  });
  Case apply = cases[action.type];
  if (!apply) return old;
  ShopState *state = [old copy];
  apply(state, action.payload);
  return state;
}

static NSString *const StoredStateKey = @"shop.state";

@implementation ShopStore {
  NSMapTable<id, ShopSubscriber> *_subscribers;  // weak owners
}

+ (ShopStore *)shared {
  static ShopStore *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [ShopStore new]; });
  return shared;
}

- (instancetype)init {
  if ((self = [super init])) {
    _subscribers = [NSMapTable weakToStrongObjectsMapTable];
    _state = [ShopState new];
    NSDictionary *stored = [NSUserDefaults.standardUserDefaults dictionaryForKey:StoredStateKey];
    if (stored) [_state readPropertyList:stored];
  }
  return self;
}

- (void)dispatch:(ShopAction *)action {
  NSAssert(NSThread.isMainThread, @"dispatch on the main thread");
  ShopState *previous = _state;
  _state = Reduce(previous, action);
  if (_state == previous) return;
  [NSUserDefaults.standardUserDefaults setObject:_state.propertyList forKey:StoredStateKey];
  for (id owner in _subscribers.keyEnumerator.allObjects) {
    ShopSubscriber block = [_subscribers objectForKey:owner];
    if (block) block(_state, previous);
  }
}

- (void)subscribe:(id)owner block:(ShopSubscriber)block {
  [_subscribers setObject:[block copy] forKey:owner];
  block(_state, nil);
}

@end
