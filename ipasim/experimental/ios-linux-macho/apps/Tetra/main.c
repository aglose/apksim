// The application's entry in C; Objective-C begins at the delegate.
#include <CoreFoundation/CoreFoundation.h>

extern int UIApplicationMain(int argc, char *argv[], CFStringRef principal, CFStringRef delegate);

int main(int argc, char *argv[]) { return UIApplicationMain(argc, argv, NULL, CFSTR("TetraDelegate")); }
