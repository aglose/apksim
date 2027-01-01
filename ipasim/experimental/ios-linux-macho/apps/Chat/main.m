#import "CHAppDelegate.h"

int main(int argc, char *argv[]) {
  NSString *delegateName;
  @autoreleasepool {
    delegateName = NSStringFromClass(CHAppDelegate.class);
  }
  return UIApplicationMain(argc, argv, nil, delegateName);
}
