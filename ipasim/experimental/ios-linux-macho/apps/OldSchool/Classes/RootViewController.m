#import "RootViewController.h"
#import "AboutViewController.h"
#import "EconomyGraphView.h"
#import "EntryDetailController.h"
#import "FuelEntry.h"
#import "FuelStore.h"

enum { kSortByDate = 0, kSortByEconomy };

@interface RootViewController ()
- (void)reloadGroups;
- (void)updateChrome;
- (FuelEntry *)entryAtIndexPath:(NSIndexPath *)indexPath;
@end

static NSInteger CompareEconomy(id a, id b, void *context) {
  double x = [(FuelEntry *)a economy], y = [(FuelEntry *)b economy];
  NSInteger result = x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
  return *(BOOL *)context ? result : -result;
}

@implementation RootViewController

#pragma mark -
#pragma mark View lifecycle

- (id)initWithStyle:(UITableViewStyle)style {
  if ((self = [super initWithStyle:style])) {
    self.title = LS(@"FuelLog");
    groups_ = [[NSMutableDictionary alloc] init];
    economyFormatter_ = [[NSNumberFormatter alloc] init];
    [economyFormatter_ setNumberStyle:NSNumberFormatterDecimalStyle];
    [economyFormatter_ setMinimumFractionDigits:1];
    [economyFormatter_ setMaximumFractionDigits:1];
    dateFormatter_ = [[NSDateFormatter alloc] init];
    [dateFormatter_ setDateStyle:NSDateFormatterMediumStyle];
    [dateFormatter_ setTimeStyle:NSDateFormatterNoStyle];
    [dateFormatter_ setTimeZone:[NSTimeZone timeZoneWithAbbreviation:@"GMT"]];
    exporter_ = [[CSVExporter alloc] init];
    exporter_.delegate = self;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(storeDidChange:)
                                                 name:FuelStoreDidChangeNotification
                                               object:nil];
  }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];

  self.navigationItem.leftBarButtonItem = self.editButtonItem;
  UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                       target:self
                                                                       action:@selector(addEntry:)];
  self.navigationItem.rightBarButtonItem = add;
  [add release];
  self.navigationItem.backBarButtonItem = [[[UIBarButtonItem alloc] initWithTitle:@"Log" style:UIBarButtonItemStylePlain target:nil
                                                                           action:nil] autorelease];

  sortControl_ = [[UISegmentedControl alloc] initWithItems:[NSArray arrayWithObjects:LS(@"Sort.Date"), LS(@"Sort.Economy"), nil]];
  sortControl_.selectedSegmentIndex = [[NSUserDefaults standardUserDefaults] integerForKey:@"SortOrder"];
  [sortControl_ addTarget:self action:@selector(sortChanged:) forControlEvents:UIControlEventValueChanged];

  UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 150)];
  sortControl_.frame = CGRectMake(16, 10, header.bounds.size.width - 32, 30);
  sortControl_.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [header addSubview:sortControl_];
  graphView_ = [[EconomyGraphView alloc] initWithFrame:CGRectMake(16, 50, header.bounds.size.width - 32, 92)];
  graphView_.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [header addSubview:graphView_];
  self.tableView.tableHeaderView = header;
  [header release];

  statusLabel_ = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 140, 30)];
  statusLabel_.font = [UIFont systemFontOfSize:12];
  statusLabel_.textAlignment = NSTextAlignmentCenter;
  statusLabel_.backgroundColor = [UIColor clearColor];
  statusLabel_.text = LS(@"Export.never");

  UIBarButtonItem *space = [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil
                                                                          action:NULL] autorelease];
  UIBarButtonItem *export = [[[UIBarButtonItem alloc] initWithTitle:@"Export" style:UIBarButtonItemStylePlain target:self
                                                             action:@selector(exportLog:)] autorelease];
  UIBarButtonItem *status = [[[UIBarButtonItem alloc] initWithCustomView:statusLabel_] autorelease];
  UIBarButtonItem *about = [[[UIBarButtonItem alloc] initWithTitle:@"About" style:UIBarButtonItemStylePlain target:self
                                                            action:@selector(showAbout:)] autorelease];
  undoItem_ = [[UIBarButtonItem alloc] initWithTitle:@"Undo" style:UIBarButtonItemStylePlain target:self action:@selector(undo:)];
  trashItem_ = [[UIBarButtonItem alloc] initWithTitle:@"Clear" style:UIBarButtonItemStylePlain target:self action:@selector(clear:)];
  self.toolbarItems = [NSArray arrayWithObjects:export, undoItem_, space, status, space, trashItem_, about, nil];

  [self reloadGroups];
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [self becomeFirstResponder];
}

- (BOOL)canBecomeFirstResponder { return YES; }
- (NSUndoManager *)undoManager { return [[FuelStore sharedStore] undoManager]; }  // shake to undo

- (void)didReceiveMemoryWarning {
  [super didReceiveMemoryWarning];
  [groups_ removeAllObjects];  // rebuilt from the store on demand
}

- (void)dealloc {
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  exporter_.delegate = nil;
  [exporter_ stop];
  [exporter_ release];
  [vehicles_ release];
  [groups_ release];
  [graphView_ release];
  [statusLabel_ release];
  [sortControl_ release];
  [undoItem_ release];
  [trashItem_ release];
  [economyFormatter_ release];
  [dateFormatter_ release];
  [super dealloc];
}

#pragma mark -
#pragma mark Data

- (NSArray *)entriesInSection:(NSInteger)section {
  NSString *vehicle = [vehicles_ objectAtIndex:section];
  NSArray *entries = [groups_ objectForKey:vehicle];
  if (entries == nil) {
    entries = [[FuelStore sharedStore] entriesForVehicle:vehicle];
    if (sortControl_.selectedSegmentIndex == kSortByEconomy) {
      BOOL ascending = YES;
      entries = [entries sortedArrayUsingFunction:CompareEconomy context:&ascending];
    }
    [groups_ setObject:entries forKey:vehicle];
  }
  return entries;
}

- (FuelEntry *)entryAtIndexPath:(NSIndexPath *)indexPath {
  return [[self entriesInSection:indexPath.section] objectAtIndex:indexPath.row];
}

- (void)reloadGroups {
  [vehicles_ autorelease];
  vehicles_ = [[[FuelStore sharedStore] vehicles] retain];
  [groups_ removeAllObjects];
  [self.tableView reloadData];
  [self updateChrome];
}

- (void)updateChrome {
  NSUInteger count = [[[FuelStore sharedStore] entries] count];
  undoItem_.enabled = [self.undoManager canUndo];
  trashItem_.enabled = count > 0;
  NSMutableArray *values = [NSMutableArray array];
  for (NSString *vehicle in vehicles_) {
    [values addObject:[NSNumber numberWithDouble:[[FuelStore sharedStore] economyForVehicle:vehicle]]];
  }
  [graphView_ setValues:values labels:vehicles_];
}

- (void)storeDidChange:(NSNotification *)notification {
  // Once per turn of the run loop, however many entries changed.
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reloadGroups) object:nil];
  [self performSelector:@selector(reloadGroups) withObject:nil afterDelay:0];
}

#pragma mark -
#pragma mark Actions

- (void)sortChanged:(UISegmentedControl *)sender {
  [[NSUserDefaults standardUserDefaults] setInteger:sender.selectedSegmentIndex forKey:@"SortOrder"];
  [[NSUserDefaults standardUserDefaults] synchronize];
  [self reloadGroups];
}

- (void)addEntry:(id)sender {
  EntryEditController *editor = [[EntryEditController alloc] initWithVehicle:[vehicles_ count] ? [vehicles_ objectAtIndex:0] : nil];
  editor.delegate = self;
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
  [self presentModalViewController:nav animated:YES];
  [nav release];
  [editor release];
}

- (void)entryEditController:(EntryEditController *)controller didFinishWithEntry:(FuelEntry *)entry {
  if (entry) [[FuelStore sharedStore] addEntry:entry];
  [self dismissModalViewControllerAnimated:YES];
}

- (void)undo:(id)sender { [self.undoManager undo]; }

- (void)showAbout:(id)sender {
  AboutViewController *about = [[AboutViewController alloc] initWithStyle:UITableViewStyleGrouped];
  [self.navigationController pushViewController:about animated:YES];
  [about release];
}

- (void)clear:(id)sender {
  NSUInteger count = [[[FuelStore sharedStore] entries] count];
  UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:[NSString stringWithFormat:@"Delete all %lu fill-ups?", (unsigned long)count]
                                                     delegate:self
                                            cancelButtonTitle:@"Cancel"
                                       destructiveButtonTitle:@"Delete All"
                                            otherButtonTitles:nil];
  if ([vehicles_ count] > 1) {
    for (NSString *vehicle in vehicles_) [sheet addButtonWithTitle:[NSString stringWithFormat:@"Only %@", vehicle]];
  }
  [sheet showFromToolbar:self.navigationController.toolbar];
  [sheet release];
}

- (void)actionSheet:(UIActionSheet *)actionSheet clickedButtonAtIndex:(NSInteger)buttonIndex {
  if (buttonIndex == actionSheet.cancelButtonIndex) return;
  if (buttonIndex == actionSheet.destructiveButtonIndex) {
    [[FuelStore sharedStore] removeEntriesForVehicle:nil];
  } else {
    NSString *title = [actionSheet buttonTitleAtIndex:buttonIndex];
    [[FuelStore sharedStore] removeEntriesForVehicle:[title substringFromIndex:[@"Only " length]]];
  }
}

#pragma mark -
#pragma mark Export

- (void)exportLog:(id)sender {
  [exporter_ exportEntries:[[FuelStore sharedStore] entries] copies:2000];
}

- (void)exporter:(CSVExporter *)exporter didReachPercent:(NSInteger)percent {
  statusLabel_.text = [NSString stringWithFormat:LS(@"Export.progress"), (int)percent];
}

- (void)exporter:(CSVExporter *)exporter didFinishAtPath:(NSString *)path rows:(NSInteger)rows {
  statusLabel_.text = [NSString stringWithFormat:LS(@"Export.done"), (int)rows];
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
  NSArray *lines = [text componentsSeparatedByString:@"\r\n"];
  if ([lines count] > 1) [defaults setObject:[lines objectAtIndex:1] forKey:@"LastExportFirstRow"];
  [defaults setInteger:(NSInteger)[lines count] - 2 forKey:@"LastExportRows"];  // without the header and the last newline
}

#pragma mark -
#pragma mark Table view data source and delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return MAX([vehicles_ count], 1u); }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
  return [vehicles_ count] ? [[self entriesInSection:section] count] : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
  if ([vehicles_ count] == 0) return nil;
  NSString *vehicle = [vehicles_ objectAtIndex:section];
  NSNumber *economy = [NSNumber numberWithDouble:[[FuelStore sharedStore] economyForVehicle:vehicle]];
  return [NSString stringWithFormat:@"%@ – %@ l/100 km", vehicle, [economyFormatter_ stringFromNumber:economy]];
}

- (UITableViewCell *)emptyCellInTableView:(UITableView *)tableView {
  UITableViewCell *cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil] autorelease];
  cell.textLabel.text = LS(@"Empty.\"title\"");
  cell.textLabel.numberOfLines = 0;
  cell.textLabel.textAlignment = NSTextAlignmentCenter;
  cell.textLabel.textColor = [UIColor grayColor];
  cell.selectionStyle = UITableViewCellSelectionStyleNone;
  return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  static NSString *CellIdentifier = @"Entry";
  if ([vehicles_ count] == 0) return [self emptyCellInTableView:tableView];

  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:CellIdentifier];
  if (cell == nil) {
    cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:CellIdentifier] autorelease];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  }
  FuelEntry *entry = [self entryAtIndexPath:indexPath];
  NSNumber *economy = [NSNumber numberWithDouble:entry.economy];
  cell.textLabel.text = [NSString stringWithFormat:@"%@ l/100 km", [economyFormatter_ stringFromNumber:economy]];
  cell.detailTextLabel.text = [NSString stringWithFormat:@"%@, %.0f km", [dateFormatter_ stringFromDate:entry.date], entry.distance];
  return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
  return [vehicles_ count] ? 54 : 120;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath { return [vehicles_ count] > 0; }

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
    forRowAtIndexPath:(NSIndexPath *)indexPath {
  if (editingStyle != UITableViewCellEditingStyleDelete) return;
  [[FuelStore sharedStore] removeEntry:[self entryAtIndexPath:indexPath]];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  if ([vehicles_ count] == 0) return;
  EntryDetailController *detail = [[EntryDetailController alloc] initWithEntry:[self entryAtIndexPath:indexPath]];
  [self.navigationController pushViewController:detail animated:YES];
  [detail release];
}

@end
