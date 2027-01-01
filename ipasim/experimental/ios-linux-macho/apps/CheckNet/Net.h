// What the checks of URL loading share (Net.m, Safety.m).
#import "Check.h"

NSString *env(const char *name);
NSURL *at(NSString *path);  // on server.py's plain HTTP server
BOOL Wait(double seconds, BOOL (^done)(void));

@interface Answer : NSObject
@property(strong) NSData *data;
@property(strong) NSHTTPURLResponse *response;
@property(strong) NSError *error;
@property(readonly) NSString *text;
@property(readonly) id json;
@property BOOL done;
@end
Answer *get(NSURLSession *s, id what);  // a request, a URL or a path of at()
NSMutableURLRequest *request(NSString *path, NSString *method, NSString *body);
NSURLSession *fresh(void);
