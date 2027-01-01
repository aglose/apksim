// A contact's card: what is known of somebody, things to do with it, and the form to change it or to add a new one.
#import <ContactsUI/ContactsUI.h>
#import "Contacts_Private.h"

typedef NS_ENUM(NSInteger, ApxCard) { ApxCardKnown, ApxCardUnknown, ApxCardNew };

@interface ApxCardRow : NSObject {
 @package
  NSString *_text, *_detail;
  CNContactProperty *_property;
  void (^_press)(void);  // something to do, instead of a property
}
@end
@implementation ApxCardRow
@end
// A line of the form: a property that is one text, or a value of one that has several.
@interface ApxCardField : NSObject {
 @package
  NSString *_key;
  CNLabeledValue *_value;  // nil: there is none yet
  UITextField *_text;
}
@end
@implementation ApxCardField
@end

@interface CNContactViewController () <UITableViewDataSource, UITableViewDelegate, CNContactPickerDelegate>
@end
@implementation CNContactViewController {
  ApxCard _kind;
  UITableView *_table;
  NSArray<ApxCardRow *> *_rows;
  NSArray<ApxCardField *> *_fields;  // nil: the card is shown, not the form
  CNContact *_edited;                // what the form began with
  BOOL _adding;                      // the form adds something to the contacts
  NSString *_litKey, *_litIdentifier;
}
+ (id<CNKeyDescriptor>)descriptorForRequiredKeys { return [CNContactVCardSerialization descriptorForRequiredKeys]; }
- (instancetype)initApxKind:(ApxCard)kind contact:(CNContact *)contact {
  if (contact && ![contact areKeysAvailable:@[ [CNContactViewController descriptorForRequiredKeys] ]])
    [NSException raise:CNContactPropertyNotFetchedExceptionName
                format:@"The contact was fetched without some of the keys of +[CNContactViewController descriptorForRequiredKeys]"];
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _kind = kind;
    _contact = [contact copy] ?: [CNContact new];
    _allowsEditing = _allowsActions = YES;
  }
  return self;
}
+ (instancetype)viewControllerForContact:(CNContact *)c { return [[self alloc] initApxKind:ApxCardKnown contact:c]; }
+ (instancetype)viewControllerForUnknownContact:(CNContact *)c { return [[self alloc] initApxKind:ApxCardUnknown contact:c]; }
+ (instancetype)viewControllerForNewContact:(CNContact *)c { return [[self alloc] initApxKind:ApxCardNew contact:c]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
  _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleGrouped];
  _table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _table.dataSource = self;
  _table.delegate = self;
  _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
  [self.view addSubview:_table];
  if (_kind == ApxCardNew) [self _apxEdit:_contact adding:YES];
  else [self _apxShow];
}

// ---- The card ----
- (UIBarButtonItem *)_apxButton:(UIBarButtonSystemItem)item action:(SEL)action {
  return [[UIBarButtonItem alloc] initWithBarButtonSystemItem:item target:self action:action];
}
static ApxCardRow *thing(NSString *text, void (^press)(void)) {
  ApxCardRow *r = [ApxCardRow new];
  r->_text = text;
  r->_press = press;
  return r;
}
static NSURL *actionOf(CNContactProperty *p) {  // what a press on it does, unless the delegate minds
  NSString *value = ApxContactText(p.value);
  NSCharacterSet *fine = [NSCharacterSet characterSetWithCharactersInString:@"0123456789+*#,;"];
  if ([p.key isEqual:CNContactPhoneNumbersKey]) {
    NSString *digits = [[value componentsSeparatedByCharactersInSet:fine.invertedSet] componentsJoinedByString:@""];
    return digits.length ? [NSURL URLWithString:[@"tel:" stringByAppendingString:[digits stringByReplacingOccurrencesOfString:@"#" withString:@"%23"]]] : nil;
  }
  if ([p.key isEqual:CNContactEmailAddressesKey])
    return [NSURL URLWithString:[@"mailto:" stringByAppendingString:[value stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet] ?: @""]];
  if ([p.key isEqual:CNContactUrlAddressesKey]) return [NSURL URLWithString:[value containsString:@":"] ? value : [@"http://" stringByAppendingString:value]];
  if ([p.key isEqual:CNContactPostalAddressesKey]) {
    NSURLComponents *maps = [NSURLComponents componentsWithString:@"http://maps.apple.com/"];
    maps.queryItems = @[ [NSURLQueryItem queryItemWithName:@"address" value:value] ];
    return maps.URL;
  }
  return nil;
}
static void go(NSURL *url) {
  if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}
- (void)_apxShow {
  _fields = nil;
  _edited = nil;
  self.navigationItem.title = nil;
  self.navigationItem.leftBarButtonItem = nil;
  self.navigationItem.rightBarButtonItem =
      _kind == ApxCardKnown && _allowsEditing ? [self _apxButton:UIBarButtonSystemItemEdit action:@selector(_apxEditShown)] : nil;
  NSMutableArray *rows = [NSMutableArray array];
  for (CNContactProperty *p in ApxContactProperties(_contact, _displayedPropertyKeys)) {
    ApxCardRow *r = [ApxCardRow new];
    r->_property = p;
    r->_text = ApxContactText(p.value);
    r->_detail = p.label.length ? [CNLabeledValue localizedStringForLabel:p.label] : [CNContact localizedStringForKey:p.key];
    [rows addObject:r];
  }
  __weak CNContactViewController *weak = self;
  if (_allowsActions) {
    NSString *phone = _contact.phoneNumbers.firstObject.value.stringValue;
    CNContactProperty *number = phone ? ApxContactProperties(_contact, @[ CNContactPhoneNumbersKey ]).firstObject : nil;
    NSString *digits = number ? [actionOf(number).absoluteString substringFromIndex:4] : nil;
    if (digits.length) [rows addObject:thing(@"Send Message", ^{ go([NSURL URLWithString:[@"sms:" stringByAppendingString:digits]]); })];
  }
  if (_kind == ApxCardUnknown && _contactStore) {  // as documented: not without a store
    [rows addObject:thing(@"Create New Contact", ^{ [weak _apxEditNew]; })];
    [rows addObject:thing(@"Add to Existing Contact", ^{ [weak _apxPick]; })];
  }
  _rows = rows;
  _table.tableHeaderView = [self _apxHeader];
  [_table reloadData];
}
- (UIView *)_apxHeader {
  double width = _table.bounds.size.width, y = 16;
  UIView *all = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 0)];
  NSData *picture = _contact.thumbnailImageData ?: _contact.imageData;
  UIImage *image = picture ? [UIImage imageWithData:picture] : nil;
  if (image) {
    UIImageView *view = [[UIImageView alloc] initWithImage:image];
    view.frame = CGRectMake(width / 2 - 40, y, 80, 80);
    view.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    view.contentMode = UIViewContentModeScaleAspectFill;
    view.layer.cornerRadius = 40;
    view.clipsToBounds = YES;
    [all addSubview:view];
    y += 88;
  }
  NSString *name = ApxContactName(_contact, _alternateName);
  NSString *work = [name isEqual:_contact.organizationName] ? nil : _contact.organizationName;
  NSArray *texts = @[ name, _contact.jobTitle ?: @"", work ?: @"", _message ?: @"" ];
  for (NSUInteger i = 0; i < texts.count; i++) {
    if (![texts[i] length]) continue;
    UILabel *label = [UILabel new];
    label.text = texts[i];
    label.font = i ? [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline] : [UIFont preferredFontForTextStyle:UIFontTextStyleTitle1];
    label.textColor = i ? UIColor.secondaryLabelColor : UIColor.labelColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    double height = ceil([label sizeThatFits:CGSizeMake(width - 32, 1e4)].height);
    label.frame = CGRectMake(16, y, width - 32, height);
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [all addSubview:label];
    y += height + 4;
  }
  all.frame = CGRectMake(0, 0, width, y + 8);
  return all;
}
- (void)highlightPropertyWithKey:(NSString *)key identifier:(NSString *)identifier {
  _litKey = [key copy];
  _litIdentifier = [identifier copy];
  [_table reloadData];
}
- (BOOL)_apxLit:(CNContactProperty *)p {
  return p && [p.key isEqual:_litKey] && (!p.identifier || [p.identifier isEqual:_litIdentifier]);  // the identifier is only for one of several
}

// ---- The form ----
- (void)_apxEditShown { [self _apxEdit:_contact adding:NO]; }
- (void)_apxEditNew { [self _apxEdit:_contact adding:YES]; }
- (void)_apxPick {
  CNContactPickerViewController *picker = [CNContactPickerViewController new];
  picker.delegate = self;
  [self presentViewController:picker animated:YES completion:nil];
}
- (void)contactPicker:(CNContactPickerViewController *)picker didSelectContact:(CNContact *)known {
  CNMutableContact *both = [known mutableCopy];  // what is there stays; numbers and addresses that are not are added
  for (NSString *key in @[ CNContactPhoneNumbersKey, CNContactEmailAddressesKey, CNContactPostalAddressesKey, CNContactUrlAddressesKey ]) {
    NSMutableArray *all = [[both valueForKey:key] mutableCopy];
    NSArray *there = [all valueForKey:@"value"];
    for (CNLabeledValue *v in [_contact valueForKey:key]) if (![there containsObject:v.value]) [all addObject:v];
    [both setValue:all forKey:key];
  }
  for (NSString *key in @[ CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey, CNContactNoteKey ])
    if (![[both valueForKey:key] length]) [both setValue:[_contact valueForKey:key] forKey:key];
  [self _apxEdit:both adding:NO];
  _adding = YES;
}
- (void)_apxEdit:(CNContact *)contact adding:(BOOL)adding {
  _adding = adding;
  _edited = [contact copy];
  self.navigationItem.title = adding ? @"New Contact" : nil;
  self.navigationItem.leftBarButtonItem = [self _apxButton:UIBarButtonSystemItemCancel action:@selector(_apxCancel)];
  self.navigationItem.rightBarButtonItem = [self _apxButton:UIBarButtonSystemItemDone action:@selector(_apxSave)];
  NSMutableArray *fields = [NSMutableArray array];
  void (^add)(NSString *, CNLabeledValue *, NSString *, NSString *, UIKeyboardType) =
      ^(NSString *key, CNLabeledValue *value, NSString *hint, NSString *text, UIKeyboardType keys) {
        ApxCardField *f = [ApxCardField new];
        f->_key = key;
        f->_value = value;
        f->_text = [UITextField new];
        f->_text.placeholder = hint;
        f->_text.text = text;
        f->_text.keyboardType = keys;
        f->_text.clearButtonMode = UITextFieldViewModeWhileEditing;
        f->_text.autocorrectionType = UITextAutocorrectionTypeNo;
        f->_text.autocapitalizationType = keys == UIKeyboardTypeDefault ? UITextAutocapitalizationTypeWords : UITextAutocapitalizationTypeNone;
        [fields addObject:f];
      };
  add(CNContactGivenNameKey, nil, @"First name", contact.givenName, UIKeyboardTypeDefault);
  add(CNContactFamilyNameKey, nil, @"Last name", contact.familyName, UIKeyboardTypeDefault);
  add(CNContactOrganizationNameKey, nil, @"Company", contact.organizationName, UIKeyboardTypeDefault);
  for (CNLabeledValue<CNPhoneNumber *> *v in contact.phoneNumbers) add(CNContactPhoneNumbersKey, v, @"Phone", v.value.stringValue, UIKeyboardTypePhonePad);
  add(CNContactPhoneNumbersKey, nil, @"Add phone", nil, UIKeyboardTypePhonePad);
  for (CNLabeledValue<NSString *> *v in contact.emailAddresses) add(CNContactEmailAddressesKey, v, @"Email", v.value, UIKeyboardTypeEmailAddress);
  add(CNContactEmailAddressesKey, nil, @"Add email", nil, UIKeyboardTypeEmailAddress);
  for (CNLabeledValue<NSString *> *v in contact.urlAddresses) add(CNContactUrlAddressesKey, v, @"URL", v.value, UIKeyboardTypeURL);
  add(CNContactUrlAddressesKey, nil, @"Add URL", nil, UIKeyboardTypeURL);
  add(CNContactNoteKey, nil, @"Notes", contact.note, UIKeyboardTypeDefault);
  _fields = fields;
  _table.tableHeaderView = nil;
  [_table reloadData];
}
- (void)_apxTell:(CNContact *)contact {
  id<CNContactViewControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(contactViewController:didCompleteWithContact:)]) [d contactViewController:self didCompleteWithContact:contact];
}
- (void)_apxCancel {
  [self.view endEditing:YES];
  if (_kind == ApxCardNew) [self _apxTell:nil];  // it is up to the delegate to dismiss it
  else [self _apxShow];
}
- (CNMutableContact *)_apxFilled {
  CNMutableContact *c = [_edited mutableCopy];
  NSMutableDictionary<NSString *, NSMutableArray *> *several = [NSMutableDictionary dictionary];
  for (ApxCardField *f in _fields) {
    NSString *text = [f->_text.text ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    BOOL phone = [f->_key isEqual:CNContactPhoneNumbersKey];
    if (![[_edited valueForKey:f->_key] isKindOfClass:[NSArray class]]) {
      [c setValue:text forKey:f->_key];
      continue;
    }
    NSMutableArray *all = several[f->_key] ?: (several[f->_key] = [NSMutableArray array]);
    if (!text.length) continue;  // an emptied line removes its value
    if (f->_value && [text isEqual:ApxContactText(f->_value.value)]) [all addObject:f->_value];
    else [all addObject:[CNLabeledValue labeledValueWithLabel:f->_value ? f->_value.label : phone ? CNLabelPhoneNumberMobile : CNLabelHome
                                                        value:phone ? [CNPhoneNumber phoneNumberWithStringValue:text] : text]];
  }
  for (NSString *key in several) [c setValue:several[key] forKey:key];
  return c;
}
- (void)_apxSave {
  [self.view endEditing:YES];
  CNMutableContact *c = [self _apxFilled];
  CNContactStore *store = _contactStore ?: [CNContactStore new];  // UNDOCUMENTED: a new contact is saved without one too
  BOOL there = [store unifiedContactWithIdentifier:c.identifier keysToFetch:@[ CNContactGivenNameKey ] error:NULL] != nil;
  CNSaveRequest *request = [CNSaveRequest new];
  if (there) [request updateContact:c];
  else [request addContact:c toContainerWithIdentifier:_parentContainer.identifier];
  if (!there && _parentGroup) [request addMember:c toGroup:_parentGroup];
  NSError *error = nil;
  if (![store executeSaveRequest:request error:&error]) {
    ApxSystemAlert(@"Cannot Save Contact", error.localizedDescription ?: @"", @[ @"OK" ], ^(NSInteger i) {});
    return;  // the form stays, with what was typed
  }
  BOOL added = _adding;
  _contact = [c copy];
  _kind = ApxCardKnown;
  _adding = NO;
  [self _apxShow];
  // UNDOCUMENTED: that the delegate hears nothing of a contact which was only changed. The page speaks of one that is added.
  if (added) [self _apxTell:_contact];
}

// ---- The table ----
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)(_fields ? _fields.count : _rows.count); }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  if (_fields) {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UITextField *text = _fields[(NSUInteger)path.row]->_text;
    text.frame = CGRectInset(cell.contentView.bounds, 16, 0);
    text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [cell.contentView addSubview:text];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
  }
  ApxCardRow *r = _rows[(NSUInteger)path.row];
  UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:r->_property ? UITableViewCellStyleSubtitle : UITableViewCellStyleDefault reuseIdentifier:nil];
  cell.textLabel.text = r->_text;
  cell.detailTextLabel.text = r->_detail;
  cell.textLabel.textColor = r->_press ? self.view.tintColor : [self _apxLit:r->_property] ? UIColor.systemRedColor : UIColor.labelColor;
  return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
  [table deselectRowAtIndexPath:path animated:NO];
  if (_fields) {
    [_fields[(NSUInteger)path.row]->_text becomeFirstResponder];
    return;
  }
  ApxCardRow *r = _rows[(NSUInteger)path.row];
  if (r->_press) {
    r->_press();
    return;
  }
  id<CNContactViewControllerDelegate> d = _delegate;
  SEL asks = @selector(contactViewController:shouldPerformDefaultActionForContactProperty:);
  if (![d respondsToSelector:asks] || [d contactViewController:self shouldPerformDefaultActionForContactProperty:r->_property]) go(actionOf(r->_property));
}
@end
