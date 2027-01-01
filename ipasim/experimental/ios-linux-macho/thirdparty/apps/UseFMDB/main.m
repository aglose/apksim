// A shelf of books in SQLite, through FMDB: a queue, transactions, dates, blobs, functions of its own, errors.
@import UIKit;
#import <fmdb/FMDB.h>

@interface Shelf : NSObject
@property (nonatomic, readonly) FMDatabaseQueue *queue;
- (instancetype)initWithPath:(NSString *)path;
- (NSArray<NSDictionary *> *)booksMatching:(NSString *)text;
- (NSError *)add:(NSString *)title pages:(NSInteger)pages added:(NSDate *)date cover:(NSData *)cover;
- (void)remove:(NSNumber *)identifier;
- (BOOL)import:(NSInteger)count failingAt:(NSInteger)bad;
- (NSString *)summary;
@end

@implementation Shelf
- (instancetype)initWithPath:(NSString *)path {
  if (!(self = [super init])) return nil;
  _queue = [FMDatabaseQueue databaseQueueWithPath:path];
  [_queue inDatabase:^(FMDatabase *db) {
    db.shouldCacheStatements = YES;
    if (db.userVersion < 1) {
      BOOL made = [db executeStatements:@"create table book (id integer primary key autoincrement, title text not null unique, pages integer, "
                                         "added real, rating real, cover blob); create index book_title on book (title);"];
      if (!made) NSLog(@"schema: %@", db.lastErrorMessage);
      db.userVersion = 1;
    }
    [db makeFunctionNamed:@"initials" arguments:1 block:^(void *context, int argc, void **argv) {
      if ([db valueType:argv[0]] != SqliteValueTypeText) { [db resultNullInContext:context]; return; }
      NSMutableString *all = [NSMutableString string];
      for (NSString *word in [[db valueString:argv[0]] componentsSeparatedByString:@" "])
        if (word.length) [all appendString:[word substringWithRange:[word rangeOfComposedCharacterSequenceAtIndex:0]]];
      [db resultString:all context:context];
    }];
  }];
  return self;
}
- (NSArray<NSDictionary *> *)booksMatching:(NSString *)text {
  NSMutableArray *found = [NSMutableArray array];
  [_queue inDatabase:^(FMDatabase *db) {
    FMResultSet *rs = text.length ? [db executeQuery:@"select *, initials(title) as short from book where title like :t or short = :s order by title"
                                         withParameterDictionary:@{@"t" : [NSString stringWithFormat:@"%%%@%%", text], @"s" : text}]
                                  : [db executeQuery:@"select *, initials(title) as short from book order by title"];
    while ([rs next]) {
      NSMutableDictionary *book = [rs.resultDictionary mutableCopy];
      book[@"date"] = [rs dateForColumn:@"added"] ?: NSDate.distantPast;
      book[@"bytes"] = @([rs dataForColumn:@"cover"].length);
      book[@"unrated"] = @([rs columnIsNull:@"rating"]);
      [found addObject:book];
    }
  }];
  return found;
}
- (NSError *)add:(NSString *)title pages:(NSInteger)pages added:(NSDate *)date cover:(NSData *)cover {
  __block NSError *error = nil;
  [_queue inDatabase:^(FMDatabase *db) {
    if (![db executeUpdate:@"insert into book (title, pages, added, cover) values (?, ?, ?, ?)", title, @(pages), date, cover ?: (id)NSNull.null])
      error = db.lastError;
  }];
  return error;
}
- (void)remove:(NSNumber *)identifier {
  [_queue inDatabase:^(FMDatabase *db) { [db executeUpdate:@"delete from book where id = ?" values:@[ identifier ] error:NULL]; }];
}
- (BOOL)import:(NSInteger)count failingAt:(NSInteger)bad {
  __block BOOL done = YES;
  [_queue inTransaction:^(FMDatabase *db, BOOL *rollback) {
    for (NSInteger i = 0; i < count; i++) {
      NSString *title = i == bad ? nil : [NSString stringWithFormat:@"Volume %03ld", (long)i];
      if (![db executeUpdateWithFormat:@"insert into book (title, pages, added) values (%@, %d, %f)", title, (int)(100 + i), 86400.0 * i]) {
        NSLog(@"import: %d %@", db.lastErrorCode, db.lastErrorMessage);
        *rollback = YES;
        done = NO;
        return;
      }
    }
  }];
  return done;
}
- (NSString *)summary {
  __block NSString *text;
  [_queue inDatabase:^(FMDatabase *db) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateStyle = NSDateFormatterMediumStyle;
    text = [NSString stringWithFormat:@"%d books, %ld pages, newest %@", [db intForQuery:@"select count(*) from book"],
                                      [db longForQuery:@"select total(pages) from book"],
                                      [f stringFromDate:[db dateForQuery:@"select max(added) from book"] ?: NSDate.distantPast]];
  }];
  return text;
}
@end

// ---- What has no place in the user interface: each line is "ok" or what went wrong. ----
static NSString *trials(NSString *folder) {
  NSMutableArray *wrong = [NSMutableArray array];
#define TRY(...) \
  if (!(__VA_ARGS__)) [wrong addObject:@(#__VA_ARGS__)]
  FMDatabase *db = [FMDatabase databaseWithPath:nil];
  TRY([db open] && db.goodConnection);
  TRY([FMDatabase isSQLiteThreadSafe] && [FMDatabase sqliteLibVersion].length > 0);
  TRY([db executeUpdate:@"create table t (a, b, c, d)"]);
  NSError *error = nil;
  TRY([db executeUpdate:@"insert into t values (?, ?, ?, ?)" values:@[ @1, @"zwei", @3.5, [NSData dataWithBytes:"\0\1\2" length:3] ] error:&error] && !error);
  TRY([db executeUpdate:@"insert into t values (?, ?, ?, ?)", @(LLONG_MAX), @YES, [NSDate dateWithTimeIntervalSince1970:1000.25], NSNull.null]);
  TRY(db.changes == 1 && db.lastInsertRowId == 2);
  FMResultSet *rs = [db executeQuery:@"select a, b, c, d, a as A2 from t order by rowid"];
  TRY([rs next] && [rs intForColumn:@"a"] == 1 && [[rs stringForColumn:@"b"] isEqual:@"zwei"] && [rs doubleForColumnIndex:2] == 3.5);
  TRY([[rs dataForColumn:@"d"] isEqual:[NSData dataWithBytes:"\0\1\2" length:3]] && rs.columnCount == 5 && [rs columnIndexForName:@"a2"] == 4);
  TRY([rs[@"b"] isEqual:@"zwei"] && [rs[2] isEqual:@3.5] && [[rs columnNameForIndex:3] isEqual:@"d"]);
  TRY([rs next] && [rs longLongIntForColumn:@"a"] == LLONG_MAX && [rs boolForColumn:@"b"] && [rs dateForColumn:@"c"].timeIntervalSince1970 == 1000.25);
  TRY([rs columnIsNull:@"d"] && [rs objectForColumn:@"d"] == NSNull.null && ![rs next] && !db.hasOpenResultSets);
  // Errors
  db.logsErrors = NO;
  TRY(![db executeQuery:@"select * from nowhere"] && db.hadError && db.lastErrorCode == 1 && [db.lastErrorMessage isEqual:@"no such table: nowhere"]);
  TRY([db.lastError.domain isEqual:@"FMDatabase"] && [db.lastError.localizedDescription isEqual:@"no such table: nowhere"]);
  TRY(![db executeUpdate:@"insert into t (a) values (?, ?)" withErrorAndBindings:&error, @1, @2] && error.code == 1);
  TRY(![db executeQuery:@"select ?" withArgumentsInArray:@[]]);
  // Transactions and save points
  TRY([db beginTransaction] && db.isInTransaction && [db executeUpdate:@"delete from t"] && [db rollback] && [db intForQuery:@"select count(*) from t"] == 2);
  error = [db inSavePoint:^(BOOL *rollback) {
    [db executeUpdate:@"delete from t where a = ?", @1];
    *rollback = YES;
  }];
  TRY(!error && [db intForQuery:@"select count(*) from t"] == 2);
  // Functions, date formats, introspection
  [db makeFunctionNamed:@"twice" arguments:1 block:^(void *context, int argc, void **argv) { [db resultLong:[db valueLong:argv[0]] * 2 context:context]; }];
  [db makeFunctionNamed:@"fails" arguments:0 block:^(void *context, int argc, void **argv) { [db resultError:@"on purpose" context:context]; }];
  TRY([db intForQuery:@"select twice(21)"] == 42);
  TRY([db intForQuery:@"select fails()"] == 0 && [db.lastErrorMessage isEqual:@"on purpose"]);
  [db setDateFormat:[FMDatabase storeableDateFormat:@"yyyy-MM-dd HH:mm:ss"]];
  [db executeUpdate:@"create table e (at text)"];
  [db executeUpdate:@"insert into e values (?)", [NSDate dateWithTimeIntervalSince1970:0]];
  TRY([[db stringForQuery:@"select at from e"] isEqual:@"1970-01-01 00:00:00"] && [db dateForQuery:@"select at from e"].timeIntervalSince1970 == 0);
  TRY([db tableExists:@"E"] && ![db tableExists:@"f"] && [db columnExists:@"b" inTableWithName:@"t"] && [db validateSQL:@"select 1" error:NULL]);
  __block int rows = 0;
  TRY([db executeStatements:@"select a from t; select at from e" withResultBlock:^int(NSDictionary *row) { rows++; return 0; }] && rows == 3);
  TRY([db close] && !db.isOpen);
  // A pool, from several threads at once
  NSString *path = [folder stringByAppendingPathComponent:@"pool.db"];
  FMDatabasePool *pool = [FMDatabasePool databasePoolWithPath:path];
  [pool inDatabase:^(FMDatabase *d) { [d executeStatements:@"pragma journal_mode = wal; create table n (v integer);"]; }];
  dispatch_apply(4, dispatch_get_global_queue(0, 0), ^(size_t i) {
    [pool inDatabase:^(FMDatabase *d) {
      d.maxBusyRetryTimeInterval = 10;
      for (int k = 0; k < 10; k++) [d executeUpdate:@"insert into n values (?)", @(i * 10 + (size_t)k)];
    }];
  });
  __block int sum = 0;
  [pool inDatabase:^(FMDatabase *d) { sum = [d intForQuery:@"select sum(v) from n"]; }];
  TRY(sum == 780 && pool.countOfOpenDatabases >= 1);
  [pool releaseAllDatabases];
  TRY(pool.countOfOpenDatabases == 0);
  return wrong.count ? [wrong componentsJoinedByString:@"\n"] : @"All trials pass";
}

@interface ShelfViewController : UITableViewController <UISearchBarDelegate>
@end

@implementation ShelfViewController {
  Shelf *_shelf;
  NSArray<NSDictionary *> *_books;
  UISearchBar *_search;
  UILabel *_summary;
  NSString *_folder;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Shelf";
  _folder = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
  _shelf = [[Shelf alloc] initWithPath:[_folder stringByAppendingPathComponent:@"shelf.db"]];
  _search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 56)];
  _search.delegate = self;
  _search.placeholder = @"Title or initials";
  _search.autocapitalizationType = UITextAutocapitalizationTypeNone;
  self.tableView.tableHeaderView = _search;
  _summary = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 320, 120)];
  _summary.numberOfLines = 0;
  _summary.textAlignment = NSTextAlignmentCenter;
  self.tableView.tableFooterView = _summary;
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"More" style:UIBarButtonItemStylePlain target:self action:@selector(more)];
  [self reload];
}
- (void)reload {
  _books = [_shelf booksMatching:_search.text];
  _summary.text = _shelf.summary;
  [self.tableView reloadData];
}
- (void)add {
  UIAlertController *ask = [UIAlertController alertControllerWithTitle:@"New Book" message:nil preferredStyle:UIAlertControllerStyleAlert];
  [ask addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Title"; }];
  [ask addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
    NSString *title = ask.textFields.firstObject.text;
    NSError *error = [self->_shelf add:title pages:(NSInteger)title.length * 10 added:[NSDate dateWithTimeIntervalSince1970:1700000000]
                                 cover:[title dataUsingEncoding:NSUTF16LittleEndianStringEncoding]];
    [self reload];
    if (error) self->_summary.text = [NSString stringWithFormat:@"%ld: %@", (long)error.code, error.localizedDescription];
  }]];
  [self presentViewController:ask animated:YES completion:nil];
}
- (void)more {
  UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
  void (^choice)(NSString *, NSString * (^)(void)) = ^(NSString *title, NSString * (^act)(void)) {
    [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
      dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSString *said = act();
        dispatch_async(dispatch_get_main_queue(), ^{
          [self reload];
          self->_summary.text = [NSString stringWithFormat:@"%@\n%@", said, self->_summary.text];
        });
      });
    }]];
  };
  Shelf *shelf = _shelf;
  NSString *folder = _folder;
  choice(@"Import 200", ^{ return [shelf import:200 failingAt:-1] ? @"Imported" : @"Import failed"; });
  choice(@"Import Badly", ^{ return [shelf import:50 failingAt:30] ? @"Imported" : @"Rolled back"; });
  choice(@"Trials", ^{ return trials(folder); });
  [self presentViewController:sheet animated:YES completion:nil];
}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text { [self reload]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return (NSInteger)_books.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"b"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"b"];
  NSDictionary *b = _books[(NSUInteger)path.row];
  static NSDateFormatter *day;
  if (!day) { day = [NSDateFormatter new]; day.dateFormat = @"d MMM yyyy"; }
  cell.textLabel.text = b[@"title"];
  cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@ pages · %@ · %@ bytes%@", b[@"short"], b[@"pages"], [day stringFromDate:b[@"date"]], b[@"bytes"],
                                                         [b[@"unrated"] boolValue] ? @"" : @" · rated"];
  return cell;
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
  [_shelf remove:_books[(NSUInteger)path.row][@"id"]];
  _books = [_shelf booksMatching:_search.text];
  [t deleteRowsAtIndexPaths:@[ path ] withRowAnimation:UITableViewRowAnimationAutomatic];
  _summary.text = _shelf.summary;
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[ShelfViewController new]];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
