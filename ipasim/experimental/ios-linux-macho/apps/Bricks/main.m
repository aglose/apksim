//
//  main.m
//  Bricks
//
//  This target does not use ARC.
//

#import <UIKit/UIKit.h>

int main(int argc, char *argv[])
{
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  int retVal = UIApplicationMain(argc, argv, nil, @"BRAppDelegate");
  [pool release];
  return retVal;
}
