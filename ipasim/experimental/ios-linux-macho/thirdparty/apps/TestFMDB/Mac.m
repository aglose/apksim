// Foundation has these on a Mac only, and FMDB's tests, which are a Mac's, use them: a type code between quotes.
#import <Foundation/Foundation.h>
NSString *NSFileTypeForHFSTypeCode(unsigned code) { return [NSString stringWithFormat:@"'%c%c%c%c'", code >> 24, code >> 16 & 255, code >> 8 & 255, code & 255]; }
unsigned NSHFSTypeCodeFromFileType(NSString *type) {
  const char *s = type.UTF8String;
  return strlen(s) == 6 ? (unsigned)s[1] << 24 | (unsigned)s[2] << 16 | (unsigned)s[3] << 8 | (unsigned)s[4] : 0;
}

// The tests keep their files in /private/tmp, which only a Mac has: here that is the app's own tmp.
#import "FMDatabase.h"
#include <objc/runtime.h>
static NSString *mine(NSString *path) {
  return [path hasPrefix:@"/private/tmp/"] ? [NSTemporaryDirectory() stringByAppendingPathComponent:path.lastPathComponent] : path;
}
static void swap(Class c, SEL one, SEL other) { method_exchangeImplementations(class_getInstanceMethod(c, one), class_getInstanceMethod(c, other)); }
@implementation FMDatabase (Here)
+ (void)load { swap(self, @selector(initWithPath:), @selector(here_initWithPath:)); }
- (instancetype)here_initWithPath:(NSString *)path { return [self here_initWithPath:mine(path)]; }
@end
@implementation NSFileManager (Here)
+ (void)load {
  swap(self, @selector(removeItemAtPath:error:), @selector(here_removeItemAtPath:error:));
  swap(self, @selector(copyItemAtPath:toPath:error:), @selector(here_copyItemAtPath:toPath:error:));
}
- (BOOL)here_removeItemAtPath:(NSString *)path error:(NSError **)error { return [self here_removeItemAtPath:mine(path) error:error]; }
- (BOOL)here_copyItemAtPath:(NSString *)from toPath:(NSString *)to error:(NSError **)error { return [self here_copyItemAtPath:mine(from) toPath:mine(to) error:error]; }
@end
