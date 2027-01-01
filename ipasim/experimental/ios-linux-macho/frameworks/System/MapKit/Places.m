// Places. There is no service that knows any: those that are found, looked up, drawn and chosen are what the control command `map` (or `--map`) says:
//   map {"places": [PLACE...], "routes": [ROUTE...]} | none
// A PLACE has "name", "latitude" and "longitude", and as it likes "category" (cafe, gasStation...), "kind" (poi, address, physical, territory),
// "street", "city", "state", "postalCode", "country", "countryCode", "phone", "url", "timeZone", "id" and "lookAround": true.
// A ROUTE has "points" ([[LAT, LNG]...]) or "steps" with "instructions", "notice" and "points", and as it likes "name", "transport" (automobile,
// walking, transit, cycling), "distance" (metres), "time" (seconds), "tolls", "highways" and "notices".
#import "MapKit_Private.h"
#import <Contacts/Contacts.h>

NSErrorDomain const MKErrorDomain = @"MKErrorDomain";
NSString *const MKLaunchOptionsDirectionsModeKey = @"MKLaunchOptionsDirectionsMode",
                *const MKLaunchOptionsMapTypeKey = @"MKLaunchOptionsMapType",
                *const MKLaunchOptionsMapCenterKey = @"MKLaunchOptionsMapCenter",
                *const MKLaunchOptionsMapSpanKey = @"MKLaunchOptionsMapSpan",
                *const MKLaunchOptionsDirectionsModeDriving = @"MKLaunchOptionsDirectionsModeDriving",
                *const MKLaunchOptionsDirectionsModeWalking = @"MKLaunchOptionsDirectionsModeWalking",
                *const MKLaunchOptionsDirectionsModeDefault = @"MKLaunchOptionsDirectionsModeDefault";
NSString *const MKLaunchOptionsCameraKey = @"MKLaunchOptionsCameraKey",
                *const MKLaunchOptionsShowsTrafficKey = @"MKLaunchOptionsShowsTrafficKey",
                *const MKLaunchOptionsDirectionsModeTransit = @"MKLaunchOptionsDirectionsModeTransit",
                *const MKLaunchOptionsDirectionsModeCycling = @"MKLaunchOptionsDirectionsModeCycling";
NSString *const MKMapItemTypeIdentifier = @"com.apple.mapkit.map-item",
                *const MKMapViewDefaultClusterAnnotationViewReuseIdentifier =
                    @"MKMapViewDefaultClusterAnnotationViewReuseIdentifier";
NSString *const MKAnnotationCalloutInfoDidChangeNotification = @"MKAnnotationCalloutInfoDidChangeNotification";
// UNDOCUMENTED: the texts of the categories.
#define EACH(X) X(Airport) X(AirportTerminal) X(AmusementPark) X(AnimalService) X(Aquarium) X(ATM) X(AutomotiveDealership) X(AutomotiveRepair) \
  X(Bakery) X(Bank) X(Baseball) X(Basketball) X(Beach) X(Beauty) X(Bowling) X(Brewery) X(Cafe) X(Campground) X(CarRental) X(Castle) \
  X(CommercialVehicleDealership) X(ConventionCenter) X(Distillery) X(EVCharger) X(Fairground) X(FireStation) X(Fishing) X(FitnessCenter) \
  X(FoodMarket) X(Fortress) X(GasStation) X(GoKart) X(Golf) X(Hiking) X(Hospital) X(Hotel) X(InformationBooth) X(Kayaking) X(Landmark) X(Laundry) \
  X(Library) X(Mailbox) X(Marina) X(MiniGolf) X(MotorbikeDealership) X(MovieTheater) X(Museum) X(MusicVenue) X(NationalMonument) X(NationalPark) \
  X(Nightlife) X(Park) X(Parking) X(Pharmacy) X(PicnicArea) X(Planetarium) X(Police) X(PostOffice) X(PublicTransport) X(RangerStation) X(RestArea) \
  X(Restaurant) X(Restroom) X(RockClimbing) X(RVPark) X(ScenicView) X(School) X(SkatePark) X(Skating) X(Skiing) X(Soccer) X(Spa) X(Stadium) \
  X(Store) X(Surfing) X(Swimming) X(Tennis) X(Theater) X(TicketOffice) X(University) X(VisitorCenter) X(Volleyball) X(Winery) X(Zoo)
#define POI(name) MKPointOfInterestCategory const MKPointOfInterestCategory##name = @"MKPOICategory" #name;
EACH(POI)
NSString *const ApxMapSaid = @"_ApxMapSaid";
NSError *apx_map_error(MKErrorCode code) { return [NSError errorWithDomain:MKErrorDomain code:code userInfo:nil]; }

NSArray<MKPointOfInterestCategory> *apx_categories(void) {
#define ONE(name) @"MKPOICategory" #name,
  static NSArray *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = @[ EACH(ONE) ]; });
  return all;
}
// "GasStation" is "Gas Station", "EVCharger" is "EV Charger".
NSString *apx_category_title(MKPointOfInterestCategory category) {
  NSString *s = [category hasPrefix:@"MKPOICategory"] ? [category substringFromIndex:13] : category ?: @"";
  NSMutableString *out = [NSMutableString string];
  NSCharacterSet *big = NSCharacterSet.uppercaseLetterCharacterSet;
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    BOOL up = [big characterIsMember:c], after = i && ![big characterIsMember:[s characterAtIndex:i - 1]];
    BOOL before = i && i + 1 < s.length && ![big characterIsMember:[s characterAtIndex:i + 1]];
    if (up && (after || before)) [out appendString:@" "];
    [out appendFormat:@"%C", c];
  }
  return out;
}
static MKPointOfInterestCategory category_named(NSString *name) {
  NSString *plain = [name stringByReplacingOccurrencesOfString:@" " withString:@""];
  for (NSString *c in apx_categories())
    if ([[c substringFromIndex:13] caseInsensitiveCompare:plain] == NSOrderedSame || [c isEqual:name]) return c;
  return nil;
}
// UNDOCUMENTED: the colours and pictures of the kinds of places: a colour by the name, and its first letter.
UIColor *apx_category_color(MKPointOfInterestCategory category) {
  NSArray *all = @[ UIColor.systemOrangeColor, UIColor.systemBlueColor, UIColor.systemGreenColor, UIColor.systemPinkColor, UIColor.systemPurpleColor, UIColor.systemTealColor, UIColor.systemBrownColor ];
  NSUInteger at = category ? [apx_categories() indexOfObject:category] : NSNotFound;
  return at == NSNotFound ? UIColor.systemGrayColor : all[at % all.count];
}
UIImage *apx_category_image(MKPointOfInterestCategory category, CGFloat side) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
  NSString *letter = category ? [apx_category_title(category) substringToIndex:1] : @"\u2022";
  NSDictionary *a = @{NSFontAttributeName : [UIFont boldSystemFontOfSize:side * 0.7], NSForegroundColorAttributeName : UIColor.whiteColor};
  CGSize s = [letter sizeWithAttributes:a];
  [letter drawAtPoint:CGPointMake((side - s.width) / 2, (side - s.height) / 2) withAttributes:a];
  UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return image;
}
NSArray<NSString *> *apx_words(NSString *text) {
  NSString *plain = [text ?: @"" stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil];
  NSMutableArray *words = [NSMutableArray array];
  for (NSString *w in [plain componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet])
    if (w.length && words.count < 100) [words addObject:w];
  return words;
}
NSArray<MKMapItem *> *apx_nearest(NSArray<MKMapItem *> *places, CLLocationCoordinate2D to) {
  if (!CLLocationCoordinate2DIsValid(to)) return places;
  return [places sortedArrayWithOptions:NSSortStable usingComparator:^(MKMapItem *a, MKMapItem *b) {
    double x = apx_metres_between(a.placemark.coordinate, to), y = apx_metres_between(b.placemark.coordinate, to);
    return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
  }];
}

// ---- Addresses ----
@implementation MKAddress
- (instancetype)initWithFullAddress:(NSString *)full shortAddress:(NSString *)brief {
  if (!full.length) return nil;  // UNDOCUMENTED: that an empty one is none
  if ((self = [super init])) _fullAddress = [full copy], _shortAddress = [brief copy];
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_fullAddress forKey:@"full"], [c encodeObject:_shortAddress forKey:@"short"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithFullAddress:[c decodeObjectOfClass:NSString.class forKey:@"full"] shortAddress:[c decodeObjectOfClass:NSString.class forKey:@"short"]];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:MKAddress.class] && [_fullAddress isEqual:[o fullAddress]] && (_shortAddress == [o shortAddress] || [_shortAddress isEqual:[o shortAddress]]);
}
- (NSUInteger)hash { return _fullAddress.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<MKAddress %@>", _fullAddress]; }
@end
static NSString *joined(NSString *between, NSString *a, NSString *b) { return a.length && b.length ? [NSString stringWithFormat:@"%@%@%@", a, between, b] : a.length ? a : b.length ? b : nil; }
@implementation MKAddressRepresentations {
  CLPlacemark *_place;
  MKAddress *_address;
}
- (instancetype)_initApxPlace:(CLPlacemark *)place address:(MKAddress *)address __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _place = place, _address = address;
  return self;
}
- (NSString *)cityName { return _place.locality; }
- (NSString *)regionName { return _place.country; }
- (NSString *)cityWithContext { return [self cityWithContextUsingStyle:MKAddressRepresentationsContextStyleAutomatic]; }
// UNDOCUMENTED: what each says. Short: with the state, or the country where there is none. Full: with both. Automatic: full abroad.
- (NSString *)cityWithContextUsingStyle:(MKAddressRepresentationsContextStyle)style {
  NSString *city = _place.locality, *state = _place.administrativeArea, *country = _place.country;
  if (!city.length) return nil;
  BOOL abroad = _place.ISOcountryCode.length && ![_place.ISOcountryCode isEqual:NSLocale.currentLocale.countryCode];
  if (style == MKAddressRepresentationsContextStyleFull || (style == MKAddressRepresentationsContextStyleAutomatic && abroad))
    return joined(@", ", joined(@", ", city, state), country);
  return joined(@", ", city, state.length ? state : country);
}
- (NSString *)fullAddressIncludingRegion:(BOOL)region singleLine:(BOOL)single {
  NSString *town = joined(@" ", joined(@", ", _place.locality, _place.administrativeArea), _place.postalCode);
  NSString *all = joined(@"\n", _place.thoroughfare ? joined(@" ", _place.subThoroughfare, _place.thoroughfare) : nil, town);
  if (!all) all = _address.fullAddress;
  else if (region) all = joined(@"\n", all, _place.country);
  return single ? [[all componentsSeparatedByString:@"\n"] componentsJoinedByString:@", "] : all;
}
@end

// ---- Placemarks ----
@implementation MKPlacemark {
  CLLocationCoordinate2D _coordinate;
}
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)c { return [self initWithCoordinate:c addressDictionary:nil]; }
// The keys of the Address Book: "Street", "City"...
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)c addressDictionary:(NSDictionary *)address {
  if ((self = [super init])) {
    _coordinate = c;
    [self setValue:[[CLLocation alloc] initWithLatitude:c.latitude longitude:c.longitude] forKey:@"location"];
    NSDictionary *names = @{@"Street" : @"thoroughfare", @"City" : @"locality", @"State" : @"administrativeArea", @"ZIP" : @"postalCode", @"Country" : @"country",
                            @"CountryCode" : @"ISOcountryCode", @"SubLocality" : @"subLocality", @"SubAdministrativeArea" : @"subAdministrativeArea", @"Name" : @"name"};
    for (NSString *key in names) {
      NSString *text = address[key];
      if ([text isKindOfClass:NSString.class] && text.length) [self setValue:text forKey:names[key]];
    }
  }
  return self;
}
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)c postalAddress:(CNPostalAddress *)a {
  return [self initWithCoordinate:c addressDictionary:@{@"Street" : a.street ?: @"", @"City" : a.city ?: @"", @"State" : a.state ?: @"", @"ZIP" : a.postalCode ?: @"", @"Country" : a.country ?: @"",
                                                        @"CountryCode" : a.ISOCountryCode ?: @""}];
}
- (instancetype)initWithPlacemark:(CLPlacemark *)p {
  if ((self = [super initWithPlacemark:p])) _coordinate = p.location ? p.location.coordinate : kCLLocationCoordinate2DInvalid;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _coordinate = self.location ? self.location.coordinate : kCLLocationCoordinate2DInvalid;
  return self;
}
- (CLLocationCoordinate2D)coordinate { return _coordinate; }
- (NSString *)countryCode { return self.ISOcountryCode; }
- (NSString *)title { return self.name; }
@end

// ---- Map items ----
@implementation MKMapItemIdentifier
- (instancetype)initWithIdentifierString:(NSString *)string {
  if (!string.length) return nil;
  if ((self = [super init])) _identifierString = [string copy];
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_identifierString forKey:@"identifier"]; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithIdentifierString:[c decodeObjectOfClass:NSString.class forKey:@"identifier"]]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:MKMapItemIdentifier.class] && [_identifierString isEqual:[o identifierString]]; }
- (NSUInteger)hash { return _identifierString.hash; }
- (NSString *)description { return _identifierString; }
@end
@implementation MKMapItem {
  MKAddress *_address;
}
- (instancetype)initWithPlacemark:(MKPlacemark *)placemark {
  if ((self = [super init])) {
    _placemark = placemark;
    _name = [placemark.name copy];
    _timeZone = placemark.timeZone;
  }
  return self;
}
- (instancetype)initWithLocation:(CLLocation *)location address:(MKAddress *)address {
  if ((self = [self initWithPlacemark:[[MKPlacemark alloc] initWithCoordinate:location ? location.coordinate : kCLLocationCoordinate2DInvalid]])) _address = [address copy];
  return self;
}
- (CLLocation *)location {
  if (_isCurrentLocation) return [CLLocationManager new].location ?: [[CLLocation alloc] initWithLatitude:0 longitude:0];
  return _placemark.location ?: [[CLLocation alloc] initWithLatitude:0 longitude:0];
}
- (MKAddressRepresentations *)addressRepresentations {
  return _address || _placemark.locality || _placemark.country ? [[MKAddressRepresentations alloc] _initApxPlace:_placemark address:_address] : nil;
}
- (MKAddress *)address {
  if (_address) return _address;
  NSString *full = _placemark.locality || _placemark.thoroughfare ? [self.addressRepresentations fullAddressIncludingRegion:YES singleLine:NO] : nil;
  NSString *street = joined(@" ", _placemark.subThoroughfare, _placemark.thoroughfare);
  return full ? [[MKAddress alloc] initWithFullAddress:full shortAddress:joined(@", ", street, _placemark.locality)] : nil;
}
- (NSSet<MKMapItemIdentifier *> *)alternateIdentifiers { return [NSSet set]; }
+ (MKMapItem *)mapItemForCurrentLocation {
  static MKMapItem *here;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    here = [self new];
    here->_isCurrentLocation = YES;
    here.name = @"Current Location";
  });
  return here;
}
- (MKMapItem *)_apxCopy {
  if (_isCurrentLocation) return self;
  MKMapItem *m = [[MKMapItem alloc] initWithPlacemark:_placemark];
  m->_address = _address, m->_identifier = _identifier, m->__apxKind = __apxKind, m->__apxCanLook = __apxCanLook;
  m.name = _name, m.phoneNumber = _phoneNumber, m.url = _url, m.pointOfInterestCategory = _pointOfInterestCategory, m.timeZone = _timeZone;
  return m;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeBool:_isCurrentLocation forKey:@"here"];
  [c encodeObject:_placemark forKey:@"placemark"], [c encodeObject:_address forKey:@"address"], [c encodeObject:_identifier forKey:@"identifier"];
  [c encodeObject:_name forKey:@"name"], [c encodeObject:_phoneNumber forKey:@"phone"], [c encodeObject:_url forKey:@"url"];
  [c encodeObject:_pointOfInterestCategory forKey:@"category"], [c encodeObject:_timeZone forKey:@"timeZone"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ([c decodeBoolForKey:@"here"]) return [MKMapItem mapItemForCurrentLocation];
  if ((self = [self initWithPlacemark:[c decodeObjectOfClass:MKPlacemark.class forKey:@"placemark"]])) {
    _address = [c decodeObjectOfClass:MKAddress.class forKey:@"address"];
    _identifier = [c decodeObjectOfClass:MKMapItemIdentifier.class forKey:@"identifier"];
    _name = [c decodeObjectOfClass:NSString.class forKey:@"name"];
    _phoneNumber = [c decodeObjectOfClass:NSString.class forKey:@"phone"];
    _url = [c decodeObjectOfClass:NSURL.class forKey:@"url"];
    _pointOfInterestCategory = [c decodeObjectOfClass:NSString.class forKey:@"category"];
    _timeZone = [c decodeObjectOfClass:NSTimeZone.class forKey:@"timeZone"];
  }
  return self;
}
- (NSString *)description { return [NSString stringWithFormat:@"<MKMapItem: %p> %@, %@", self, _name, _placemark]; }
- (BOOL)_apxHasWords:(NSArray<NSString *> *)words {
  CLPlacemark *p = _placemark;
  NSArray *own = apx_words([@[ _name ?: @"", apx_category_title(_pointOfInterestCategory), p.subThoroughfare ?: @"", p.thoroughfare ?: @"", p.locality ?: @"", p.subLocality ?: @"",
                               p.administrativeArea ?: @"", p.postalCode ?: @"", p.country ?: @"" ] componentsJoinedByString:@" "]);
  for (NSString *w in words) {
    BOOL found = NO;
    for (NSString *o in own) found = found || [o hasPrefix:w];
    if (!found) return NO;
  }
  return words.count > 0;
}
- (BOOL)openInMapsWithLaunchOptions:(NSDictionary *)options { return [MKMapItem openMapsWithItems:@[ self ] launchOptions:options]; }
+ (BOOL)openMapsWithItems:(NSArray *)items launchOptions:(NSDictionary *)options {
  apx_gap("MKMapItem: opening Maps (there is no such app here)");
  return NO;
}
- (void)openInMapsWithLaunchOptions:(NSDictionary *)options completionHandler:(void (^)(BOOL))done { [self openInMapsWithLaunchOptions:options fromScene:nil completionHandler:done]; }
- (void)openInMapsWithLaunchOptions:(NSDictionary *)options fromScene:(UIScene *)scene completionHandler:(void (^)(BOOL))done {
  [MKMapItem openMapsWithItems:@[ self ] launchOptions:options fromScene:scene completionHandler:done];
}
+ (void)openMapsWithItems:(NSArray *)items launchOptions:(NSDictionary *)options completionHandler:(void (^)(BOOL))done {
  [self openMapsWithItems:items launchOptions:options fromScene:nil completionHandler:done];
}
+ (void)openMapsWithItems:(NSArray *)items launchOptions:(NSDictionary *)options fromScene:(UIScene *)scene completionHandler:(void (^)(BOOL))done {
  BOOL fine = [self openMapsWithItems:items launchOptions:options];
  if (done) ApxOnMain(^{ done(fine); });
}
@end

// ---- What the command says ----
@interface ApxRoute : NSObject
@property NSData *points;  // of coordinates
@property NSDictionary *said;
@end
@implementation ApxRoute
@end
static NSArray<MKMapItem *> *gPlaces;  // both on the main thread's side of the lock
static NSArray<ApxRoute *> *gRoutes;
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;

static id of(Class kind, NSDictionary *d, NSString *key) { return [d[key] isKindOfClass:kind] ? d[key] : nil; }
static BOOL place_at(id lat, id lng, CLLocationCoordinate2D *c) {
  if (![lat isKindOfClass:NSNumber.class] || ![lng isKindOfClass:NSNumber.class]) return NO;
  *c = CLLocationCoordinate2DMake([lat doubleValue], [lng doubleValue]);
  return CLLocationCoordinate2DIsValid(*c);
}
static MKMapItem *place_of(NSDictionary *d) {
  CLLocationCoordinate2D c;
  if (![d isKindOfClass:NSDictionary.class] || !place_at(d[@"latitude"], d[@"longitude"], &c) || ![of(NSString.class, d, @"name") length]) return nil;
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  NSDictionary *names = @{@"street" : @"Street", @"city" : @"City", @"state" : @"State", @"postalCode" : @"ZIP", @"country" : @"Country", @"countryCode" : @"CountryCode", @"name" : @"Name"};
  for (NSString *key in names) a[names[key]] = of(NSString.class, d, key);
  MKPlacemark *mark = [[MKPlacemark alloc] initWithCoordinate:c addressDictionary:a];
  if (of(NSString.class, d, @"timeZone")) [mark setValue:[NSTimeZone timeZoneWithName:d[@"timeZone"]] forKey:@"timeZone"];
  MKMapItem *m = [[MKMapItem alloc] initWithPlacemark:mark];
  m.phoneNumber = of(NSString.class, d, @"phone");
  m.url = of(NSString.class, d, @"url") ? [NSURL URLWithString:d[@"url"]] : nil;
  NSString *category = of(NSString.class, d, @"category"), *kind = of(NSString.class, d, @"kind");
  if (category && !(m.pointOfInterestCategory = category_named(category))) return nil;
  NSUInteger k = kind ? [@[ @"poi", @"address", @"physical", @"territory" ] indexOfObject:kind] : ApxPlacePOI;
  if (k == NSNotFound) return nil;
  m._apxKind = (ApxPlaceKind)k;
  m._apxCanLook = [of(NSNumber.class, d, @"lookAround") boolValue];
  NSString *identifier = of(NSString.class, d, @"id") ?: [NSString stringWithFormat:@"%@@%.5f,%.5f", d[@"name"], c.latitude, c.longitude];
  [m setValue:[[MKMapItemIdentifier alloc] initWithIdentifierString:identifier] forKey:@"identifier"];
  return m;
}
static BOOL add_points(NSArray *all, NSMutableData *to) {
  if (!all) return YES;
  if (![all isKindOfClass:NSArray.class] || all.count > 100000) return NO;
  for (NSArray *one in all) {
    CLLocationCoordinate2D c;
    if (![one isKindOfClass:NSArray.class] || one.count != 2 || !place_at(one[0], one[1], &c)) return NO;
    [to appendBytes:&c length:sizeof c];
  }
  return YES;
}
static MKDirectionsTransportType transport_of(NSDictionary *d) {
  NSUInteger i = [@[ @"automobile", @"walking", @"transit", @"cycling" ] indexOfObject:of(NSString.class, d, @"transport") ?: @"automobile"];
  return i == NSNotFound ? 0 : (MKDirectionsTransportType)1 << i;
}
static ApxRoute *route_of(NSDictionary *d) {
  if (![d isKindOfClass:NSDictionary.class] || !transport_of(d)) return nil;
  NSMutableData *points = [NSMutableData data];
  if (!add_points(d[@"points"], points)) return nil;
  NSArray *steps = d[@"steps"];
  if (steps && ![steps isKindOfClass:NSArray.class]) return nil;
  BOOL own = points.length > 0;
  for (NSDictionary *step in steps) {
    NSMutableData *some = [NSMutableData data];
    if (![step isKindOfClass:NSDictionary.class] || !add_points(step[@"points"], some)) return nil;
    if (!own) [points appendData:some];
  }
  if (points.length < 2 * sizeof(CLLocationCoordinate2D)) return nil;
  ApxRoute *r = [ApxRoute new];
  r.points = points;
  r.said = d;
  return r;
}
static NSArray *each(id list, id (*make)(NSDictionary *)) {
  if (![list isKindOfClass:NSArray.class] || [list count] > 10000) return nil;
  NSMutableArray *all = [NSMutableArray array];
  for (id one in list) {
    id made = make(one);
    if (!made) return nil;
    [all addObject:made];
  }
  return all;
}
static BOOL apply(const char *text) {
  NSArray *places = nil, *routes = nil;
  BOOL none = !strcmp(text, "none");
  if (!none) {
    NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:text length:strlen(text)] options:0 error:NULL];
    if (![d isKindOfClass:NSDictionary.class] || !(d[@"places"] || d[@"routes"])) return NO;
    if (d[@"places"] && !(places = each(d[@"places"], (id (*)(NSDictionary *))place_of))) return NO;
    if (d[@"routes"] && !(routes = each(d[@"routes"], (id (*)(NSDictionary *))route_of))) return NO;
  }
  os_unfair_lock_lock(&gLock);
  if (places || none) gPlaces = places;
  if (routes || none) gRoutes = routes;
  os_unfair_lock_unlock(&gLock);
  ApxOnMain(^{ [NSNotificationCenter.defaultCenter postNotificationName:ApxMapSaid object:nil]; });
  return YES;
}
static void begin(void) {  // what --map says, once
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    const char *p = apx_param("map");
    if (p && !apply(p)) apx_log("--map: this is not understood");
  });
}
char *ApxMapCommand(const char *arguments) {
  begin();
  return strdup(apply(arguments ?: "") ? "ok" : "error: map {\"places\": [{\"name\", \"latitude\", \"longitude\"...}], \"routes\": [{\"points\"...}]}|none");
}
NSArray<MKMapItem *> *apx_map_places(void) {
  begin();
  os_unfair_lock_lock(&gLock);
  NSArray *all = gPlaces;
  os_unfair_lock_unlock(&gLock);
  return all;
}
BOOL apx_map_shows(MKMapItem *p, MKPointOfInterestFilter *filter) {
  if (p._apxKind == ApxPlaceAddress) return NO;
  return p._apxKind != ApxPlacePOI || !filter || (p.pointOfInterestCategory ? [filter includesCategory:p.pointOfInterestCategory] : filter != MKPointOfInterestFilter.filterExcludingAllCategories);
}
// For CLGeocoder: the places that have all the words, or those near a location. nil: there is no service.
NSArray<CLPlacemark *> *ApxMapPlacemarks(NSString *text, CLLocation *near, CLRegion *region) {
  NSArray<MKMapItem *> *all = apx_map_places();
  if (!all) return nil;
  NSMutableArray *found = [NSMutableArray array], *later = [NSMutableArray array];
  NSArray *words = apx_words(text);
  if (near) all = apx_nearest(all, near.coordinate);
  for (MKMapItem *m in all) {
    if (near && (found.count || apx_metres_between(m.placemark.coordinate, near.coordinate) > 1000)) break;  // UNDOCUMENTED: how near
    if (!near && ![m _apxHasWords:words]) continue;
    BOOL outside = [region isKindOfClass:CLCircularRegion.class] && ![(CLCircularRegion *)region containsCoordinate:m.placemark.coordinate];
    [outside ? later : found addObject:m.placemark];  // a hint: these come last
  }
  [found addObjectsFromArray:later];
  NSMutableArray *marks = [NSMutableArray array];
  for (CLPlacemark *p in found) [marks addObject:[[CLPlacemark alloc] initWithPlacemark:p]];
  return marks;
}

// ---- Routes ----
@interface MKRouteStep ()
@property (nonatomic, readwrite) NSString *instructions, *notice;
@property (nonatomic, readwrite) MKPolyline *polyline;
@property (nonatomic, readwrite) CLLocationDistance distance;
@property (nonatomic, readwrite) MKDirectionsTransportType transportType;
@end
@implementation MKRouteStep
@end
@interface MKRoute ()
@property (nonatomic, readwrite) NSString *name;
@property (nonatomic, readwrite) NSArray *advisoryNotices, *steps;
@property (nonatomic, readwrite) CLLocationDistance distance;
@property (nonatomic, readwrite) NSTimeInterval expectedTravelTime;
@property (nonatomic, readwrite) MKDirectionsTransportType transportType;
@property (nonatomic, readwrite) BOOL hasTolls, hasHighways;
@property (nonatomic, readwrite) MKPolyline *polyline;
@end
@implementation MKRoute
@end
static double length_of(NSData *points) {
  const CLLocationCoordinate2D *c = points.bytes;
  double sum = 0;
  for (NSUInteger i = 1, n = points.length / sizeof *c; i < n; i++) sum += apx_metres_between(c[i - 1], c[i]);
  return sum;
}
static MKPolyline *line_of(NSData *points) { return [MKPolyline polylineWithCoordinates:points.bytes count:points.length / sizeof(CLLocationCoordinate2D)]; }
NSArray<MKRoute *> *apx_map_routes(CLLocationCoordinate2D from, CLLocationCoordinate2D to, MKDirectionsTransportType type) {
  begin();
  os_unfair_lock_lock(&gLock);
  NSArray<ApxRoute *> *all = gRoutes;
  os_unfair_lock_unlock(&gLock);
  if (!all) return nil;
  NSMutableArray *found = [NSMutableArray array];
  for (ApxRoute *one in all) {
    const CLLocationCoordinate2D *c = one.points.bytes;
    NSUInteger n = one.points.length / sizeof *c;
    NSDictionary *d = one.said;
    MKDirectionsTransportType own = transport_of(d);
    if (!(own & type) || apx_metres_between(c[0], from) > 500 || apx_metres_between(c[n - 1], to) > 500) continue;
    MKRoute *r = [MKRoute new];
    r.name = of(NSString.class, d, @"name") ?: @"";
    r.transportType = own;
    r.hasTolls = [of(NSNumber.class, d, @"tolls") boolValue], r.hasHighways = [of(NSNumber.class, d, @"highways") boolValue];
    NSMutableArray *notices = [NSMutableArray array], *steps = [NSMutableArray array];
    for (id text in of(NSArray.class, d, @"notices")) if ([text isKindOfClass:NSString.class]) [notices addObject:text];
    r.advisoryNotices = notices;
    r.polyline = line_of(one.points);
    NSNumber *far = of(NSNumber.class, d, @"distance"), *time = of(NSNumber.class, d, @"time");
    r.distance = far ? far.doubleValue : length_of(one.points);
    double speed = own == MKDirectionsTransportTypeWalking ? 1.4 : own == MKDirectionsTransportTypeCycling ? 4.5 : own == MKDirectionsTransportTypeTransit ? 8 : 14;  // metres a second
    r.expectedTravelTime = time ? time.doubleValue : r.distance / speed;
    for (NSDictionary *s in d[@"steps"]) {
      MKRouteStep *step = [MKRouteStep new];
      NSMutableData *points = [NSMutableData data];
      add_points(s[@"points"], points);
      step.instructions = of(NSString.class, s, @"instructions") ?: @"";
      step.notice = of(NSString.class, s, @"notice");
      step.polyline = line_of(points);
      NSNumber *l = of(NSNumber.class, s, @"distance");
      step.distance = l ? l.doubleValue : length_of(points);
      step.transportType = own;
      [steps addObject:step];
    }
    r.steps = steps;
    [found addObject:r];
  }
  return found;
}
