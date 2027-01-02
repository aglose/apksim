#import "AboutViewController.h"
#import "FuelEntry.h"
#import "FuelStore.h"

@implementation AboutViewController

- (id)initWithStyle:(UITableViewStyle)style {
  if ((self = [super initWithStyle:style])) {
    self.title = @"About";
    queue_ = [[NSOperationQueue alloc] init];
    titles_ = [[NSArray alloc] initWithObjects:@"Version", @"Launches", @"Fill-ups in memory", @"Archive check", @"Last export", nil];
    values_ = [[NSMutableArray alloc] init];
  }
  return self;
}

- (void)dealloc {
  [queue_ cancelAllOperations];
  [queue_ release];
  [titles_ release];
  [values_ release];
  [super dealloc];
}

- (void)viewDidLoad {
  [super viewDidLoad];
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
  NSString *row = [defaults stringForKey:@"LastExportFirstRow"];
  [values_ addObject:[NSString stringWithFormat:@"%@ (%@)", [info objectForKey:@"CFBundleShortVersionString"],
                                                [info objectForKey:(NSString *)kCFBundleVersionKey]]];
  [values_ addObject:[NSString stringWithFormat:@"%ld", (long)[defaults integerForKey:@"LaunchCount"]]];
  [values_ addObject:[NSString stringWithFormat:@"%ld", (long)[FuelEntry liveCount]]];
  [values_ addObject:@"…"];
  [values_ addObject:row ? row : @"–"];

  NSInvocationOperation *operation = [[NSInvocationOperation alloc] initWithTarget:self
                                                                          selector:@selector(checkArchive:)
                                                                            object:[[FuelStore sharedStore] entries]];
  [queue_ addOperation:operation];
  [operation release];
}

// Round trip of the log through a keyed archive, on a worker thread.
- (void)checkArchive:(NSArray *)entries {
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:entries];
  NSArray *copy = [NSKeyedUnarchiver unarchiveObjectWithData:data];
  BOOL same = [copy isEqualToArray:entries];
  [self performSelectorOnMainThread:@selector(archiveChecked:)
                         withObject:[NSString stringWithFormat:@"%@, %lu", same ? @"OK" : @"Damaged", (unsigned long)[copy count]]
                      waitUntilDone:YES];
  [pool drain];
}

- (void)archiveChecked:(NSString *)result {
  [values_ replaceObjectAtIndex:3 withObject:result];
  NSArray *paths = [NSArray arrayWithObject:[NSIndexPath indexPathForRow:3 inSection:0]];
  [self.tableView reloadRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [titles_ count]; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"About"];
  if (cell == nil) {
    cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"About"] autorelease];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
  }
  cell.textLabel.text = [titles_ objectAtIndex:indexPath.row];
  cell.detailTextLabel.text = [values_ objectAtIndex:indexPath.row];
  return cell;
}

@end
