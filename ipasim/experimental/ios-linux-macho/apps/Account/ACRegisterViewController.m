#import "ACLoginViewController.h"
#import "ACValidator.h"

static NSString * const kDraftKey = @"RegistrationDraft";

@implementation ACRegistrationDraft

+ (BOOL)supportsSecureCoding
{
    return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    if ((self = [super init])) {
        _name = [coder decodeObjectOfClass:[NSString class] forKey:@"name"];
        _email = [coder decodeObjectOfClass:[NSString class] forKey:@"email"];
        _acceptsTerms = [coder decodeBoolForKey:@"terms"];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
    [coder encodeObject:self.name forKey:@"name"];
    [coder encodeObject:self.email forKey:@"email"];
    [coder encodeBool:self.acceptsTerms forKey:@"terms"];
}

+ (instancetype)savedDraft
{
    NSData *data = [[NSUserDefaults standardUserDefaults] dataForKey:kDraftKey];
    return data ? [NSKeyedUnarchiver unarchivedObjectOfClass:self fromData:data error:NULL] : nil;
}

- (void)save
{
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:YES error:NULL];
    [[NSUserDefaults standardUserDefaults] setObject:data forKey:kDraftKey];
}

+ (void)discard
{
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kDraftKey];
}

@end

@interface ACRegisterViewController ()
@property (nonatomic, strong) ACFormField *nameField;
@property (nonatomic, strong) ACFormField *emailField;
@property (nonatomic, strong) ACFormField *passwordField;
@property (nonatomic, strong) ACFormField *repeatField;
@property (nonatomic, strong) UILabel *strengthLabel;
@property (nonatomic, strong) UISwitch *termsSwitch;
@end

@implementation ACRegisterViewController

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = NSLocalizedString(@"New Account", nil);
    self.nameField = [ACFormField fieldWithTitle:NSLocalizedString(@"Name", nil) identifier:@"name" validator:^(NSString *text) {
        return [ACValidator problemWithName:text];
    }];
    self.nameField.maximumLength = 40;
    self.nameField.textField.autocapitalizationType = UITextAutocapitalizationTypeWords;
    self.emailField = [ACFormField fieldWithTitle:NSLocalizedString(@"Email", nil) identifier:@"email" validator:^(NSString *text) {
        return [ACValidator problemWithEmail:text];
    }];
    self.emailField.textField.keyboardType = UIKeyboardTypeEmailAddress;
    self.emailField.textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.passwordField = [ACFormField fieldWithTitle:NSLocalizedString(@"Password", nil) identifier:@"password" validator:^(NSString *text) {
        return [ACValidator problemWithPassword:text];
    }];
    __weak typeof(self) weakSelf = self;
    self.repeatField = [ACFormField fieldWithTitle:NSLocalizedString(@"Repeat password", nil) identifier:@"repeat" validator:^NSString *(NSString *text) {
        return [text isEqualToString:weakSelf.passwordField.text] ? nil : NSLocalizedString(@"The passwords are not the same.", nil);
    }];
    [self.passwordField makeSecure];
    [self.repeatField makeSecure];
    [self.submitButton setTitle:NSLocalizedString(@"Create Account", nil) forState:UIControlStateNormal];
    self.submitButton.accessibilityIdentifier = @"submit";
    [self addExtras];

    ACRegistrationDraft *draft = [ACRegistrationDraft savedDraft];
    self.nameField.textField.text = draft.name;
    self.emailField.textField.text = draft.email;
    self.termsSwitch.on = draft.acceptsTerms;
    self.fields = @[ self.nameField, self.emailField, self.passwordField, self.repeatField ];
    [self.stack insertArrangedSubview:self.strengthLabel atIndex:3];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(saveDraft) name:UIApplicationWillResignActiveNotification object:nil];
}

/// The strength of the password, and the switch for the terms.
- (void)addExtras
{
    self.strengthLabel = [[UILabel alloc] init];
    self.strengthLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.strengthLabel.hidden = YES;

    self.termsSwitch = [[UISwitch alloc] init];
    self.termsSwitch.accessibilityIdentifier = @"terms";
    self.termsSwitch.accessibilityLabel = NSLocalizedString(@"I accept the terms of service", nil);
    [self.termsSwitch addTarget:self action:@selector(formDidChange) forControlEvents:UIControlEventValueChanged];
    UILabel *label = [[UILabel alloc] init];
    label.text = NSLocalizedString(@"I accept the terms of service", nil);
    label.numberOfLines = 0;
    [label setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ label, self.termsSwitch ]];
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 12;
    [self.stack insertArrangedSubview:row atIndex:0];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    if (self.isMovingFromParentViewController) { // the user went back: gives up
        [ACRegistrationDraft discard];
    }
}

- (BOOL)isValid
{
    return [super isValid] && self.termsSwitch.on;
}

- (void)formDidChange
{
    [super formDidChange];
    NSString *password = self.passwordField.text;
    self.strengthLabel.hidden = password.length == 0;
    switch ([ACValidator strengthOfPassword:password]) {
        case ACPasswordStrengthUnacceptable:
            self.strengthLabel.text = NSLocalizedString(@"Not good enough yet", nil);
            self.strengthLabel.textColor = [UIColor systemRedColor];
            break;
        case ACPasswordStrengthFair:
            self.strengthLabel.text = NSLocalizedString(@"Fair password", nil);
            self.strengthLabel.textColor = [UIColor systemOrangeColor];
            break;
        case ACPasswordStrengthStrong:
            self.strengthLabel.text = NSLocalizedString(@"Strong password", nil);
            self.strengthLabel.textColor = [UIColor systemGreenColor];
            break;
    }
}

- (void)saveDraft
{
    if (self.nameField.text.length == 0 && self.emailField.text.length == 0) {
        [ACRegistrationDraft discard];
        return;
    }
    ACRegistrationDraft *draft = [[ACRegistrationDraft alloc] init];
    draft.name = self.nameField.text;
    draft.email = self.emailField.text;
    draft.acceptsTerms = self.termsSwitch.on;
    [draft save];
}

- (void)submit
{
    NSCharacterSet *spaces = [NSCharacterSet whitespaceCharacterSet];
    NSString *name = [self.nameField.text stringByTrimmingCharactersInSet:spaces];
    NSString *email = [[self.emailField.text stringByTrimmingCharactersInSet:spaces] lowercaseString];
    self.busy = YES;
    [self.session registerName:name email:email password:self.passwordField.text completion:^(NSError *error) {
        self.busy = NO;
        if (error) {
            [self showError:error];
        } else {
            [[NSNotificationCenter defaultCenter] removeObserver:self name:UIApplicationWillResignActiveNotification object:nil];
            [ACRegistrationDraft discard];
        }
    }];
}

@end
