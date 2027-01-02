#import "DiagnosticsViewController.h"
#import "DYDefaults.h"
#import "DYTestCase.h"
#import "Tracking.h"

@implementation DiagnosticsViewController {
  NSArray<DYTestResult *> *_results;
  NSArray<NSString *> *_facts;
}

- (instancetype)init {
  if ((self = [super initWithStyle:UITableViewStyleGrouped])) self.title = @"Diagnostics";
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.tableView.rowHeight = UITableViewAutomaticDimension;
  self.tableView.estimatedRowHeight = 44;
  _results = [DYTestCase runAll];
  NSUInteger failed = [[_results filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"failure != nil"]] count];
  _facts = @[
    failed ? [NSString stringWithFormat:@"%lu of %lu checks failed", (unsigned long)failed, (unsigned long)_results.count]
           : [NSString stringWithFormat:@"All %lu checks passed", (unsigned long)_results.count],
    [NSString stringWithFormat:@"Launches: %ld", (long)DYDefaults.shared.launches],
    [NSString stringWithFormat:@"Last deal: %@", DYDefaults.shared.lastDeal ?: @"none"],
    [NSString stringWithFormat:@"Screens: %@", [DYTracker.screens componentsJoinedByString:@" > "]],
  ];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section ? _results.count : _facts.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"line"]
                              ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"line"];
  cell.textLabel.numberOfLines = cell.detailTextLabel.numberOfLines = 0;
  cell.textLabel.textColor = UIColor.labelColor;
  if (indexPath.section == 0) {
    cell.textLabel.text = _facts[indexPath.row];
    cell.detailTextLabel.text = nil;
    return cell;
  }
  DYTestResult *result = _results[indexPath.row];
  cell.textLabel.text = [(result.failure ? @"✗ " : @"✓ ") stringByAppendingString:result.name];
  cell.textLabel.textColor = result.failure ? UIColor.systemRedColor : UIColor.labelColor;
  cell.detailTextLabel.text = result.failure;
  return cell;
}

@end
