#import "ACLockViewController.h"
#import <LocalAuthentication/LocalAuthentication.h>

@implementation ACLockViewController {
    ACSession *_session;
    UILabel *_messageLabel;
    BOOL _asking;
}

- (instancetype)initWithSession:(ACSession *)session
{
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _session = session;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"lock.fill"]];
    icon.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:48];
    UILabel *title = [[UILabel alloc] init];
    title.text = NSLocalizedString(@"Account Locked", nil);
    title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
    _messageLabel = [[UILabel alloc] init];
    _messageLabel.textColor = [UIColor secondaryLabelColor];
    _messageLabel.textAlignment = NSTextAlignmentCenter;
    _messageLabel.numberOfLines = 0;
    _messageLabel.text = _session.lastEmail;

    UIButton *unlock = [self buttonWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Unlock with %@", nil), _session.biometricsName] action:@selector(unlock)];
    UIButton *password = [self buttonWithTitle:NSLocalizedString(@"Use Password", nil) action:@selector(usePassword)];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ icon, title, _messageLabel, unlock, password ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 12;
    [stack setCustomSpacing:32 afterView:_messageLabel];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:self.view.layoutMarginsGuide.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:self.view.layoutMarginsGuide.trailingAnchor],
    ]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(unlock) name:UIApplicationWillEnterForegroundNotification object:nil];
}

- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateBackground) {
        [self unlock];
    }
}

- (void)unlock
{
    if (_asking) {
        return;
    }
    _asking = YES;
    [_session unlockWithCompletion:^(NSError *error) {
        self->_asking = NO;
        if (!error) {
            return;
        }
        BOOL cancelled = [error.domain isEqualToString:LAErrorDomain] && (error.code == LAErrorUserCancel || error.code == LAErrorSystemCancel);
        self->_messageLabel.text = cancelled ? self->_session.lastEmail : NSLocalizedString(@"You were not recognized.", nil);
    }];
}

- (void)usePassword
{
    [_session logOut];
}

@end
