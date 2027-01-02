#import "Trips.h"

@implementation TripCell
- (void)awakeFromNib {
  [super awakeFromNib];
  _awoke = self.nameLabel != nil && self.daysLabel != nil;  // outlets are connected by now
}
@end

@implementation TripsViewController
- (void)awakeFromNib {
  [super awakeFromNib];
  self.trips = [@[ @{@"name": @"Lisbon", @"days": @4}, @{@"name": @"Oslo", @"days": @2} ] mutableCopy];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.trips.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  TripCell *cell = [tableView dequeueReusableCellWithIdentifier:@"trip" forIndexPath:indexPath];
  NSDictionary *trip = self.trips[indexPath.row];
  cell.nameLabel.text = trip[@"name"];
  cell.daysLabel.text = [NSString stringWithFormat:@"%@ days%@", trip[@"days"], cell.awoke ? @"" : @" (asleep)"];
  return cell;
}
- (void)prepareForSegue:(UIStoryboardSegue *)segue sender:(id)sender {
  if ([segue.identifier isEqualToString:@"showTrip"]) {
    NSIndexPath *path = [self.tableView indexPathForCell:sender];
    ((TripViewController *)segue.destinationViewController).trip = self.trips[path.row];
  }
}
- (IBAction)saveTrip:(UIStoryboardSegue *)segue {
  AddViewController *from = segue.sourceViewController;
  if (!from.field.text.length) return;
  [self.trips addObject:@{@"name": from.field.text, @"days": @1}];
  [self.tableView reloadData];
}
- (IBAction)cancelTrip:(UIStoryboardSegue *)segue {
  self.navigationItem.prompt = @"Nothing added";
}
@end

@implementation TripViewController {
  int _loads;
  MapViewController *_map;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.titleLabel.text = self.trip[@"name"];
  self.title = self.trip[@"name"];
  // An embedded controller is there before viewDidLoad.
  if (self.childViewControllers.firstObject != _map || _map.view.superview != self.box)
    self.titleLabel.text = @"not embedded";
}
- (void)prepareForSegue:(UIStoryboardSegue *)segue sender:(id)sender {
  if ([segue.identifier isEqualToString:@"embedMap"]) {
    _map = segue.destinationViewController;
    _map.place = self.trip[@"name"];
  } else if ([segue.identifier isEqualToString:@"card"]) {
    ((CardViewController *)segue.destinationViewController).message =
        [@"Card of " stringByAppendingString:self.trip[@"name"]];
  }
}
- (BOOL)shouldPerformSegueWithIdentifier:(NSString *)identifier sender:(id)sender {
  if (![identifier isEqualToString:@"forbidden"]) return YES;
  self.titleLabel.text = @"No, thanks";
  return NO;
}
- (IBAction)book:(UIButton *)sender {
  CardViewController *card = [self.storyboard instantiateViewControllerWithIdentifier:@"card"];
  card.message = [NSString stringWithFormat:@"Booked with %@", sender.currentTitle];
  [self presentViewController:card animated:YES completion:nil];
}
@end

@implementation MapViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  self.label.text = [@"Map of " stringByAppendingString:self.place ?: @"nowhere"];
}
@end

@implementation AddViewController
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [self.field becomeFirstResponder];
}
@end

@implementation CardViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  line.text = [self valueForKey:@"line"] == line ? self.message : @"another label";
  __weak UILabel *held = nil;
  @autoreleasepool {
    UILabel *label = [[UILabel alloc] init];
    held = label;
    UILabel *mine = line;
    [self setValue:label forKey:@"line"];
    label = nil;
    [self setValue:mine forKey:@"line"];
  }
  if (held) line.text = @"a weak outlet was kept";
}
- (IBAction)close:(id)sender { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

@implementation HelpViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  self.text.text = [self.text.text stringByAppendingFormat:@": %@", self.nibName ?: @"none"];
}
- (IBAction)done:(id)sender { [self dismissViewControllerAnimated:YES completion:nil]; }
@end

// A segue class of the app's.
@interface CardSegue : UIStoryboardSegue
@end
@implementation CardSegue
- (void)perform {
  UIViewController *to = self.destinationViewController;
  to.modalPresentationStyle = UIModalPresentationFullScreen;
  [self.sourceViewController presentViewController:to animated:NO completion:nil];
}
@end
