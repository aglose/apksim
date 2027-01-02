#import <UIKit/UIKit.h>

int main(int argc, char *argv[])
{
	NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
	int status = UIApplicationMain(argc, argv, nil, @"BudgetAppDelegate");
	[pool release];
	return status;
}
