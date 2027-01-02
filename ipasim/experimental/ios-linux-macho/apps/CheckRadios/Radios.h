#import <UIKit/UIKit.h>
void say(NSString *format, ...);
NSString *why(NSError *e);
NSString *text(NSData *d);
void on(NSString *name, void (^block)(NSString *argument));  // what a link does
void others(UIWindow *window);  // Others.m
