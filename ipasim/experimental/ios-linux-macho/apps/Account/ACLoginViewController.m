#import "ACLoginViewController.h"
#import "ACValidator.h"

@interface ACLoginViewController ()
@property (nonatomic, strong) ACFormField *emailField;
@property (nonatomic, strong) ACFormField *passwordField;
@end

@implementation ACLoginViewController

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = NSLocalizedString(@"Log In", nil);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"Server", nil) style:UIBarButtonItemStylePlain target:self action:@selector(chooseServer)];

    self.emailField = [ACFormField fieldWithTitle:NSLocalizedString(@"Email", nil) identifier:@"email" validator:^(NSString *text) {
        return [ACValidator problemWithEmail:text];
    }];
    self.emailField.textField.keyboardType = UIKeyboardTypeEmailAddress;
    self.emailField.textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.emailField.textField.textContentType = UITextContentTypeUsername;
    self.emailField.textField.text = self.session.lastEmail;

    self.passwordField = [ACFormField fieldWithTitle:NSLocalizedString(@"Password", nil) identifier:@"password" validator:^NSString *(NSString *text) {
        return text.length > 0 ? nil : NSLocalizedString(@"Enter your password.", nil);
    }];
    [self.passwordField makeSecure];
    self.passwordField.textField.textContentType = UITextContentTypePassword;

    [self.submitButton setTitle:NSLocalizedString(@"Log In", nil) forState:UIControlStateNormal];
    self.submitButton.accessibilityIdentifier = @"submit";
    self.fields = @[ self.emailField, self.passwordField ];

    UIButton *registerButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [registerButton setTitle:NSLocalizedString(@"Create an Account", nil) forState:UIControlStateNormal];
    [registerButton addTarget:self action:@selector(showRegistration) forControlEvents:UIControlEventTouchUpInside];
    [self.stack addArrangedSubview:registerButton];
}

- (void)submit
{
    NSString *email = [self.emailField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    self.busy = YES;
    [self.session logInWithEmail:email password:self.passwordField.text completion:^(NSError *error) {
        self.busy = NO;
        if (error) {
            self.passwordField.textField.text = nil;
            [self formDidChange];
            [self showError:error];
        }
    }];
}

- (void)showRegistration
{
    [self.navigationController pushViewController:[[ACRegisterViewController alloc] initWithSession:self.session] animated:YES];
}

- (void)chooseServer
{
    [self.view endEditing:YES];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"Server Address", nil) message:nil preferredStyle:UIAlertControllerStyleAlert];
    __weak UIAlertController *weakAlert = alert;
    UIAlertAction *use = [UIAlertAction actionWithTitle:NSLocalizedString(@"Use", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
        self.session.serverAddress = [weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:spaces];
    }];
    use.enabled = NO;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = self.session.serverAddress;
        field.keyboardType = UIKeyboardTypeURL;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        [field addAction:[UIAction actionWithHandler:^(UIAction *action) {
            use.enabled = [ACValidator problemWithServerAddress:[action.sender text]] == nil;
        }] forControlEvents:UIControlEventEditingChanged];
    }];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:use];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
