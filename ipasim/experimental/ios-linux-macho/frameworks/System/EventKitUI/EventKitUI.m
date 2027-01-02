// The pages of an event and the chooser of calendars, on EventKit's own store. They look simple; what they save is what an app reads.
#import <EventKitUI/EventKitUI.h>

NSBundle *EventKitUIBundle(void) { return [NSBundle bundleForClass:EKCalendarChooser.class]; }

static UIImage *dot(EKCalendar *c) {
  UIImage *i = [UIImage systemImageNamed:@"circle.fill"];
  return [i imageWithTintColor:c.color ?: UIColor.systemBlueColor renderingMode:UIImageRenderingModeAlwaysOriginal];
}
static NSString *when(EKEvent *e) {
  NSDateIntervalFormatter *f = [NSDateIntervalFormatter new];
  f.dateStyle = NSDateIntervalFormatterFullStyle;
  f.timeStyle = e.allDay ? NSDateIntervalFormatterNoStyle : NSDateIntervalFormatterShortStyle;
  return e.startDate && e.endDate ? [f stringFromDate:e.startDate toDate:e.endDate] : @"";
}
static NSString *const kRepeats[] = {@"Never", @"Every Day", @"Every Week", @"Every 2 Weeks", @"Every Month", @"Every Year"};
static NSInteger repeats(EKEvent *e) {  // which of these; -1: a rule that is none of them
  EKRecurrenceRule *r = e.recurrenceRules.firstObject;
  if (!r) return 0;
  if (r.daysOfTheWeek || r.daysOfTheMonth || r.monthsOfTheYear || r.weeksOfTheYear || r.daysOfTheYear || r.recurrenceEnd) return -1;
  if (r.frequency == EKRecurrenceFrequencyWeekly) return r.interval == 1 ? 2 : r.interval == 2 ? 3 : -1;
  return r.interval > 1 ? -1 : r.frequency == EKRecurrenceFrequencyDaily ? 1 : r.frequency == EKRecurrenceFrequencyMonthly ? 4 : 5;
}
static EKRecurrenceRule *ruleOf(NSInteger choice) {
  if (choice <= 0) return nil;
  static const EKRecurrenceFrequency f[] = {0, EKRecurrenceFrequencyDaily, EKRecurrenceFrequencyWeekly, EKRecurrenceFrequencyWeekly, EKRecurrenceFrequencyMonthly, EKRecurrenceFrequencyYearly};
  return [[EKRecurrenceRule alloc] initRecurrenceWithFrequency:f[choice] interval:choice == 3 ? 2 : 1 end:nil];
}
static const int kAlerts[] = {-1, 0, 5, 10, 15, 30, 60, 120, 1440, 2880};  // minutes before; -1: none
static NSString *alertName(int minutes) {
  if (minutes < 0) return @"None";
  if (!minutes) return @"At time of event";
  if (minutes < 60) return [NSString stringWithFormat:@"%d minutes before", minutes];
  int n = minutes < 1440 ? minutes / 60 : minutes / 1440;
  return [NSString stringWithFormat:@"%d %@%@ before", n, minutes < 1440 ? @"hour" : @"day", n == 1 ? @"" : @"s"];
}

// ---- A table whose rows are made at once ----
@interface ApxEventForm : UITableViewController {
 @public
  NSArray<NSArray<UITableViewCell *> *> *_rows;
  NSMapTable<UITableViewCell *, dispatch_block_t> *_taps;
}
@end
@implementation ApxEventForm
- (instancetype)init {
  if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) _taps = [NSMapTable strongToStrongObjectsMapTable];
  return self;
}
- (UITableViewCell *)row:(NSString *)title with:(UIView *)accessory tap:(dispatch_block_t)tap {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
  c.textLabel.text = title;
  c.accessoryView = accessory;
  c.selectionStyle = tap ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
  if (tap) [_taps setObject:[tap copy] forKey:c];
  return c;
}
- (UITableViewCell *)field:(UIView *)field height:(CGFloat)height {
  UITableViewCell *c = [self row:nil with:nil tap:nil];
  field.translatesAutoresizingMaskIntoConstraints = NO;
  [c.contentView addSubview:field];
  [NSLayoutConstraint activateConstraints:@[
    [field.leadingAnchor constraintEqualToAnchor:c.contentView.leadingAnchor constant:16], [field.trailingAnchor constraintEqualToAnchor:c.contentView.trailingAnchor constant:-16],
    [field.topAnchor constraintEqualToAnchor:c.contentView.topAnchor], [field.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor],
    [field.heightAnchor constraintEqualToConstant:height]]];
  return c;
}
// A row whose value is chosen from a menu.
- (UITableViewCell *)menu:(NSString *)title names:(NSArray<NSString *> *)names chosen:(NSInteger)chosen otherwise:(NSString *)other then:(void (^)(NSInteger))then {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  __weak UIButton *weak = b;
  NSMutableArray *actions = [NSMutableArray array];
  for (NSUInteger i = 0; i < names.count; i++)
    [actions addObject:[UIAction actionWithTitle:names[i] image:nil identifier:nil handler:^(UIAction *a) {
      [weak setTitle:names[i] forState:UIControlStateNormal];
      [weak sizeToFit];
      then((NSInteger)i);
    }]];
  [b setTitle:chosen < 0 ? other : names[(NSUInteger)chosen] forState:UIControlStateNormal];
  b.menu = [UIMenu menuWithTitle:@"" children:actions];
  b.showsMenuAsPrimaryAction = YES;
  [b sizeToFit];
  b.accessibilityIdentifier = title;
  return [self row:title with:b tap:nil];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return (NSInteger)_rows.count; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)_rows[(NSUInteger)s].count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p { return _rows[(NSUInteger)p.section][(NSUInteger)p.row]; }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
  [t deselectRowAtIndexPath:p animated:YES];
  dispatch_block_t tap = [_taps objectForKey:_rows[(NSUInteger)p.section][(NSUInteger)p.row]];
  if (tap) tap();
}
@end

// ---- The editor ----
@interface EKEventEditViewController ()
- (void)_apxEnd:(EKEventEditViewAction)action;
- (EKCalendar *)_apxCalendar;
@end
@interface ApxEventEditor : ApxEventForm <UITextFieldDelegate, UIAdaptivePresentationControllerDelegate>
@property(weak, nonatomic) EKEventEditViewController *owner;
@property(nonatomic) EKEvent *event;
@end
@implementation ApxEventEditor {
  UITextField *_title, *_place, *_url;
  UITextView *_notes;
  UISwitch *_allDay;
  UIDatePicker *_from, *_to;
  NSArray<EKCalendar *> *_calendars;
  EKCalendar *_calendar;
  NSInteger _repeat, _alert;
  BOOL _isNew;
}
- (UITextField *)text:(NSString *)value hint:(NSString *)hint {
  UITextField *f = [UITextField new];
  f.text = value;
  f.placeholder = hint;
  f.clearButtonMode = UITextFieldViewModeWhileEditing;
  f.returnKeyType = UIReturnKeyDone;
  f.delegate = self;
  return f;
}
- (BOOL)textFieldShouldReturn:(UITextField *)f { return [f resignFirstResponder]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  EKEvent *e = _event;
  _isNew = e.isNew;
  self.title = _isNew ? @"New Event" : @"Edit Event";
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:_isNew ? @"Add" : @"Done" style:UIBarButtonItemStyleDone target:self action:@selector(_apxDone)];
  if (!e.startDate) {  // the next full hour, as long as one
    NSCalendar *c = NSCalendar.currentCalendar;
    e.startDate = [c dateBySettingHour:[c component:NSCalendarUnitHour fromDate:NSDate.date] minute:0 second:0 ofDate:NSDate.date options:0];
    e.startDate = [e.startDate dateByAddingTimeInterval:3600];
  }
  if (!e.endDate || [e.endDate compare:e.startDate] == NSOrderedAscending) e.endDate = [e.startDate dateByAddingTimeInterval:3600];
  _title = [self text:e.title hint:@"Title"];
  _place = [self text:e.location hint:@"Location or Video Call"];
  _url = [self text:e.URL.absoluteString hint:@"URL"];
  _url.keyboardType = UIKeyboardTypeURL;
  _url.autocapitalizationType = UITextAutocapitalizationTypeNone;
  _notes = [UITextView new];
  _notes.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
  _notes.text = e.notes;
  _notes.accessibilityLabel = @"Notes";
  _notes.backgroundColor = UIColor.clearColor;
  _allDay = [UISwitch new];
  _allDay.on = e.allDay;
  _allDay.accessibilityLabel = @"All-day";
  [_allDay addTarget:self action:@selector(modes) forControlEvents:UIControlEventValueChanged];
  _from = [UIDatePicker new], _to = [UIDatePicker new];
  _from.preferredDatePickerStyle = _to.preferredDatePickerStyle = UIDatePickerStyleCompact;
  _from.date = e.startDate, _to.date = e.endDate;
  _from.accessibilityIdentifier = @"Starts", _to.accessibilityIdentifier = @"Ends";
  [_from addTarget:self action:@selector(moved) forControlEvents:UIControlEventValueChanged];
  [self modes];

  EKEventStore *store = _owner.eventStore;
  NSMutableArray *names = [NSMutableArray array], *alerts = [NSMutableArray array];
  _calendars = [store calendarsForEntityType:EKEntityTypeEvent];
  _calendar = e.calendar ?: [_owner _apxCalendar];
  for (EKCalendar *c in _calendars) [names addObject:c.title ?: @""];
  _repeat = repeats(e);
  _alert = 0;
  for (NSUInteger i = 0; i < sizeof kAlerts / sizeof *kAlerts; i++) {
    [alerts addObject:alertName(kAlerts[i])];
    if (e.alarms.count && !e.alarms[0].absoluteDate && kAlerts[i] >= 0 && e.alarms[0].relativeOffset == -60.0 * kAlerts[i]) _alert = (NSInteger)i;
  }
  if (e.alarms.count && !_alert) _alert = -1;
  NSUInteger own = _calendar ? [_calendars indexOfObject:_calendar] : NSNotFound;
  __weak ApxEventEditor *weak = self;
  UITableViewCell *remove = [self row:@"Delete Event" with:nil tap:^{ [weak remove]; }];
  remove.textLabel.textColor = UIColor.systemRedColor;
  remove.textLabel.textAlignment = NSTextAlignmentCenter;
  NSArray *rows = @[
    @[[self field:_title height:44], [self field:_place height:44]],
    @[[self row:@"All-day" with:_allDay tap:nil], [self row:@"Starts" with:_from tap:nil], [self row:@"Ends" with:_to tap:nil],
      [self menu:@"Repeat" names:[NSArray arrayWithObjects:kRepeats count:6] chosen:_repeat otherwise:@"Custom" then:^(NSInteger i) { ApxEventEditor *me = weak; if (me) me->_repeat = i; }]],
    @[[self menu:@"Calendar" names:names chosen:own == NSNotFound ? -1 : (NSInteger)own otherwise:_calendar.title ?: @"None" then:^(NSInteger i) { ApxEventEditor *me = weak; if (me) me->_calendar = me->_calendars[(NSUInteger)i]; }]],
    @[[self menu:@"Alert" names:alerts chosen:_alert otherwise:@"Custom" then:^(NSInteger i) { ApxEventEditor *me = weak; if (me) me->_alert = i; }]],
    @[[self field:_url height:44], [self field:_notes height:120]]];
  _rows = _isNew ? rows : [rows arrayByAddingObject:@[remove]];
}
- (void)modes { _from.datePickerMode = _to.datePickerMode = _allDay.on ? UIDatePickerModeDate : UIDatePickerModeDateAndTime; }
- (void)moved {  // the end goes along
  NSTimeInterval length = MAX(0, [_event.endDate timeIntervalSinceDate:_event.startDate]);
  if ([_to.date compare:_from.date] == NSOrderedAscending) _to.date = [_from.date dateByAddingTimeInterval:length];
}
- (void)cancel { [_owner cancelEditing]; }
- (void)refused:(NSError *)error {
  UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Cannot Save Event" message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
  [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
  [self presentViewController:a animated:YES completion:nil];
}
// Of an event that repeats: this one, or all that follow too.
- (void)ask:(NSString *)message save:(BOOL)save then:(void (^)(EKSpan))then {
  if (_isNew || !_event.hasRecurrenceRules) return then(EKSpanThisEvent);
  UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:message preferredStyle:UIAlertControllerStyleActionSheet];
  UIAlertActionStyle style = save ? UIAlertActionStyleDefault : UIAlertActionStyleDestructive;
  [a addAction:[UIAlertAction actionWithTitle:save ? @"Save for This Event Only" : @"Delete This Event Only" style:style handler:^(UIAlertAction *_) { then(EKSpanThisEvent); }]];
  [a addAction:[UIAlertAction actionWithTitle:save ? @"Save for Future Events" : @"Delete All Future Events" style:style handler:^(UIAlertAction *_) { then(EKSpanFutureEvents); }]];
  [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:a animated:YES completion:nil];
}
- (void)_apxDone {
  if ([_to.date compare:_from.date] == NSOrderedAscending)
    return [self refused:[NSError errorWithDomain:EKErrorDomain code:EKErrorDatesInverted userInfo:@{NSLocalizedDescriptionKey : @"The start date must be before the end date."}]];
  [self ask:@"This is a repeating event." save:YES then:^(EKSpan span) { [self save:span]; }];
}
- (void)save:(EKSpan)span {
  EKEvent *e = _event;
  e.title = _title.text.length ? _title.text : @"New Event";
  if (![_place.text ?: @"" isEqual:e.location ?: @""]) e.location = _place.text.length ? _place.text : nil;
  e.notes = _notes.text.length ? _notes.text : nil;
  e.URL = _url.text.length ? [NSURL URLWithString:_url.text] : nil;
  e.allDay = _allDay.on;
  e.startDate = _from.date;
  e.endDate = _to.date;
  e.calendar = _calendar;
  if (_repeat >= 0 && _repeat != repeats(e)) e.recurrenceRules = _repeat ? @[ruleOf(_repeat)] : nil;
  if (_alert >= 0) e.alarms = _alert ? @[[EKAlarm alarmWithRelativeOffset:-60.0 * kAlerts[_alert]]] : nil;
  NSError *error;
  if ([_owner.eventStore saveEvent:e span:span error:&error]) [_owner _apxEnd:EKEventEditViewActionSaved];
  else [self refused:error];
}
- (void)remove {
  void (^go)(EKSpan) = ^(EKSpan span) {
    NSError *error;
    if ([self->_owner.eventStore removeEvent:self->_event span:span error:&error]) [self->_owner _apxEnd:EKEventEditViewActionDeleted];
    else [self refused:error];
  };
  if (_event.hasRecurrenceRules) return [self ask:@"This is a repeating event." save:NO then:go];
  UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:@"Are you sure you want to delete this event?" preferredStyle:UIAlertControllerStyleActionSheet];
  [a addAction:[UIAlertAction actionWithTitle:@"Delete Event" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *_) { go(EKSpanThisEvent); }]];
  [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:a animated:YES completion:nil];
}
@end
@implementation EKEventEditViewController {
  ApxEventEditor *_editor;
  BOOL _over;
}
// The page is made when it is shown: the app sets the store and the event before.
- (void)viewDidLoad {
  [super viewDidLoad];
  if (!_eventStore) _eventStore = [EKEventStore new];
  if (!_event) _event = [EKEvent eventWithEventStore:_eventStore];
  _editor = [ApxEventEditor new];
  _editor.owner = self;
  _editor.event = _event;
  self.viewControllers = @[_editor];
}
- (EKCalendar *)_apxCalendar {
  id<EKEventEditViewDelegate> d = _editViewDelegate;
  EKCalendar *c = [d respondsToSelector:@selector(eventEditViewControllerDefaultCalendarForNewEvents:)] ? [d eventEditViewControllerDefaultCalendarForNewEvents:self] : nil;
  return c ?: _eventStore.defaultCalendarForNewEvents;
}
// As documented, the delegate dismisses the page.
- (void)_apxEnd:(EKEventEditViewAction)action {
  if (_over) return;
  _over = YES;
  [self.view endEditing:YES];
  [_editViewDelegate eventEditViewController:self didCompleteWithAction:action];
}
- (void)cancelEditing {
  if (!_event.isNew) [_event rollback];
  [self _apxEnd:EKEventEditViewActionCanceled];
}
- (void)viewDidDisappear:(BOOL)animated {  // dragged away
  [super viewDidDisappear:animated];
  if (self.beingDismissed) [self _apxEnd:EKEventEditViewActionCanceled];
}
@end

// ---- To look at ----
@interface EKEventViewController () <EKEventEditViewDelegate>
@end
@implementation EKEventViewController {
  ApxEventForm *_form;
  EKEventStore *_store;  // of the editor
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Event Details";
  self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
  _form = [ApxEventForm new];
  [self addChildViewController:_form];
  _form.view.frame = self.view.bounds;
  _form.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:_form.view];
  [_form didMoveToParentViewController:self];
  if (_allowsEditing) self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemEdit target:self action:@selector(_apxEdit)];
  [self show];
}
- (void)setEvent:(EKEvent *)event {
  _event = event;
  if (_form) [self show];
}
- (void)show {
  EKEvent *e = _event;
  UITableViewCell *head = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
  head.textLabel.text = e.title;
  head.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
  head.textLabel.numberOfLines = head.detailTextLabel.numberOfLines = 0;
  NSMutableArray *lines = [NSMutableArray array];
  if (e.location.length) [lines addObject:e.location];
  [lines addObject:when(e)];
  if (e.hasRecurrenceRules) [lines addObject:[@"Repeats " stringByAppendingString:repeats(e) > 0 ? kRepeats[repeats(e)].lowercaseString : @"by a rule of its own"]];
  head.detailTextLabel.text = [lines componentsJoinedByString:@"\n"];
  head.selectionStyle = UITableViewCellSelectionStyleNone;
  UITableViewCell *calendar = [_form row:@"Calendar" with:nil tap:nil];
  calendar.detailTextLabel.text = e.calendar.title;
  calendar.imageView.image = dot(e.calendar);
  NSMutableArray *second = [NSMutableArray arrayWithObject:calendar];
  if (e.alarms.count) {
    UITableViewCell *alert = [_form row:@"Alert" with:nil tap:nil];
    alert.detailTextLabel.text = e.alarms[0].absoluteDate ? [NSDateFormatter localizedStringFromDate:e.alarms[0].absoluteDate dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle]
                                                          : alertName((int)MAX(0, MIN(1e6, -e.alarms[0].relativeOffset / 60)));
    [second addObject:alert];
  }
  if (e.URL) [second addObject:[_form row:e.URL.absoluteString with:nil tap:^{ [UIApplication.sharedApplication openURL:e.URL options:@{} completionHandler:nil]; }]];
  if (e.hasNotes) {
    UITableViewCell *notes = [_form row:e.notes with:nil tap:nil];
    notes.textLabel.numberOfLines = 0;
    [second addObject:notes];
  }
  _form->_rows = @[@[head], second];
  [_form.tableView reloadData];
}
- (void)_apxEdit {
  EKEventEditViewController *c = [EKEventEditViewController new];
  EKEventStore *store = [_event valueForKey:@"store"];
  c.eventStore = _store = store ?: [EKEventStore new];
  c.event = store ? _event : [_store eventWithIdentifier:_event.eventIdentifier];
  c.editViewDelegate = self;
  [self presentViewController:c animated:YES completion:nil];
}
- (void)eventEditViewController:(EKEventEditViewController *)c didCompleteWithAction:(EKEventEditViewAction)action {
  _event = c.event;
  [self show];
  [c dismissViewControllerAnimated:YES completion:^{
    if (action == EKEventEditViewActionDeleted) [self.delegate eventViewController:self didCompleteWithAction:EKEventViewActionDeleted];
  }];
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  // UNDOCUMENTED: that leaving the page is "done".
  if (self.beingDismissed || self.movingFromParentViewController) [self.delegate eventViewController:self didCompleteWithAction:EKEventViewActionDone];
}
@end

// ---- Calendars ----
@implementation EKCalendarChooser {
  EKEventStore *_store;
  EKEntityType _type;
  ApxEventForm *_form;
  NSArray<EKCalendar *> *_calendars;
  id _changes;
}
- (id)initWithSelectionStyle:(EKCalendarChooserSelectionStyle)style displayStyle:(EKCalendarChooserDisplayStyle)display eventStore:(EKEventStore *)store {
  return [self initWithSelectionStyle:style displayStyle:display entityType:EKEntityTypeEvent eventStore:store];
}
// All calendars here can be written to, so that both display styles show the same.
- (id)initWithSelectionStyle:(EKCalendarChooserSelectionStyle)style displayStyle:(EKCalendarChooserDisplayStyle)display entityType:(EKEntityType)type eventStore:(EKEventStore *)store {
  if (!(self = [super init])) return nil;
  _selectionStyle = style, _type = type, _store = store, _selectedCalendars = [NSSet set];
  self.title = style == EKCalendarChooserSelectionStyleSingle ? @"Calendar" : @"Calendars";
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _form = [ApxEventForm new];
  [self addChildViewController:_form];
  _form.view.frame = self.view.bounds;
  _form.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:_form.view];
  [_form didMoveToParentViewController:self];
  [self _apxButtons];
  [self show];
  __weak EKCalendarChooser *weak = self;
  _changes = [NSNotificationCenter.defaultCenter addObserverForName:EKEventStoreChangedNotification object:_store queue:nil usingBlock:^(NSNotification *n) { [weak show]; }];
}
- (void)dealloc { if (_changes) [NSNotificationCenter.defaultCenter removeObserver:_changes]; }
- (void)_apxButtons {
  if (!_form) return;
  self.navigationItem.rightBarButtonItem = _showsDoneButton ? [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_apxDone)] : nil;
  self.navigationItem.leftBarButtonItem = _showsCancelButton ? [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)] : nil;
}
- (void)setShowsDoneButton:(BOOL)on { _showsDoneButton = on, [self _apxButtons]; }
- (void)setShowsCancelButton:(BOOL)on { _showsCancelButton = on, [self _apxButtons]; }
- (void)setSelectedCalendars:(NSSet<EKCalendar *> *)all {
  _selectedCalendars = [all copy] ?: [NSSet set];
  if (_form) [self show];
}
- (void)show {
  _calendars = [_store calendarsForEntityType:_type];
  NSMutableArray *rows = [NSMutableArray array];
  __weak EKCalendarChooser *weak = self;
  for (EKCalendar *c in _calendars) {
    UITableViewCell *row = [_form row:c.title ?: @"" with:nil tap:^{ [weak _apxChoose:c]; }];
    row.imageView.image = dot(c);
    row.accessoryType = [_selectedCalendars containsObject:c] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    [rows addObject:row];
  }
  _form->_rows = @[rows];
  [_form.tableView reloadData];
}
- (void)_apxChoose:(EKCalendar *)c {
  if (_selectionStyle == EKCalendarChooserSelectionStyleSingle) _selectedCalendars = [NSSet setWithObject:c];
  else {
    NSMutableSet *now = [_selectedCalendars mutableCopy];
    if ([now containsObject:c]) [now removeObject:c];
    else [now addObject:c];
    _selectedCalendars = now;
  }
  [self show];
  id<EKCalendarChooserDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(calendarChooserSelectionDidChange:)]) [d calendarChooserSelectionDidChange:self];
}
- (void)_apxDone {
  id<EKCalendarChooserDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(calendarChooserDidFinish:)]) [d calendarChooserDidFinish:self];
}
- (void)cancel {
  id<EKCalendarChooserDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(calendarChooserDidCancel:)]) [d calendarChooserDidCancel:self];
}
@end
