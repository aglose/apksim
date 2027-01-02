#import "PBDetailViewController.h"

#import "PBAddressBook.h"
#import "PBFieldCell.h"
#import "UIImage+PBAvatar.h"

typedef NS_ENUM(NSInteger, PBSection) { PBSectionFields, PBSectionNote, PBSectionActions };

@interface PBDetailViewController () <UITextFieldDelegate>
@property(nonatomic, strong) PBAddressBook *book;
@property(nonatomic, copy) NSArray<PBFieldCell *> *fieldCells;
@property(nonatomic, strong) UITableViewCell *noteCell;
@property(nonatomic, strong) UITableViewCell *favouriteCell;
@property(nonatomic, strong) UIImageView *avatarView;
@property(nonatomic, strong) UILabel *nameLabel;
@end

@implementation PBDetailViewController

- (instancetype)initWithPerson:(PBPerson *)person addressBook:(PBAddressBook *)book {
  self = [super initWithStyle:UITableViewStyleGrouped];
  if (self) {
    _person = person;
    _book = book;
  }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
  if (self.person == nil) {
    UILabel *label = [[UILabel alloc] init];
    label.text = @"No Contact Selected";
    label.textColor = [UIColor secondaryLabelColor];
    label.textAlignment = NSTextAlignmentCenter;
    self.tableView.backgroundView = label;
    return;
  }
  self.navigationItem.rightBarButtonItem = self.editButtonItem;
  self.tableView.rowHeight = UITableViewAutomaticDimension;
  self.tableView.estimatedRowHeight = 48;
  self.tableView.allowsSelectionDuringEditing = NO;

  [self buildCells];
  [self buildHeader];
  [self showPerson];
}

- (void)buildCells {
  NSDictionary<NSString *, NSString *> *captions = @{
    PBPersonFirstNameKey : @"First name",
    PBPersonLastNameKey : @"Last name",
    PBPersonCompanyKey : @"Company",
    PBPersonPhoneKey : @"Phone",
    PBPersonEmailKey : @"Email",
  };
  NSMutableArray *cells = [NSMutableArray array];
  for (NSString *key in [PBPerson editableKeys]) {
    PBFieldCell *cell = [[PBFieldCell alloc] initWithCaption:captions[key]];
    cell.textField.delegate = self;
    cell.textField.returnKeyType = UIReturnKeyNext;
    [cell.textField addTarget:self action:@selector(fieldChanged:) forControlEvents:UIControlEventEditingChanged];
    if ([key isEqualToString:PBPersonPhoneKey]) cell.textField.keyboardType = UIKeyboardTypePhonePad;
    if ([key isEqualToString:PBPersonEmailKey]) {
      cell.textField.keyboardType = UIKeyboardTypeEmailAddress;
      cell.textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
      cell.textField.returnKeyType = UIReturnKeyDone;
    }
    [cells addObject:cell];
  }
  self.fieldCells = cells;

  self.noteCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  self.noteCell.textLabel.numberOfLines = 0;
  self.noteCell.textLabel.font = [UIFont systemFontOfSize:15];
  self.noteCell.selectionStyle = UITableViewCellSelectionStyleNone;

  self.favouriteCell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  self.favouriteCell.textLabel.textColor = self.view.tintColor;
}

- (void)buildHeader {
  UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CGRectGetWidth(self.tableView.bounds), 140)];
  self.avatarView = [[UIImageView alloc] initWithFrame:CGRectMake(CGRectGetMidX(header.bounds) - 40, 12, 80, 80)];
  self.avatarView.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
  [header addSubview:self.avatarView];
  self.nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 98, CGRectGetWidth(header.bounds) - 32, 34)];
  self.nameLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  self.nameLabel.font = [UIFont systemFontOfSize:26 weight:UIFontWeightSemibold];
  self.nameLabel.textAlignment = NSTextAlignmentCenter;
  self.nameLabel.adjustsFontSizeToFitWidth = YES;
  self.nameLabel.minimumScaleFactor = 0.6;
  [header addSubview:self.nameLabel];
  self.tableView.tableHeaderView = header;
}

- (void)showPerson {
  self.nameLabel.text = self.person.displayName;
  self.avatarView.image = [UIImage pb_avatarWithInitials:self.person.initials hue:(self.person.identifier * 37 % 100) / 100.0 size:80];
  [[PBPerson editableKeys] enumerateObjectsUsingBlock:^(NSString *key, NSUInteger index, BOOL *stop) {
    UITextField *field = self.fieldCells[index].textField;
    field.text = [self.person valueForKey:key];
    field.userInteractionEnabled = self.editing;  // else a tap is the row's
  }];
  self.noteCell.textLabel.text = self.person.note;
  self.favouriteCell.textLabel.text = [self.book isFavourite:self.person] ? @"Remove from Favourites" : @"Add to Favourites";
}

#pragma mark - Editing

- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
  if (self.editing && !editing) {
    [self.view endEditing:YES];
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    [[PBPerson editableKeys] enumerateObjectsUsingBlock:^(NSString *key, NSUInteger index, BOOL *stop) {
      values[key] = [self.fieldCells[index].textField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    }];
    [self.book updatePerson:self.person values:values];
  }
  [super setEditing:editing animated:animated];
  self.navigationItem.hidesBackButton = editing;
  self.navigationItem.leftBarButtonItem = editing
      ? [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancelEditing:)]
      : nil;
  [self showPerson];
  if (editing) [self.fieldCells.firstObject.textField becomeFirstResponder];
}

- (void)cancelEditing:(id)sender {
  [self showPerson];  // the fields have the person's values again, so there is nothing to save
  [self setEditing:NO animated:YES];
}

- (void)fieldChanged:(UITextField *)sender {
  BOOL named = NO;
  for (NSUInteger i = 0; i < 3; i++) named = named || self.fieldCells[i].textField.text.length > 0;
  self.editButtonItem.enabled = named;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
  NSArray<UITextField *> *fields = [self.fieldCells valueForKey:@"textField"];
  NSUInteger next = [fields indexOfObjectIdenticalTo:textField] + 1;
  if (next < fields.count) {
    [fields[next] becomeFirstResponder];
  } else {
    [textField resignFirstResponder];
  }
  return NO;
}

- (BOOL)textField:(UITextField *)textField shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string {
  if (textField.keyboardType != UIKeyboardTypePhonePad) return YES;
  NSMutableCharacterSet *allowed = [NSMutableCharacterSet characterSetWithCharactersInString:@"+()-. #*,"];
  [allowed formUnionWithCharacterSet:[NSCharacterSet decimalDigitCharacterSet]];
  return [string rangeOfCharacterFromSet:[allowed invertedSet]].location == NSNotFound;
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
  return self.person ? 3 : 0;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
  switch ((PBSection)section) {
    case PBSectionFields:
      return self.fieldCells.count;
    case PBSectionNote:
      return self.person.note ? 1 : 0;
    case PBSectionActions:
      return 1;
  }
  return 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
  return section == PBSectionNote && self.person.note ? @"Note" : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  switch ((PBSection)indexPath.section) {
    case PBSectionFields:
      return self.fieldCells[indexPath.row];
    case PBSectionNote:
      return self.noteCell;
    case PBSectionActions:
      return self.favouriteCell;
  }
  return nil;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
  return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)indexPath {
  return NO;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [tableView deselectRowAtIndexPath:indexPath animated:YES];
  if (indexPath.section == PBSectionActions) {
    [self.book setFavourite:![self.book isFavourite:self.person] person:self.person];
    [self showPerson];
    return;
  }
  if (indexPath.section != PBSectionFields) return;
  NSString *key = [PBPerson editableKeys][indexPath.row];
  if ([key isEqualToString:PBPersonPhoneKey]) [self offerActionsForPhoneFromView:[tableView cellForRowAtIndexPath:indexPath]];
}

- (void)offerActionsForPhoneFromView:(UIView *)source {
  NSString *phone = self.person.phone;
  UIAlertController *sheet = [UIAlertController alertControllerWithTitle:self.person.displayName
                                                                 message:phone
                                                          preferredStyle:UIAlertControllerStyleActionSheet];
  PBWeakify(self);
  [sheet addAction:[UIAlertAction actionWithTitle:@"Call" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
    PBStrongify(self);
    [self callNumber:phone];
  }]];
  [sheet addAction:[UIAlertAction actionWithTitle:@"Copy Number" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
    [[UIPasteboard generalPasteboard] setString:phone];
  }]];
  [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  sheet.popoverPresentationController.sourceView = source;
  sheet.popoverPresentationController.sourceRect = source.bounds;
  [self presentViewController:sheet animated:YES completion:nil];
}

- (void)callNumber:(NSString *)number {
  NSCharacterSet *extra = [[NSCharacterSet characterSetWithCharactersInString:@"+0123456789"] invertedSet];
  NSURLComponents *components = [[NSURLComponents alloc] init];
  components.scheme = @"tel";
  components.path = [[number componentsSeparatedByCharactersInSet:extra] componentsJoinedByString:@""];
  UIApplication *application = [UIApplication sharedApplication];
  if ([application canOpenURL:components.URL]) {
    [application openURL:components.URL options:@{} completionHandler:nil];
    return;
  }
  UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Cannot Call"
                                                                 message:@"This device does not make phone calls."
                                                          preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
  [self presentViewController:alert animated:YES completion:nil];
}

@end
