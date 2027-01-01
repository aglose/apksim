#import <UIKit/UIKit.h>
#import "NTEAppDelegate.h"

int main(int argc, char *argv[]) {
    NSString *delegateClassName;
    @autoreleasepool {
        delegateClassName = NSStringFromClass([NTEAppDelegate class]);
    }
    return UIApplicationMain(argc, argv, nil, delegateClassName);
}
