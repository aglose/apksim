// Embedded frameworks, one depending on the other, in the form that Xcode before 13 linked (LC_DYLD_INFO, see LDFLAGS).
#import "Engine.h"
#include <dlfcn.h>
static int failed;
#define CHECK(...) do { if (!(__VA_ARGS__)) { failed++; printf("FAIL line %d: %s\n", __LINE__, #__VA_ARGS__); } } while (0)
int main(int argc, char **argv) {
  @autoreleasepool {
    EngineCube *c = [EngineCube new];
    c.side = 2;
    CHECK(c.area == 24);
    CHECK([c.title isEqual:@"BASE CUBE!"]);
    CHECK(base_loaded == 1);
    CHECK(engine_answer() == 42);
    CHECK([NSClassFromString(@"EngineCube") superclass] == [BaseShape class]);
    NSBundle *b = [NSBundle bundleForClass:[EngineCube class]];
    CHECK([b.bundleIdentifier isEqual:@"dev.apksim.checkembedded.Engine"]);
    CHECK([b.bundlePath hasSuffix:@"CheckEmbedded.app/Frameworks/Engine.framework"]);
    CHECK([NSBundle bundleForClass:[NSString class]] != b);
    CHECK([NSBundle bundleWithIdentifier:@"dev.apksim.checkembedded.Base"] != nil);
    CHECK([[NSBundle allFrameworks] containsObject:b]);
    int (*twice)(int) = dlsym(RTLD_DEFAULT, "base_twice");
    CHECK(twice && twice(4) == 8);
    CHECK(dlsym(RTLD_DEFAULT, "not_there") == NULL);
    Dl_info d;
    CHECK(dladdr((void *)base_twice, &d) && strstr(d.dli_fname, "Base.framework/Base") && !strcmp(d.dli_sname, "base_twice"));
    CHECK(dlopen("@rpath/Base.framework/Base", RTLD_NOW) != NULL);
    CHECK(dlopen("Base.framework/Base", RTLD_NOW) == dlopen("@rpath/Base.framework/Base", RTLD_NOW));
    CHECK(dlopen("None.framework/None", RTLD_NOW) == NULL && dlerror() != NULL);
    CHECK(dlopen("@rpath/None.framework/None", RTLD_NOW) == NULL && dlerror() != NULL);
  }
  printf("%s\n", failed ? "failed" : "ok");
  return failed;
}
