#import <UIKit/UIKit.h>
#import "WXAppDelegate.h"

int main(int argc, char *argv[])
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    int status = UIApplicationMain(argc, argv, nil, NSStringFromClass([WXAppDelegate class]));
    [pool release];
    return status;
}
