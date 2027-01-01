// The list of the app's contacts, and the card of one of them.
#import <ContactsUI/ContactsUI.h>
#import "Contacts_Private.h"

@interface CNContactProperty ()
- (instancetype)_apxInitWith:(CNContact *)contact key:(NSString *)key value:(id)value __attribute__((objc_method_family(init)));
@end
@implementation CNContactProperty
- (instancetype)_apxInitWith:(CNContact *)contact key:(NSString *)key value:(id)value {
  if ((self = [super init])) {
    CNLabeledValue *labeled = [value isKindOfClass:[CNLabeledValue class]] ? value : nil;
    _contact = contact;
    _key = key;
    _value = labeled ? labeled.value : value;
    _identifier = labeled.identifier;
    _label = labeled.label;
  }
  return self;
}
@end

NSString *ApxContactName(CNContact *c, NSString *otherwise) {
  return [CNContactFormatter stringFromContact:c style:CNContactFormatterStyleFullName] ?: c.nickname.length ? c.nickname : otherwise.length ? otherwise : @"No Name";
}
NSArray<CNContactProperty *> *ApxContactProperties(CNContact *c, NSArray<NSString *> *wanted) {
  NSMutableArray *properties = [NSMutableArray array];
  NSArray *usual = @[ CNContactPhoneNumbersKey, CNContactEmailAddressesKey, CNContactPostalAddressesKey,
                      CNContactUrlAddressesKey, CNContactBirthdayKey, CNContactNoteKey ];
  for (NSString *key in wanted ?: usual) {
    if (![ApxContactKeys(@[ key ]) containsObject:key] || ![c respondsToSelector:NSSelectorFromString(key)]) continue;
    id value = [c valueForKey:key];
    for (id one in [value isKindOfClass:[NSArray class]] ? value : value ? @[ value ] : @[])
      if (![one isEqual:@""]) [properties addObject:[[CNContactProperty alloc] _apxInitWith:c key:key value:one]];
  }
  return properties;
}
NSString *ApxContactText(id value) {
  if ([value isKindOfClass:[CNPhoneNumber class]]) return [value stringValue];
  if ([value isKindOfClass:[CNPostalAddress class]]) {
    CNPostalAddress *a = value;
    NSMutableArray *lines = [@[ a.street, a.postalCode, a.city, a.state, a.country ] mutableCopy];
    [lines removeObject:@""];
    return [lines componentsJoinedByString:@", "];
  }
  if ([value isKindOfClass:[NSDateComponents class]]) {
    NSDate *date = [[NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian] dateFromComponents:value];
    NSDateFormatter *f = [NSDateFormatter new];  // a birthday may have no year
    [f setLocalizedDateFormatFromTemplate:[value year] == NSDateComponentUndefined ? @"MMMMd" : @"yMMMMd"];
    return date ? [f stringFromDate:date] : @"";
  }
  return [value description];
}

@interface CNContactPickerViewController () <UITableViewDataSource, UITableViewDelegate>
@end
@implementation CNContactPickerViewController {
  UITableView *_table;
  UINavigationItem *_bar;
  NSArray<CNContact *> *_all;
  CNContact *_shown;                         // whose card is there, nil for the list
  NSArray<CNContactProperty *> *_properties;  // of the card
  NSMutableSet<NSString *> *_chosen;         // identifiers, if several can be chosen
}
- (BOOL)_apxSeveral { return [_delegate respondsToSelector:@selector(contactPicker:didSelectContacts:)]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  _chosen = [NSMutableSet set];
  _all = [ApxContactsAll() sortedArrayWithOptions:NSSortStable
                                  usingComparator:[CNContact comparatorForNameSortOrder:CNContactSortOrderUserDefault]];
  if (_all.count) {
    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.dataSource = self;
    _table.delegate = self;
  }
  __weak CNContactPickerViewController *weak = self;
  _bar = ApxPlaceholder(self, @"Contacts", @"Cancel", _table, @"No Contacts", ^{ [weak _apxLeft]; });
  if (_all.count && [self _apxSeveral])
    _bar.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self
                                                                            action:@selector(_apxDone)];
}
- (void)_apxLeft {
  if (_shown) {  // back to the list
    _shown = nil;
    _bar.title = @"Contacts";
    _bar.leftBarButtonItem.title = @"Cancel";
    [_table reloadData];
    return;
  }
  id<CNContactPickerDelegate> d = _delegate;
  ApxDismiss(self);
  if ([d respondsToSelector:@selector(contactPickerDidCancel:)]) [d contactPickerDidCancel:self];
}
- (void)_apxDone {
  NSMutableArray *chosen = [NSMutableArray array];
  for (CNContact *c in _all) if ([_chosen containsObject:c.identifier]) [chosen addObject:c];
  id<CNContactPickerDelegate> d = _delegate;
  ApxDismiss(self);
  [d contactPicker:self didSelectContacts:chosen];
}
- (void)_apxShow:(CNContact *)c {
  _shown = c;
  _properties = ApxContactProperties(c, _displayedPropertyKeys);
  _bar.title = ApxContactName(c, nil);
  _bar.leftBarButtonItem.title = @"Contacts";
  [_table reloadData];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
  return (NSInteger)(_shown ? _properties.count : _all.count);
}
- (BOOL)_apxCan:(CNContact *)c { return !_predicateForEnablingContact || [_predicateForEnablingContact evaluateWithObject:c]; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:_shown ? @"property" : @"contact"]
      ?: [[UITableViewCell alloc] initWithStyle:_shown ? UITableViewCellStyleSubtitle : UITableViewCellStyleDefault
                                reuseIdentifier:_shown ? @"property" : @"contact"];
  if (_shown) {
    CNContactProperty *p = _properties[(NSUInteger)path.row];
    cell.textLabel.text = ApxContactText(p.value);
    cell.detailTextLabel.text = p.label.length ? [CNLabeledValue localizedStringForLabel:p.label]
                                               : [CNContact localizedStringForKey:p.key];
    return cell;
  }
  CNContact *c = _all[(NSUInteger)path.row];
  cell.textLabel.text = ApxContactName(c, nil);
  cell.textLabel.enabled = [self _apxCan:c];
  cell.accessoryType = [_chosen containsObject:c.identifier] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
  return cell;
}
- (NSIndexPath *)tableView:(UITableView *)table willSelectRowAtIndexPath:(NSIndexPath *)path {
  return _shown || [self _apxCan:_all[(NSUInteger)path.row]] ? path : nil;
}
// As documented a contact is handed over if the predicate says so, and otherwise its card is shown. UNDOCUMENTED: that
// without a predicate the card is only for a delegate that wants a property and no contact.
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
  [table deselectRowAtIndexPath:path animated:NO];
  id<CNContactPickerDelegate> d = _delegate;
  if (_shown) {
    CNContactProperty *p = _properties[(NSUInteger)path.row];
    if (_predicateForSelectionOfProperty && ![_predicateForSelectionOfProperty evaluateWithObject:p]) return;
    if ([d respondsToSelector:@selector(contactPicker:didSelectContactProperty:)]) {
      ApxDismiss(self);
      [d contactPicker:self didSelectContactProperty:p];
    } else if ([d respondsToSelector:@selector(contactPicker:didSelectContactProperties:)]) {
      ApxDismiss(self);
      [d contactPicker:self didSelectContactProperties:@[ p ]];
    }
    return;
  }
  CNContact *c = _all[(NSUInteger)path.row];
  if ([self _apxSeveral]) {
    if ([_chosen containsObject:c.identifier]) [_chosen removeObject:c.identifier];
    else [_chosen addObject:c.identifier];
    [table reloadData];
  } else if ([d respondsToSelector:@selector(contactPicker:didSelectContact:)] &&
             (!_predicateForSelectionOfContact || [_predicateForSelectionOfContact evaluateWithObject:c])) {
    ApxDismiss(self);
    [d contactPicker:self didSelectContact:c];
  } else [self _apxShow:c];
}
@end
