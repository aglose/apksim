//  FuelEntry.h - one fill-up of one vehicle.

@interface FuelEntry : NSObject <NSCoding, NSCopying> {
  NSString *vehicle_;
  NSDate *date_;
  double distance_;
  double litres_;
  NSDecimalNumber *price_;
  NSString *note_;
  BOOL fullTank_;
}

@property (nonatomic, copy) NSString *vehicle;
@property (nonatomic, retain) NSDate *date;
@property (nonatomic, assign) double distance;  // km
@property (nonatomic, assign) double litres;
@property (nonatomic, retain) NSDecimalNumber *price;  // per litre
@property (nonatomic, copy) NSString *note;
@property (nonatomic, assign, getter=isFullTank) BOOL fullTank;
@property (nonatomic, readonly) double economy;  // l/100 km
@property (nonatomic, readonly) NSDecimalNumber *cost;

+ (NSInteger)liveCount;
+ (FuelEntry *)entryWithDictionary:(NSDictionary *)dictionary;
- (id)initWithDictionary:(NSDictionary *)dictionary;
- (NSDictionary *)dictionaryRepresentation;
- (NSComparisonResult)compareByDate:(FuelEntry *)other;

@end
