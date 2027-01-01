#import "PLEditorViewController.h"

typedef NS_ENUM(NSInteger, PLEditorRow) {
    PLRowTitle, PLRowAllDay, PLRowStart, PLRowDuration, PLRowRepeat, PLRowReminder, PLRowDelete,
};

static const NSInteger PLMinutesStep = 15;

@interface PLEditorViewController () <UITextFieldDelegate>
@end

@implementation PLEditorViewController {
    PLEvent *_event;
    BOOL _isNew;
    UITextField *_titleField;
    UISwitch *_allDaySwitch;
    UIDatePicker *_startPicker;
    UIStepper *_durationStepper;
    NSDateComponentsFormatter *_durationFormatter;
}

- (instancetype)initWithEvent:(PLEvent *)event isNew:(BOOL)isNew
{
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _event = event;
        _isNew = isNew;
        self.title = isNew ? @"New Event" : @"Edit Event";
        self.modalInPresentation = YES;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    _titleField = [UITextField new];
    _titleField.placeholder = @"Title";
    _titleField.text = _event.title;
    _titleField.returnKeyType = UIReturnKeyDone;
    _titleField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _titleField.delegate = self;
    [_titleField addTarget:self action:@selector(titleChanged:) forControlEvents:UIControlEventEditingChanged];

    _allDaySwitch = [UISwitch new];
    _allDaySwitch.on = _event.allDay;
    _allDaySwitch.accessibilityLabel = @"All-day";
    [_allDaySwitch addTarget:self action:@selector(allDayChanged:) forControlEvents:UIControlEventValueChanged];

    _startPicker = [UIDatePicker new];
    _startPicker.preferredDatePickerStyle = UIDatePickerStyleCompact;
    _startPicker.datePickerMode = _event.allDay ? UIDatePickerModeDate : UIDatePickerModeDateAndTime;
    _startPicker.minuteInterval = 5;
    _startPicker.date = _event.start;
    [_startPicker addTarget:self action:@selector(startChanged:) forControlEvents:UIControlEventValueChanged];

    _durationStepper = [UIStepper new];
    _durationStepper.minimumValue = PLMinutesStep;
    _durationStepper.maximumValue = 24 * 60;
    _durationStepper.stepValue = PLMinutesStep;
    _durationStepper.value = _event.minutes;
    [_durationStepper addTarget:self action:@selector(durationChanged:) forControlEvents:UIControlEventValueChanged];
    _durationFormatter = [NSDateComponentsFormatter new];
    _durationFormatter.allowedUnits = NSCalendarUnitHour | NSCalendarUnitMinute;
    _durationFormatter.unitsStyle = NSDateComponentsFormatterUnitsStyleFull;

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                                          target:self
                                                                                          action:@selector(cancel:)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:_isNew ? @"Add" : @"Save"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(save:)];
    [self titleChanged:_titleField];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (NSArray<NSArray<NSNumber *> *> *)rows
{
    NSMutableArray *when = [@[ @(PLRowAllDay), @(PLRowStart) ] mutableCopy];
    if (!_event.allDay) [when addObject:@(PLRowDuration)];
    NSMutableArray *sections = [@[ @[ @(PLRowTitle) ], when, @[ @(PLRowRepeat), @(PLRowReminder) ] ] mutableCopy];
    if (!_isNew) [sections addObject:@[ @(PLRowDelete) ]];
    return sections;
}

#pragma mark - Changes

- (void)titleChanged:(UITextField *)field
{
    _event.title = [field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    self.navigationItem.rightBarButtonItem.enabled = _event.title.length > 0;
}

- (void)allDayChanged:(UISwitch *)sender
{
    _event.allDay = sender.on;
    _startPicker.datePickerMode = sender.on ? UIDatePickerModeDate : UIDatePickerModeDateAndTime;
    NSArray *duration = @[ [NSIndexPath indexPathForRow:2 inSection:1] ];
    if (sender.on) [self.tableView deleteRowsAtIndexPaths:duration withRowAnimation:UITableViewRowAnimationTop];
    else [self.tableView insertRowsAtIndexPaths:duration withRowAnimation:UITableViewRowAnimationTop];
}

- (void)startChanged:(UIDatePicker *)picker
{
    _event.start = picker.date;
}

- (void)durationChanged:(UIStepper *)stepper
{
    _event.minutes = (NSInteger)stepper.value;
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:2 inSection:1]];
    cell.textLabel.text = [self durationText];
    [cell setNeedsLayout];
}

- (NSString *)durationText
{
    return [_durationFormatter stringFromTimeInterval:_event.minutes * 60.0];
}

- (void)save:(id)sender
{
    [self.view endEditing:YES];
    if (_event.allDay) _event.start = [NSCalendar.currentCalendar startOfDayForDate:_event.start];
    self.completion(PLEditorResultSaved, _event);
}

- (void)cancel:(id)sender
{
    self.completion(PLEditorResultCancelled, _event);
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField
{
    [textField resignFirstResponder];
    return YES;
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return self.rows.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return self.rows[section].count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    PLEditorRow row = self.rows[indexPath.section][indexPath.row].integerValue;
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    switch (row) {
        case PLRowTitle:
            _titleField.translatesAutoresizingMaskIntoConstraints = NO;
            [cell.contentView addSubview:_titleField];
            [NSLayoutConstraint activateConstraints:@[
                [_titleField.leadingAnchor constraintEqualToAnchor:cell.contentView.layoutMarginsGuide.leadingAnchor],
                [_titleField.trailingAnchor constraintEqualToAnchor:cell.contentView.layoutMarginsGuide.trailingAnchor],
                [_titleField.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor],
                [_titleField.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor],
                [_titleField.heightAnchor constraintGreaterThanOrEqualToConstant:44],
            ]];
            break;
        case PLRowAllDay:
            cell.textLabel.text = @"All-day";
            cell.accessoryView = _allDaySwitch;
            break;
        case PLRowStart:
            cell.textLabel.text = @"Starts";
            [_startPicker sizeToFit];
            cell.accessoryView = _startPicker;
            break;
        case PLRowDuration:
            cell.textLabel.text = [self durationText];
            cell.accessoryView = _durationStepper;
            break;
        case PLRowRepeat:
            cell.textLabel.text = @"Repeat";
            cell.detailTextLabel.text = PLRepeatName(_event.repeat);
            break;
        case PLRowReminder:
            cell.textLabel.text = @"Reminder";
            cell.detailTextLabel.text = PLReminderName(_event.reminder);
            break;
        case PLRowDelete:
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.textLabel.text = @"Delete Event";
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.textLabel.textColor = UIColor.systemRedColor;
            break;
    }
    if (row == PLRowRepeat || row == PLRowReminder) {
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    PLEvent *event = _event;
    NSArray<NSNumber *> *values;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    switch ((PLEditorRow)self.rows[indexPath.section][indexPath.row].integerValue) {
        case PLRowRepeat: {
            values = @[ @(PLRepeatNever), @(PLRepeatDaily), @(PLRepeatWeekly), @(PLRepeatMonthly), @(PLRepeatYearly) ];
            for (NSNumber *value in values) [names addObject:PLRepeatName(value.integerValue)];
            PLChoiceViewController *choice = [[PLChoiceViewController alloc] initWithTitle:@"Repeat" values:values names:names
                                                                                 selected:event.repeat
                                                                                  handler:^(NSInteger value) { event.repeat = value; }];
            [self.navigationController pushViewController:choice animated:YES];
            break;
        }
        case PLRowReminder: {
            values = @[ @(PLReminderNone), @(PLReminderAtStart), @(PLReminderTenMinutes), @(PLReminderHour), @(PLReminderDay) ];
            for (NSNumber *value in values) [names addObject:PLReminderName(value.integerValue)];
            PLChoiceViewController *choice = [[PLChoiceViewController alloc] initWithTitle:@"Reminder" values:values names:names
                                                                                 selected:event.reminder
                                                                                  handler:^(NSInteger value) { event.reminder = value; }];
            [self.navigationController pushViewController:choice animated:YES];
            break;
        }
        case PLRowDelete:
            self.completion(PLEditorResultDeleted, event);
            break;
        default:
            break;
    }
}

@end

@implementation PLChoiceViewController {
    NSArray<NSNumber *> *_values;
    NSArray<NSString *> *_names;
    NSInteger _selected;
    void (^_handler)(NSInteger);
}

- (instancetype)initWithTitle:(NSString *)title
                       values:(NSArray<NSNumber *> *)values
                        names:(NSArray<NSString *> *)names
                     selected:(NSInteger)selected
                      handler:(void (^)(NSInteger))handler
{
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        self.title = title;
        _values = values;
        _names = names;
        _selected = selected;
        _handler = [handler copy];
    }
    return self;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return _values.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Choice"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"Choice"];
    cell.textLabel.text = _names[indexPath.row];
    cell.accessoryType = _values[indexPath.row].integerValue == _selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    _selected = _values[indexPath.row].integerValue;
    _handler(_selected);
    [tableView reloadData];
    [self.navigationController popViewControllerAnimated:YES];
}

@end
