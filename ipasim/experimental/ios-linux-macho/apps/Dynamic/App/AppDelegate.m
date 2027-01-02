#import <UIKit/UIKit.h>
#import "DYDefaults.h"
#import "Deal.h"
#import "DealsViewController.h"

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@property (strong, nonatomic) Pipeline *pipeline;
@end

@implementation AppDelegate

- (NSURL *)archiveURL {
  NSFileManager *files = NSFileManager.defaultManager;
  NSURL *folder = [files URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:NULL];
  return [folder URLByAppendingPathComponent:@"deals.archive"];
}

- (NSArray<Deal *> *)loadDeals {
  NSError *error = nil;
  NSData *data = [NSData dataWithContentsOfURL:self.archiveURL];
  if (data) {
    NSSet *classes = [NSSet setWithObjects:NSArray.class, Deal.class, nil];
    NSArray *deals = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:&error];
    if (deals) return deals;
    NSLog(@"The archive could not be read: %@", error);
  }
  data = [NSData dataWithContentsOfURL:[NSBundle.mainBundle URLForResource:@"deals" withExtension:@"json"]];
  NSArray *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
  NSArray *deals = [Deal modelsWithArray:json error:&error];
  NSAssert(deals, @"deals.json: %@", error);
  return deals;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
  DYDefaults.shared.launches += 1;
  self.pipeline = [[Pipeline alloc] initWithDeals:[self loadDeals]];
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  DealsViewController *deals = [[DealsViewController alloc] initWithPipeline:self.pipeline];
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:deals];
  nav.navigationBar.prefersLargeTitles = YES;
  nav.toolbarHidden = NO;
  self.window.rootViewController = nav;
  [self.window makeKeyAndVisible];
  return YES;
}

- (void)save {
  NSError *error = nil;
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:self.pipeline.deals requiringSecureCoding:YES error:&error];
  if (![data writeToURL:self.archiveURL options:NSDataWritingAtomic error:&error]) NSLog(@"Not saved: %@", error);
}

- (void)applicationDidEnterBackground:(UIApplication *)application { [self save]; }
- (void)applicationWillTerminate:(UIApplication *)application { [self save]; }

@end

int main(int argc, char *argv[]) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
  }
}
