#import "PBListViewController.h"

#import "PBAddressBook.h"
#import "PBDetailViewController.h"
#import "PBPersonCell.h"

static NSString *const kPersonCellIdentifier = @"PersonCell";

@interface PBListViewController () <UISearchResultsUpdating, UISearchBarDelegate, UISearchControllerDelegate>
@property(nonatomic, strong) PBAddressBook *book;
@property(nonatomic, strong) UILocalizedIndexedCollation *collation;
@property(nonatomic, copy) NSArray<NSArray<PBPerson *> *> *sections;
@property(nonatomic, copy) NSArray<PBPerson *> *results;  // nil unless searching
@property(nonatomic, strong) UISearchController *search;
@property(nonatomic, strong) UILabel *countLabel;
@end

@implementation PBListViewController

- (instancetype)initWithAddressBook:(PBAddressBook *)book {
  self = [super initWithStyle:UITableViewStylePlain];
  if (self) {
    _book = book;
    _collation = [UILocalizedIndexedCollation currentCollation];
    self.title = @"Contacts";
    [self rebuildSections];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(bookDidChange:)
                                                 name:PBAddressBookDidChangeNotification
                                               object:book];
  }
  return self;
}

- (void)dealloc {
  [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
  [super viewDidLoad];
  [self.tableView registerClass:[PBPersonCell class] forCellReuseIdentifier:kPersonCellIdentifier];
  self.tableView.estimatedRowHeight = 60;
  self.tableView.rowHeight = UITableViewAutomaticDimension;
  self.tableView.sectionIndexMinimumDisplayRowCount = 20;

  self.search = [[UISearchController alloc] initWithSearchResultsController:nil];
  self.search.searchResultsUpdater = self;
  self.search.delegate = self;
  self.search.obscuresBackgroundDuringPresentation = NO;
  self.search.searchBar.delegate = self;
  self.search.searchBar.placeholder = @"Name, company or number";
  self.search.searchBar.scopeButtonTitles = @[ @"All", @"Favourites", @"Company" ];
  self.navigationItem.searchController = self.search;
  self.navigationItem.hidesSearchBarWhenScrolling = NO;
  self.definesPresentationContext = YES;

  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Options"
                                                                            style:UIBarButtonItemStylePlain
                                                                           target:self
                                                                           action:@selector(showOptions:)];

  UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 56)];
  self.countLabel = [[UILabel alloc] initWithFrame:footer.bounds];
  self.countLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  self.countLabel.textAlignment = NSTextAlignmentCenter;
  self.countLabel.textColor = [UIColor secondaryLabelColor];
  [footer addSubview:self.countLabel];
  self.tableView.tableFooterView = footer;
  [self updateCount];
}

#pragma mark - Content

- (void)rebuildSections {
  SEL sortKey = self.book.sortsByFirstName ? @selector(firstNameFirst) : @selector(lastNameFirst);
  NSMutableArray<NSMutableArray<PBPerson *> *> *buckets = [NSMutableArray array];
  for (NSUInteger i = 0; i < self.collation.sectionTitles.count; i++) [buckets addObject:[NSMutableArray array]];
  for (PBPerson *person in self.book.people) {
    [buckets[[self.collation sectionForObject:person collationStringSelector:sortKey]] addObject:person];
  }
  NSMutableArray *sections = [NSMutableArray arrayWithCapacity:buckets.count];
  for (NSArray *bucket in buckets) {
    [sections addObject:[self.collation sortedArrayFromArray:bucket collationStringSelector:sortKey]];
  }
  self.sections = sections;
}

- (void)updateCount {
  NSUInteger count = self.results ? self.results.count : self.book.people.count;
  self.countLabel.text = count == 0 ? @"No contacts found" : [NSString localizedStringWithFormat:@"%lu contact%@", (unsigned long)count, count == 1 ? @"" : @"s"];
}

- (void)bookDidChange:(NSNotification *)notification {
  [self rebuildSections];
  if (!self.isViewLoaded) return;
  if (self.search.isActive) {
    [self updateSearchResultsForSearchController:self.search];
  } else {
    [self.tableView reloadData];
  }
}

- (PBPerson *)personAtIndexPath:(NSIndexPath *)indexPath {
  return self.results ? self.results[indexPath.row] : self.sections[indexPath.section][indexPath.row];
}

#pragma mark - Search

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
  NSString *text = [searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  PBSearchScope scope = searchController.searchBar.selectedScopeButtonIndex;
  // Favourites are worth showing before a letter is typed.
  if (!searchController.isActive || (text.length == 0 && scope != PBSearchScopeFavourites)) {
    self.results = nil;
  } else {
    SEL sortKey = self.book.sortsByFirstName ? @selector(firstNameFirst) : @selector(lastNameFirst);
    self.results = [self.collation sortedArrayFromArray:[self.book peopleMatching:text scope:scope] collationStringSelector:sortKey];
  }
  [self updateCount];
  [self.tableView reloadData];
}

- (void)searchBar:(UISearchBar *)searchBar selectedScopeButtonIndexDidChange:(NSInteger)selectedScope {
  [self updateSearchResultsForSearchController:self.search];
}

- (void)didDismissSearchController:(UISearchController *)searchController {
  searchController.searchBar.selectedScopeButtonIndex = PBSearchScopeAll;
  [self updateSearchResultsForSearchController:searchController];
}

#pragma mark - Options

- (void)showOptions:(UIBarButtonItem *)sender {
  UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Options" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
  PBAddressBook *book = self.book;
  NSString *order = book.sortsByFirstName ? @"Sort by Last Name" : @"Sort by First Name";
  [sheet addAction:[UIAlertAction actionWithTitle:order style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
    book.sortsByFirstName = !book.sortsByFirstName;
  }]];
  NSString *companies = book.showsCompanies ? @"Hide Companies" : @"Show Companies";
  [sheet addAction:[UIAlertAction actionWithTitle:companies style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
    book.showsCompanies = !book.showsCompanies;
  }]];
  [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  sheet.popoverPresentationController.barButtonItem = sender;
  [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
  return self.results ? 1 : self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
  return self.results ? self.results.count : self.sections[section].count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  PBPersonCell *cell = [tableView dequeueReusableCellWithIdentifier:kPersonCellIdentifier forIndexPath:indexPath];
  PBPerson *person = [self personAtIndexPath:indexPath];
  [cell showPerson:person company:self.book.showsCompanies favourite:[self.book isFavourite:person]];
  return cell;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
  if (self.results || self.sections[section].count == 0) return nil;
  return self.collation.sectionTitles[section];
}

- (NSArray<NSString *> *)sectionIndexTitlesForTableView:(UITableView *)tableView {
  return self.results ? nil : self.collation.sectionIndexTitles;
}

- (NSInteger)tableView:(UITableView *)tableView sectionForSectionIndexTitle:(NSString *)title atIndex:(NSInteger)index {
  return [self.collation sectionForSectionIndexTitleAtIndex:index];
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  PBDetailViewController *detail = [[PBDetailViewController alloc] initWithPerson:[self personAtIndexPath:indexPath] addressBook:self.book];
  detail.navigationItem.leftBarButtonItem = self.splitViewController.displayModeButtonItem;
  detail.navigationItem.leftItemsSupplementBackButton = YES;
  UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:detail];
  [self showDetailViewController:navigation sender:self];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView
    contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
                                        point:(CGPoint)point {
  PBPerson *person = [self personAtIndexPath:indexPath];
  PBAddressBook *book = self.book;
  BOOL favourite = [book isFavourite:person];
  return [UIContextMenuConfiguration
      configurationWithIdentifier:nil
                  previewProvider:nil
                   actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
                     UIAction *copy = [UIAction actionWithTitle:@"Copy Number" image:nil identifier:nil handler:^(UIAction *action) {
                       [UIPasteboard generalPasteboard].string = person.phone;
                     }];
                     UIAction *star = [UIAction actionWithTitle:favourite ? @"Remove Favourite" : @"Make Favourite"
                                                          image:nil
                                                     identifier:nil
                                                        handler:^(UIAction *action) {
                                                          [book setFavourite:!favourite person:person];
                                                        }];
                     return [UIMenu menuWithTitle:person.displayName children:@[ star, copy ]];
                   }];
}

@end
