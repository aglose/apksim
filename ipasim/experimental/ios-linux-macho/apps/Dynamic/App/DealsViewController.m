#import "DealsViewController.h"
#import "DYDefaults.h"
#import "DYObserving.h"
#import "Deal.h"
#import "DiagnosticsViewController.h"
#import "FormViewController.h"
#import "Plugins.h"

// Follows its deal with key-value observing, so that nobody has to reload it.
@interface DealCell : UITableViewCell
@property (nonatomic, strong) Deal *deal;
@end

@implementation DealCell

static void *DealCellContext = &DealCellContext;

+ (NSArray<NSString *> *)keyPaths { return @[ @"summary", @"weighted", @"hot" ]; }

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
  if ((self = [super initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier])) {
    self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    self.textLabel.adjustsFontForContentSizeCategory = YES;
    self.detailTextLabel.textColor = UIColor.secondaryLabelColor;
  }
  return self;
}

- (void)dealloc { self.deal = nil; }

- (void)setDeal:(Deal *)deal {
  for (NSString *path in self.class.keyPaths) [_deal removeObserver:self forKeyPath:path context:DealCellContext];
  _deal = deal;
  for (NSString *path in self.class.keyPaths) [_deal addObserver:self forKeyPath:path options:0 context:DealCellContext];
  if (deal) [self show];
}

- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
  if (context != DealCellContext) return [super observeValueForKeyPath:path ofObject:object change:change context:context];
  [self show];
}

- (void)show {
  self.textLabel.text = self.deal.summary;
  NSString *hot = self.deal.isHot ? @" · hot" : @"";
  self.detailTextLabel.text = [NSString stringWithFormat:@"€%.0f at %.0f %%%@", self.deal.amount, self.deal.probability * 100, hot];
  [self setNeedsLayout];
}

- (void)prepareForReuse {
  [super prepareForReuse];
  self.deal = nil;
}

@end

@interface DealsViewController ()
@property (nonatomic, strong) Pipeline *pipeline;
@property (nonatomic, strong) UILabel *totalLabel;
@property (nonatomic, strong) NSArray<NSNumber *> *stages;  // with deals in them
@property (nonatomic, strong) NSMutableArray<DYObservation *> *observations;
@end

@implementation DealsViewController

- (instancetype)initWithPipeline:(Pipeline *)pipeline {
  if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
    _pipeline = pipeline;
    self.title = @"Dealboard";
  }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  [self.tableView registerClass:DealCell.class forCellReuseIdentifier:@"deal"];
  UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
  self.totalLabel = [[UILabel alloc] initWithFrame:CGRectInset(header.bounds, 20, 8)];
  self.totalLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  self.totalLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  self.totalLabel.accessibilityIdentifier = @"total";
  [header addSubview:self.totalLabel];
  self.tableView.tableHeaderView = header;

  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                         target:self
                                                                                         action:@selector(addDeal)];
  UIBarButtonItem *space = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
  self.toolbarItems = @[
    [[UIBarButtonItem alloc] initWithTitle:@"Export" style:UIBarButtonItemStylePlain target:self action:@selector(chooseExport:)], space,
    [[UIBarButtonItem alloc] initWithTitle:@"Diagnostics" style:UIBarButtonItemStylePlain target:self action:@selector(showDiagnostics)]
  ];

  NSNumberFormatter *euros = [NSNumberFormatter new];
  euros.numberStyle = NSNumberFormatterCurrencyStyle;
  euros.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
  euros.currencyCode = @"EUR";
  euros.maximumFractionDigits = 0;
  __weak typeof(self) weakSelf = self;
  self.observations = [NSMutableArray array];
  [self.observations addObject:[self.pipeline dy_observe:@"weightedTotal"
                                                 options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew
                                                   block:^(id object, NSDictionary *change) {
                                                     NSString *total = [euros stringFromNumber:change[NSKeyValueChangeNewKey]];
                                                     weakSelf.totalLabel.text = [@"Weighted: " stringByAppendingString:total];
                                                   }]];
  [self.observations addObject:[self.pipeline dy_observe:@"deals"
                                                 options:0
                                                   block:^(id object, NSDictionary *change) { [weakSelf regroup]; }]];
  [self regroup];
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self regroup];  // a deal may have changed its stage
}

- (void)dealloc { [_observations makeObjectsPerformSelector:@selector(stop)]; }

- (void)regroup {
  NSArray *stages = [self.pipeline valueForKeyPath:@"deals.@distinctUnionOfObjects.stage"];
  self.stages = [stages sortedArrayUsingSelector:@selector(compare:)];
  [self.tableView reloadData];
}

#pragma mark - Actions

- (void)addDeal {
  Deal *deal = [Deal new];
  deal.title = @"New deal";
  deal.probability = 0.1;
  [[self.pipeline mutableArrayValueForKey:@"deals"] addObject:deal];
  [self edit:deal];
}

- (void)edit:(Deal *)deal {
  DYDefaults.shared.lastDeal = deal.title;
  [self.navigationController pushViewController:[[FormViewController alloc] initWithModel:deal] animated:YES];
}

- (void)showDiagnostics {
  [self.navigationController pushViewController:[DiagnosticsViewController new] animated:YES];
}

- (void)chooseExport:(UIBarButtonItem *)sender {
  UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Export as" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
  for (Class<DYPlugin> plugin in DYPluginRegistry.plugins) {
    [sheet addAction:[UIAlertAction actionWithTitle:[plugin displayName]
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
                                              id<DYPlugin> exporter = [(Class)plugin new];
                                              [self showText:[exporter exportDeals:self.pipeline.deals] title:action.title];
                                            }]];
  }
  [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  sheet.popoverPresentationController.barButtonItem = sender;
  [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showText:(NSString *)text title:(NSString *)title {
  UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:text preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Table

- (NSArray<Deal *> *)dealsInSection:(NSInteger)section { return [self.pipeline dealsInStage:self.stages[section].integerValue]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.stages.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self dealsInSection:section].count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
  return DealStageName(self.stages[section].integerValue);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  DealCell *cell = [tableView dequeueReusableCellWithIdentifier:@"deal" forIndexPath:indexPath];
  cell.deal = [self dealsInSection:indexPath.section][indexPath.row];
  return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [self edit:[self dealsInSection:indexPath.section][indexPath.row]];
}

@end
