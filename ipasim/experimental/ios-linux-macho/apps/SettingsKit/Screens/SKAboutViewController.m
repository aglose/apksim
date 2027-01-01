#import "SKAboutViewController.h"
#import "SKChangeCounter.h"

@implementation SKAboutViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NSLocalizedString(@"about.title", nil);
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    NSDictionary<NSString *, id> *info = NSBundle.mainBundle.infoDictionary;
    NSString *version = [NSString stringWithFormat:NSLocalizedString(@"about.version", nil), info[@"CFBundleShortVersionString"],
                                                   info[(__bridge NSString *)kCFBundleVersionKey]];
    NSString *changes = [NSString stringWithFormat:NSLocalizedString(@"about.changes", nil), (long)SKChangeCounter.count];

    NSMutableParagraphStyle *centered = [[NSMutableParagraphStyle alloc] init];
    centered.alignment = NSTextAlignmentCenter;
    centered.lineSpacing = 6;
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] init];
    NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"];
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:[name stringByAppendingString:@"\n"]
                                                                 attributes:@{ NSFontAttributeName : [UIFont boldSystemFontOfSize:28] }]];
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@\n%@", version, changes]
                                                                 attributes:@{ NSFontAttributeName : [UIFont systemFontOfSize:15],
                                                                               NSForegroundColorAttributeName : UIColor.secondaryLabelColor }]];
    [text addAttribute:NSParagraphStyleAttributeName value:centered range:NSMakeRange(0, text.length)];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectInset(self.view.bounds, 24, 0)];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    label.numberOfLines = 0;
    label.attributedText = text;
    [self.view addSubview:label];
}

@end
