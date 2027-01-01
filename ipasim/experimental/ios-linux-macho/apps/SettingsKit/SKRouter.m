#import "SKRouter.h"
#import "SKAboutViewController.h"
#import "SKDisplayViewController.h"
#import "SKSettings.h"

typedef void (^SKRoute)(NSDictionary<NSString *, NSString *> *query);

@implementation SKRouter {
    UINavigationController *_navigation;
    NSDictionary<NSString *, SKRoute> *_routes;
}

- (instancetype)initWithNavigationController:(UINavigationController *)navigation settings:(SKSettings *)settings {
    if ((self = [super init])) {
        _navigation = navigation;
        __weak typeof(self) weakSelf = self;
        _routes = @{
            @"display" : ^(NSDictionary *query) {
                [weakSelf show:[[SKDisplayViewController alloc] initWithSettings:settings]];
            },
            @"about" : ^(NSDictionary *query) {
                [weakSelf show:[[SKAboutViewController alloc] init]];
            },
            @"account" : ^(NSDictionary *query) {
                [weakSelf offerName:query[@"name"] forSettings:settings];
            },
        };
    }
    return self;
}

- (BOOL)openURL:(NSURL *)url {
    NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if ([components.scheme caseInsensitiveCompare:@"settingskit"] != NSOrderedSame) return NO;
    SKRoute route = _routes[components.host.lowercaseString];
    if (!route) {
        NSLog(@"SettingsKit: no screen for %@", url);
        return NO;
    }
    NSMutableDictionary<NSString *, NSString *> *query = [NSMutableDictionary dictionary];
    for (NSURLQueryItem *item in components.queryItems) query[item.name] = item.value;
    [_navigation popToRootViewControllerAnimated:NO];
    route(query);
    return YES;
}

- (void)show:(UIViewController *)screen {
    [_navigation pushViewController:screen animated:YES];
}

/// A link may come from anywhere, so the name is only suggested.
- (void)offerName:(NSString *)name forSettings:(SKSettings *)settings {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"alert.name.title", nil)
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = name;
        field.textContentType = UITextContentTypeName;
        field.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"alert.cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"alert.save", nil)
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
                                                settings.userName = weakAlert.textFields.firstObject.text;
                                            }]];
    [_navigation presentViewController:alert animated:YES completion:nil];
}

@end
