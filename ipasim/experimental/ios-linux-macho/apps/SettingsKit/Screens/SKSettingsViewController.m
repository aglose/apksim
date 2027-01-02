#import "SKSettingsViewController.h"
#import "SKDisplayViewController.h"
#import "SKSettings.h"
#import "SKSwatchControl.h"
#import "UIColor+SKAccent.h"
#import "UIControl+SKBlocks.h"

#define L(key) NSLocalizedString(@key, nil)

static void *SKSettingsContext = &SKSettingsContext;
static const NSUInteger SKPasscodeLength = 4;

@interface SKSettingsViewController () <UITextFieldDelegate>
@end

@implementation SKSettingsViewController {
    SKSettings *_settings;
    BOOL _showsQuietPicker;

    UITextField *_nameField;
    UISwitch *_soundsSwitch, *_quietSwitch;
    UISlider *_volumeSlider;
    UISegmentedControl *_themeControl;
    SKSwatchControl *_accentControl;
    UIDatePicker *_quietPicker;
    UIStepper *_deviceStepper;
}

- (instancetype)initWithSettings:(SKSettings *)settings {
    if ((self = [super init])) {
        _settings = settings;
        self.title = L("settings.title");
        for (NSString *key in SKSettings.allKeys) {
            [settings addObserver:self forKeyPath:key options:0 context:SKSettingsContext];
        }
    }
    return self;
}

- (void)dealloc {
    for (NSString *key in SKSettings.allKeys) [_settings removeObserver:self forKeyPath:key context:SKSettingsContext];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != SKSettingsContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    if (!self.isViewLoaded) return;
    [self showValues];
    [self updateForm];
}

- (void)viewDidLoad {
    [self makeControls];
    [self showValues];
    [super viewDidLoad];
}

#pragma mark - Controls

- (void)makeControls {
    SKSettings *settings = _settings;

    _nameField = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 200, 36)];
    _nameField.textAlignment = NSTextAlignmentRight;
    _nameField.placeholder = L("row.name");
    _nameField.returnKeyType = UIReturnKeyDone;
    _nameField.delegate = self;
    [_nameField sk_on:UIControlEventEditingDidEnd do:^(UITextField *field) { settings.userName = field.text; }];

    _soundsSwitch = [[UISwitch alloc] init];
    _soundsSwitch.accessibilityLabel = L("row.sounds");
    [_soundsSwitch sk_on:UIControlEventValueChanged do:^(UISwitch *control) { settings.soundsEnabled = control.on; }];

    _volumeSlider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 170, 34)];
    _volumeSlider.accessibilityLabel = L("row.volume");
    _volumeSlider.minimumTrackTintColor = nil;  // the tint colour
    [_volumeSlider sk_on:UIControlEventValueChanged do:^(UISlider *slider) { settings.volume = slider.value; }];

    _themeControl = [[UISegmentedControl alloc] initWithItems:@[ L("theme.system"), L("theme.light"), L("theme.dark") ]];
    [_themeControl sk_on:UIControlEventValueChanged do:^(UISegmentedControl *control) { settings.theme = control.selectedSegmentIndex; }];

    NSMutableArray *colors = [NSMutableArray array], *names = [NSMutableArray array];
    for (NSString *name in UIColor.sk_accentNames) {
        [colors addObject:[UIColor sk_accentNamed:name]];
        [names addObject:NSLocalizedString([@"accent." stringByAppendingString:name], nil)];
    }
    _accentControl = [[SKSwatchControl alloc] initWithColors:colors names:names];
    [_accentControl sk_on:UIControlEventValueChanged do:^(SKSwatchControl *control) {
        settings.accent = UIColor.sk_accentNames[control.selectedIndex];
    }];

    _quietSwitch = [[UISwitch alloc] init];
    _quietSwitch.accessibilityLabel = L("row.quiet");
    [_quietSwitch sk_on:UIControlEventValueChanged do:^(UISwitch *control) { settings.quietEnabled = control.on; }];

    _quietPicker = [[UIDatePicker alloc] init];
    _quietPicker.datePickerMode = UIDatePickerModeTime;
    _quietPicker.preferredDatePickerStyle = UIDatePickerStyleWheels;
    _quietPicker.minuteInterval = 15;
    [_quietPicker sk_on:UIControlEventValueChanged do:^(UIDatePicker *picker) {
        NSDateComponents *time = [NSCalendar.currentCalendar components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:picker.date];
        settings.quietStart = time.hour * 60 + time.minute;
    }];

    _deviceStepper = [[UIStepper alloc] init];
    _deviceStepper.maximumValue = 5;
    [_deviceStepper sk_on:UIControlEventValueChanged do:^(UIStepper *stepper) { settings.deviceCount = (NSInteger)stepper.value; }];
}

- (NSDate *)quietStartDate {
    return [NSCalendar.currentCalendar dateBySettingHour:_settings.quietStart / 60
                                                  minute:_settings.quietStart % 60
                                                  second:0
                                                  ofDate:NSDate.date
                                                 options:0];
}

/// Puts the settings into the controls, except into the one that is being used.
- (void)showValues {
    if (!_nameField.isFirstResponder) _nameField.text = _settings.userName;
    if (_soundsSwitch.on != _settings.soundsEnabled) [_soundsSwitch setOn:_settings.soundsEnabled animated:YES];
    if (!_volumeSlider.isTracking) _volumeSlider.value = _settings.volume;
    _volumeSlider.enabled = _settings.soundsEnabled;
    _themeControl.selectedSegmentIndex = _settings.theme;
    _accentControl.selectedIndex = [UIColor.sk_accentNames indexOfObject:_settings.accent];
    if (_quietSwitch.on != _settings.quietEnabled) [_quietSwitch setOn:_settings.quietEnabled animated:YES];
    _quietPicker.date = [self quietStartDate];
    _deviceStepper.value = _settings.deviceCount;
}

#pragma mark - Form

- (NSArray<SKSection *> *)sections {
    SKSettings *settings = _settings;
    __weak typeof(self) weakSelf = self;

    SKRow *passcode = [SKRow row:@"passcode" configure:^(UITableViewCell *cell) {
        cell.textLabel.text = L("row.passcode");
        cell.detailTextLabel.text = settings.passcodeSet ? L("row.passcode.set") : L("row.passcode.unset");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }];
    passcode.select = ^{ [weakSelf askForPasscode]; };

    SKRow *volume = [SKRow row:@"volume" configure:^(UITableViewCell *cell) {
        cell.textLabel.text = L("row.volume");
        cell.textLabel.enabled = settings.soundsEnabled;
        cell.detailTextLabel.text = [NSNumberFormatter localizedStringFromNumber:@(settings.volume) numberStyle:NSNumberFormatterPercentStyle];
    }];
    volume.accessory = _volumeSlider;

    SKRow *display = [SKRow row:@"display" configure:^(UITableViewCell *cell) {
        cell.textLabel.text = L("row.display");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }];
    display.select = ^{
        [weakSelf.navigationController pushViewController:[[SKDisplayViewController alloc] initWithSettings:settings] animated:YES];
    };

    SKRow *devices = [SKRow row:@"devices" configure:^(UITableViewCell *cell) {
        cell.textLabel.text = [NSString localizedStringWithFormat:NSLocalizedString(@"devices.count", nil), (long)settings.deviceCount];
        cell.textLabel.adjustsFontSizeToFitWidth = YES;
    }];
    devices.accessory = _deviceStepper;

    SKRow *about = [SKRow row:@"about" configure:^(UITableViewCell *cell) {
        cell.textLabel.text = L("row.about");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }];
    about.select = ^{
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"settingskit://about"] options:@{} completionHandler:nil];
    };
    SKRow *reset = [SKRow row:@"reset" configure:^(UITableViewCell *cell) {
        cell.textLabel.text = L("row.reset");
        cell.textLabel.textColor = UIColor.systemRedColor;
    }];
    reset.select = ^{ [weakSelf confirmReset]; };

    NSString *start = [NSDateFormatter localizedStringFromDate:[self quietStartDate]
                                                     dateStyle:NSDateFormatterNoStyle
                                                     timeStyle:NSDateFormatterShortStyle];
    NSMutableArray<SKRow *> *quiet = [NSMutableArray arrayWithObject:[SKRow row:@"quiet" title:L("row.quiet") accessory:_quietSwitch]];
    if (settings.quietEnabled) {
        SKRow *from = [SKRow row:@"quiet.start" configure:^(UITableViewCell *cell) {
            cell.textLabel.text = L("row.quiet.start");
            cell.detailTextLabel.text = start;
        }];
        from.select = ^{ [weakSelf toggleQuietPicker]; };
        [quiet addObject:from];
        if (_showsQuietPicker) {
            SKRow *picker = [SKRow row:@"quiet.picker" configure:nil];
            picker.content = _quietPicker;
            picker.height = 216;
            [quiet addObject:picker];
        }
    }
    SKSection *quietSection = [SKSection section:L("section.quiet") rows:quiet];
    quietSection.footer = settings.quietEnabled ? [NSString stringWithFormat:L("section.quiet.footer"), start]
                                                : L("section.quiet.footer.off");

    return @[
        [SKSection section:L("section.account") rows:@[ [SKRow row:@"name" title:L("row.name") accessory:_nameField], passcode ]],
        [SKSection section:L("section.sound") rows:@[ [SKRow row:@"sounds" title:L("row.sounds") accessory:_soundsSwitch], volume ]],
        [SKSection section:L("section.appearance") rows:@[
            [SKRow row:@"theme" title:L("row.theme") accessory:_themeControl],
            [SKRow row:@"accent" title:L("row.accent") accessory:_accentControl],
            display,
        ]],
        quietSection,
        [SKSection section:L("section.devices") rows:@[ devices ]],
        [SKSection section:nil rows:@[ about, reset ]],
    ];
}

- (void)toggleQuietPicker {
    _showsQuietPicker = !_showsQuietPicker;
    [self updateForm];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

#pragma mark - Alerts

/// Save is enabled only while both fields hold the same digits, and enough of them.
- (void)askForPasscode {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:L("alert.passcode.title")
                                                                   message:L("alert.passcode.message")
                                                            preferredStyle:UIAlertControllerStyleAlert];
    NSMutableArray *observers = [NSMutableArray array];
    void (^stopObserving)(void) = ^{
        for (id observer in observers) [NSNotificationCenter.defaultCenter removeObserver:observer];
        [observers removeAllObjects];
    };
    __weak typeof(self) weakSelf = self;
    UIAlertAction *save = [UIAlertAction actionWithTitle:L("alert.save") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        stopObserving();
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) strongSelf->_settings.passcodeSet = YES;  // the passcode itself is for the keychain, not for the defaults
    }];
    save.enabled = NO;
    __weak UIAlertController *weakAlert = alert;
    void (^check)(NSNotification *) = ^(NSNotification *notification) {
        NSString *first = weakAlert.textFields[0].text, *second = weakAlert.textFields[1].text;
        BOOL digits = [first rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound;
        save.enabled = digits && first.length >= SKPasscodeLength && [first isEqualToString:second];
    };
    for (NSString *placeholder in @[ L("alert.passcode.first"), L("alert.passcode.second") ]) {
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = placeholder;
            field.secureTextEntry = YES;
            field.keyboardType = UIKeyboardTypeNumberPad;
            [observers addObject:[NSNotificationCenter.defaultCenter addObserverForName:UITextFieldTextDidChangeNotification
                                                                                 object:field
                                                                                  queue:NSOperationQueue.mainQueue
                                                                             usingBlock:check]];
        }];
    }
    [alert addAction:save];
    [alert addAction:[UIAlertAction actionWithTitle:L("alert.cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        stopObserving();
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmReset {
    SKSettings *settings = _settings;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:L("row.reset")
                                                                   message:L("alert.reset.message")
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:L("alert.cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:L("alert.reset.action") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [settings reset];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
