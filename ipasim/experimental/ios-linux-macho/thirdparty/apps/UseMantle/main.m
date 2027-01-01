// Issues of a tracker as Mantle models: read from JSON, shown, changed, archived with NSCoding and written as JSON again.
@import UIKit;
#import <Mantle/Mantle.h>

typedef NS_ENUM(NSUInteger, IssueState) { IssueStateOpen, IssueStateClosed };

@interface Person : MTLModel <MTLJSONSerializing>
@property (nonatomic, copy, readonly) NSString *login;
@property (nonatomic, assign, readonly) BOOL admin;
@end
@implementation Person
+ (NSDictionary *)JSONKeyPathsByPropertyKey { return @{@"login" : @"login", @"admin" : @"site_admin"}; }
@end

@interface Issue : MTLModel <MTLJSONSerializing>
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy, readonly) NSURL *URL;
@property (nonatomic, copy, readonly) NSNumber *number;
@property (nonatomic, assign) IssueState state;
@property (nonatomic, strong, readonly) Person *reporter;
@property (nonatomic, copy, readonly) NSArray<Person *> *assignees;
@property (nonatomic, copy) NSDate *updated;
@property (nonatomic, assign, readonly) CGSize size;
@property (nonatomic, assign, readonly) double weight;
@property (nonatomic, copy, readonly) NSString *place;
@property (nonatomic, weak) Issue *parent;
@property (nonatomic, readonly) NSString *line;
@end
@implementation Issue
+ (NSDateFormatter *)dates {
  NSDateFormatter *f = [NSDateFormatter new];
  f.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
  f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
  f.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
  return f;
}
+ (NSDictionary *)JSONKeyPathsByPropertyKey {
  return @{@"title" : @"title", @"URL" : @"url", @"number" : @"number", @"state" : @"state", @"reporter" : @"user", @"assignees" : @"assignees",
           @"updated" : @"times.updated_at", @"size" : @[ @"width", @"height" ], @"weight" : @"weight", @"place" : @"place.name"};
}
+ (NSValueTransformer *)URLJSONTransformer { return [NSValueTransformer valueTransformerForName:MTLURLValueTransformerName]; }
+ (NSValueTransformer *)stateJSONTransformer {
  return [NSValueTransformer mtl_valueMappingTransformerWithDictionary:@{@"open" : @(IssueStateOpen), @"closed" : @(IssueStateClosed)}];
}
+ (NSValueTransformer *)reporterJSONTransformer { return [MTLJSONAdapter dictionaryTransformerWithModelClass:Person.class]; }
+ (NSValueTransformer *)assigneesJSONTransformer { return [MTLJSONAdapter arrayTransformerWithModelClass:Person.class]; }
+ (NSValueTransformer *)updatedJSONTransformer {
  return [MTLValueTransformer transformerUsingForwardBlock:^id(NSString *s, BOOL *success, NSError **error) { return [self.dates dateFromString:s]; }
      reverseBlock:^id(NSDate *date, BOOL *success, NSError **error) { return [self.dates stringFromDate:date]; }];
}
+ (NSValueTransformer *)sizeJSONTransformer {
  return [MTLValueTransformer transformerUsingForwardBlock:^id(NSDictionary *d, BOOL *success, NSError **error) {
    return [NSValue valueWithCGSize:CGSizeMake([d[@"width"] doubleValue], [d[@"height"] doubleValue])];
  } reverseBlock:^id(NSValue *v, BOOL *success, NSError **error) { return @{@"width" : @(v.CGSizeValue.width), @"height" : @(v.CGSizeValue.height)}; }];
}
+ (MTLPropertyStorage)storageBehaviorForPropertyWithKey:(NSString *)key {
  return [@[ @"updated", @"parent" ] containsObject:key] ? MTLPropertyStorageTransitory : [super storageBehaviorForPropertyWithKey:key];
}
- (BOOL)validateTitle:(NSString **)title error:(NSError **)error {
  if ([*title length]) return YES;
  if (error) *error = [NSError errorWithDomain:@"Issue" code:1 userInfo:@{NSLocalizedDescriptionKey : @"An issue needs a title"}];
  return NO;
}
- (NSString *)line {
  return [NSString stringWithFormat:@"#%@ %@ by %@%@", self.number, self.state == IssueStateOpen ? @"open" : @"closed", self.reporter.login,
                                    self.assignees.count ? [NSString stringWithFormat:@", for %@", [[self.assignees valueForKey:@"login"] componentsJoinedByString:@" and "]] : @""];
}
@end

// A cluster: which class a dictionary becomes depends on what is in it.
@interface Shape : MTLModel <MTLJSONSerializing>
@property (nonatomic, readonly) NSString *kind;
@end
@interface Circle : Shape
@property (nonatomic, readonly) float radius;
@end
@interface Box : Shape
@property (nonatomic, readonly) NSInteger side;
@property (nonatomic, readonly) NSUUID *identifier;
@end
@implementation Shape
+ (NSDictionary *)JSONKeyPathsByPropertyKey { return @{@"kind" : @"kind"}; }
+ (Class)classForParsingJSONDictionary:(NSDictionary *)d { return [d[@"kind"] isEqual:@"circle"] ? Circle.class : [d[@"kind"] isEqual:@"box"] ? Box.class : nil; }
@end
@implementation Circle
+ (NSDictionary *)JSONKeyPathsByPropertyKey { return [super.JSONKeyPathsByPropertyKey mtl_dictionaryByAddingEntriesFromDictionary:@{@"radius" : @"r"}]; }
@end
@implementation Box
+ (NSDictionary *)JSONKeyPathsByPropertyKey {
  return [super.JSONKeyPathsByPropertyKey mtl_dictionaryByAddingEntriesFromDictionary:@{@"side" : @"side", @"identifier" : @"id"}];
}
+ (NSValueTransformer *)JSONTransformerForKey:(NSString *)key {
  return [key isEqual:@"identifier"] ? [NSValueTransformer valueTransformerForName:MTLUUIDValueTransformerName] : nil;
}
@end

static NSArray *sample(void) {
  NSString *json = @"[{\"title\": \"Crash at launch\", \"url\": \"https://example.com/1\", \"number\": 1, \"state\": \"open\", \"user\": {\"login\": \"ann\", \"site_admin\": true},"
                    " \"assignees\": [{\"login\": \"bob\", \"site_admin\": false}, {\"login\": \"cho\"}], \"times\": {\"updated_at\": \"2024-02-29T12:30:00Z\"},"
                    " \"width\": 3, \"height\": 4.5, \"weight\": 0.25, \"place\": {\"name\": \"Zürich\"}},"
                    "{\"title\": \"Typo\", \"url\": null, \"number\": 2, \"state\": \"closed\", \"user\": {\"login\": \"bob\"}, \"assignees\": []}]";
  return [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
}

static NSString *trials(void) {
  NSMutableArray *wrong = [NSMutableArray array];
#define TRY(...) \
  if (!(__VA_ARGS__)) [wrong addObject:@(#__VA_ARGS__)]
  NSError *error = nil;
  NSArray<Issue *> *issues = [MTLJSONAdapter modelsOfClass:Issue.class fromJSONArray:sample() error:&error];
  Issue *one = issues.firstObject, *two = issues.lastObject;
  TRY(issues.count == 2 && !error && [one.URL isEqual:[NSURL URLWithString:@"https://example.com/1"]] && !two.URL);
  TRY(one.reporter.admin && !one.assignees[0].admin && [one.assignees[1].login isEqual:@"cho"] && two.assignees.count == 0);
  TRY(one.updated.timeIntervalSince1970 == 1709209800 && one.size.width == 3 && one.size.height == 4.5 && one.weight == 0.25 && [one.place isEqual:@"Zürich"]);
  // And back
  NSDictionary *json = [MTLJSONAdapter JSONDictionaryFromModel:one error:&error];
  TRY([json[@"times"] isEqual:@{@"updated_at" : @"2024-02-29T12:30:00Z"}] && [json[@"width"] isEqual:@3] && [json[@"state"] isEqual:@"open"]);
  TRY([json[@"user"] isEqual:@{@"login" : @"ann", @"site_admin" : @YES}] && [json[@"assignees"] count] == 2 && [json[@"place"][@"name"] isEqual:@"Zürich"]);
  TRY(![MTLJSONAdapter JSONArrayFromModels:issues error:NULL][1][@"url"]);  // nothing for a transformer, null for a plain value
  TRY([NSJSONSerialization isValidJSONObject:json]);
  // Equality: of what is stored for good, so not of `updated` or the weak parent
  Issue *copy = [one copy];
  TRY(copy != one && [copy isEqual:one] && copy.hash == one.hash && ![one isEqual:two]);
  copy.updated = NSDate.date;
  copy.parent = two;
  TRY([copy isEqual:one]);
  copy.title = @"Other";
  TRY(![copy isEqual:one]);
  [copy mergeValueForKey:@"title" fromModel:one];
  TRY([copy isEqual:one]);
  TRY([[Issue propertyKeys] containsObject:@"title"] && ![[Issue propertyKeys] containsObject:@"line"]);
  TRY([one.dictionaryValue[@"size"] CGSizeValue].height == 4.5 && [one.description containsString:@"Crash at launch"]);
  // NSCoding
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:issues requiringSecureCoding:NO error:&error];
  NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:NULL];
  u.requiresSecureCoding = NO;
  TRY([[u decodeObjectForKey:NSKeyedArchiveRootObjectKey] isEqual:issues]);
  // Errors
  TRY(![MTLJSONAdapter modelOfClass:Person.class fromJSONDictionary:(id) @[] error:&error] && [error.domain isEqual:MTLJSONAdapterErrorDomain] &&
      error.code == MTLJSONAdapterErrorInvalidJSONDictionary);
  TRY(![MTLJSONAdapter modelOfClass:Person.class fromJSONDictionary:@{@"login" : @5, @"site_admin" : @"maybe"} error:&error] &&
      [error.domain isEqual:MTLTransformerErrorHandlingErrorDomain]);
  TRY(![Issue modelWithDictionary:@{@"title" : @""} error:&error].title.length && ![[Issue modelWithDictionary:@{} error:NULL] validate:&error] &&
      [error.localizedDescription isEqual:@"An issue needs a title"]);
  TRY(![Issue modelWithDictionary:@{@"nonsense" : @1} error:&error] && [error.localizedFailureReason containsString:@"nonsense"]);
  // Clusters
  NSString *uuid = @"E621E1F8-C36C-495A-93FC-0C247A3E6E5F";
  Shape *circle = [MTLJSONAdapter modelOfClass:Shape.class fromJSONDictionary:@{@"kind" : @"circle", @"r" : @1.5} error:NULL];
  Box *box = [MTLJSONAdapter modelOfClass:Shape.class fromJSONDictionary:@{@"kind" : @"box", @"side" : @-3, @"id" : uuid} error:NULL];
  TRY([circle isKindOfClass:Circle.class] && [(Circle *)circle radius] == 1.5f && [box isKindOfClass:Box.class] && box.side == -3);
  TRY([box.identifier.UUIDString isEqual:uuid] && [[MTLJSONAdapter JSONDictionaryFromModel:box error:NULL][@"id"] isEqual:uuid]);
  TRY(![MTLJSONAdapter modelOfClass:Shape.class fromJSONDictionary:@{@"kind" : @"star"} error:&error] && error.code == MTLJSONAdapterErrorNoClassFound);
  // Transformers alone
  NSValueTransformer *t = [NSValueTransformer mtl_arrayMappingTransformerWithTransformer:[NSValueTransformer valueTransformerForName:MTLURLValueTransformerName]];
  NSArray *urls = [t transformedValue:@[ @"a:b", @"c:d" ]];
  TRY([urls[1] isEqual:[NSURL URLWithString:@"c:d"]] && [[t reverseTransformedValue:urls] isEqual:@[ @"a:b", @"c:d" ]]);
  NSLocale *english = [NSLocale localeWithLocaleIdentifier:@"en_US"];
  t = [NSValueTransformer mtl_numberTransformerWithNumberStyle:NSNumberFormatterDecimalStyle locale:english];
  TRY([[t transformedValue:@"1,234.5"] isEqual:@1234.5] && [[t reverseTransformedValue:@1234.5] isEqual:@"1,234.5"]);
  t = [NSValueTransformer mtl_dateTransformerWithDateFormat:@"MMMM d, yyyy" calendar:[NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian]
                                                     locale:english timeZone:[NSTimeZone timeZoneWithName:@"UTC"] defaultDate:nil];
  TRY([[t reverseTransformedValue:[NSDate dateWithTimeIntervalSince1970:0]] isEqual:@"January 1, 1970"]);
  TRY([[t transformedValue:@"January 2, 1970"] timeIntervalSince1970] == 86400);
  t = [NSValueTransformer valueTransformerForName:MTLBooleanValueTransformerName];
  TRY([t transformedValue:@1] == (id)kCFBooleanTrue && [t transformedValue:@0] == (id)kCFBooleanFalse);
  NSDictionary *d = [@{@"a" : @1, @"b" : @2} mtl_dictionaryByRemovingValuesForKeys:@[ @"a" ]];
  TRY([d isEqual:@{@"b" : @2}] && [[@[ @1, NSNull.null ] valueForKeyPath:@"@count"] isEqual:@2]);
  return wrong.count ? [wrong componentsJoinedByString:@"\n"] : @"All trials pass";
}

@interface IssuesViewController : UITableViewController
@end
@implementation IssuesViewController {
  NSArray<Issue *> *_issues;
  UILabel *_said;
}
- (NSString *)file { return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"issues"]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  NSData *kept = [NSData dataWithContentsOfFile:self.file];
  NSKeyedUnarchiver *u = kept ? [[NSKeyedUnarchiver alloc] initForReadingFromData:kept error:NULL] : nil;
  u.requiresSecureCoding = NO;
  NSError *error = nil;
  _issues = [u decodeObjectForKey:NSKeyedArchiveRootObjectKey] ?: [MTLJSONAdapter modelsOfClass:Issue.class fromJSONArray:sample() error:&error];
  self.title = error.localizedDescription ?: kept ? @"Kept Issues" : @"Issues";
  _said = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 320, 300)];
  _said.numberOfLines = 0;
  self.tableView.tableFooterView = _said;
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Trials" style:UIBarButtonItemStylePlain target:self action:@selector(run)];
}
- (void)run { _said.text = trials(); }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return (NSInteger)_issues.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"i"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"i"];
  cell.textLabel.text = _issues[(NSUInteger)path.row].title;
  cell.detailTextLabel.text = _issues[(NSUInteger)path.row].line;
  return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)path {
  Issue *issue = _issues[(NSUInteger)path.row];
  issue.state = issue.state == IssueStateOpen ? IssueStateClosed : IssueStateOpen;
  [t reloadRowsAtIndexPaths:@[ path ] withRowAnimation:UITableViewRowAnimationNone];
  [[NSKeyedArchiver archivedDataWithRootObject:_issues requiringSecureCoding:NO error:NULL] writeToFile:self.file atomically:YES];
  NSData *json = [NSJSONSerialization dataWithJSONObject:[MTLJSONAdapter JSONArrayFromModels:_issues error:NULL] options:NSJSONWritingSortedKeys error:NULL];
  [json writeToFile:[self.file stringByAppendingPathExtension:@"json"] atomically:YES];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[IssuesViewController new]];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
