#import "Engine.h"
static int ready;
__attribute__((constructor)) static void start(void) { ready = base_loaded == 1 ? 20 : -1; }  // after its dependency
@implementation EngineCube { double _extra; }
- (double)area { return 6 * [super area]; }
- (NSString *)title { return [BaseName stringByAppendingString:@" cube"].base_shouted; }
@end
int engine_answer(void) { return base_twice(ready + 1); }
