// The checks of gl-cache-check.sh: native/glcache.m on sources of ANGLE's shape, each launch a process of its own.
//   gl-cache-check LIBGLCACHE.dylib FOLDER            runs them all
//   gl-cache-check LIBGLCACHE.dylib FOLDER APP N...   one launch: compiles shaders N ("N" or "Nr", structs the other way
//                                                     round and other padding numbers), prints "HITS SHARED COMPILED MS FIRST":
//                                                     the ms until ANGLE had all, and how many were compiled at the first function
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <dlfcn.h>
#include <objc/runtime.h>
#include <sys/stat.h>
#include <zlib.h>

static NSString *source(int n, BOOL other) {
  NSString *a = [NSString stringWithFormat:@"struct ANGLE_A%d\n{\n  float4 a;\n  char ANGLE_%d_pad[12];\n};\n\n", n, other ? 2 : 1];
  NSString *b = [NSString stringWithFormat:@"struct ANGLE_B%d\n{\n  float2 b;\n  char ANGLE_%d_pad[8];\n};\n", n, other ? 1 : 2];
  return [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\nconstant bool k [[function_constant(0)]];\n%@%@"
      "fragment float4 main_%d(constant ANGLE_A%d &x [[buffer(0)]], constant ANGLE_B%d &y [[buffer(1)]])\n{\n  return k ? x.a : float4(y.b, %d, 1);\n}\n",
      other ? b : a, other ? a : b, n, n, n, n];
}

// The same question from another library than the one the cache was started for: CoreFoundation's, for the invocation.
static id<MTLLibrary> ask_from_elsewhere(id<MTLDevice> device, NSString *s, NSError **error) {
  SEL sel = @selector(newLibraryWithSource:options:error:);
  NSInvocation *i = [NSInvocation invocationWithMethodSignature:[(id)device methodSignatureForSelector:sel]];
  i.target = device;
  i.selector = sel;
  MTLCompileOptions *none = nil;
  NSError *__autoreleasing failure = nil, *__autoreleasing *to = &failure;
  [i setArgument:&s atIndex:2];
  [i setArgument:&none atIndex:3];
  [i setArgument:&to atIndex:4];
  [i invoke];
  void *library = NULL;
  [i getReturnValue:&library];
  *error = failure;
  return (__bridge_transfer id<MTLLibrary>)library;
}

static NSString *folder;
static const char *lib, *self_path;

static int launch(char **names, int count) {
  void *l = dlopen(lib, RTLD_NOW);
  void (*start)(const char *, const char *, void *) = l ? (void (*)(const char *, const char *, void *))dlsym(l, "glcache_start") : NULL;
  void (*counts)(int *) = l ? (void (*)(int *))dlsym(l, "glcache_counts") : NULL;
  if (!start || !counts) return fprintf(stderr, "%s\n", dlerror()), 3;
  start(folder.UTF8String, names[0], (void *)launch);
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  MTLFunctionConstantValues *k = [MTLFunctionConstantValues new];
  bool yes = true;
  [k setConstantValue:&yes type:MTLDataTypeBool atIndex:0];
  NSMutableArray *libraries = [NSMutableArray new];
  double from = NSProcessInfo.processInfo.systemUptime;
  for (int i = 1; i < count; i++) {
    int bad = names[i][0] == 'x', n = atoi(names[i] + bad);
    NSString *s = source(n, names[i][strlen(names[i]) - 1] == 'r');
    if (bad) s = [s stringByAppendingString:@"not Metal\n"];
    NSError *error = nil;
    id<MTLLibrary> library = [device newLibraryWithSource:s options:nil error:&error];
    if (!library) return fprintf(stderr, "no library for %s: %s\n", names[i], error.description.UTF8String), 4;
    [libraries addObject:@[ library, @(n), @(bad) ]];
  }
  double handed = NSProcessInfo.processInfo.systemUptime - from;
  int c[4], first = -1;
  for (NSArray *a in libraries.reverseObjectEnumerator) {  // the last first: it is compiled before those queued ahead of it
    NSError *error = nil;
    NSString *name = [NSString stringWithFormat:@"main_%@", a[1]];
    id<MTLFunction> f = [a[0] newFunctionWithName:name constantValues:k error:&error];
    if ([a[2] boolValue] && [device newLibraryWithSource:[source([a[1] intValue], NO) stringByAppendingString:@"not Metal\n"] options:nil error:&error] == a[0]) {
      return fprintf(stderr, "%s is refused for good, not compiled again when asked again\n", name.UTF8String), 5;
    }
    if ([a[2] boolValue] ? f || !error : !f || ![f.name isEqual:name] || ![[a[0] functionNames] isEqual:@[ name ]]) {
      return fprintf(stderr, "%s: function %s, error %s\n", name.UTF8String, f.description.UTF8String, error.description.UTF8String), 5;
    }
    if (first < 0) counts(c), first = c[2];
  }
  // Not ANGLE's: untouched, whatever its names, and an error at once when Metal refuses it (gpushader.m reports that).
  NSError *error = nil;
  NSString *agsl = @"constant float START_ANGLE = 1;\nkernel void ANGLE_plain(device float *o [[buffer(0)]]) { *o = START_ANGLE; }\n";
  id<MTLLibrary> plain = ask_from_elsewhere(device, agsl, &error);
  if (![plain.functionNames isEqual:@[ @"ANGLE_plain" ]] || ![NSStringFromClass([(id)plain class]) hasPrefix:@"_MTL"]) return fprintf(stderr, "an AGSL source is a %s\n", object_getClassName(plain)), 6;
  error = nil;
  if (ask_from_elsewhere(device, [agsl stringByAppendingString:@"not Metal\n"], &error) || !error) return fprintf(stderr, "a wrong AGSL source is no error\n"), 6;
  counts(c);
  // Written within a second on a Mac that is not busy. (Not one Metal refused, nor one in a folder it cannot write to.)
  for (int i = 0; i < 300 && c[3]; i++) usleep(100000), counts(c);
  printf("%d %d %d %.0f %d\n", c[0], c[1], c[2], handed * 1000, first);
  return 0;
}

static int failed;
// Runs launches side by side, each "APP N N...", and holds what the first says against [want]. Returns what it said.
static NSString *check(NSString *what, NSArray<NSString *> *launches, NSString *want) {
  NSMutableArray<NSTask *> *tasks = [NSMutableArray new];
  NSPipe *first = nil;
  for (NSString *l in launches) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:@(self_path)];
    t.arguments = [@[ @(lib), folder ] arrayByAddingObjectsFromArray:[l componentsSeparatedByString:@" "]];
    NSPipe *out = [NSPipe pipe];
    t.standardOutput = out;
    if (!first) first = out;
    [t launchAndReturnError:nil];
    [tasks addObject:t];
  }
  NSString *said = [[NSString alloc] initWithData:[first.fileHandleForReading readDataToEndOfFile] encoding:NSUTF8StringEncoding];
  int status = 0;
  for (NSTask *t in tasks) [t waitUntilExit], status |= t.terminationStatus;
  int ok = !status && [said hasPrefix:[want stringByAppendingString:@" "]];
  printf("%s  %s%s\n", ok ? "ok  " : "FAIL", what.UTF8String,
      ok ? "" : [NSString stringWithFormat:@": hits, shared, compiled, ms to hand over, compiled at the first function: %@, not %@; status %d", said, want, status].UTF8String);
  failed |= !ok;
  return said;
}

static NSString *pack(NSString *app) {
  for (NSString *f in [NSFileManager.defaultManager enumeratorAtPath:folder]) {
    if ([f.lastPathComponent isEqual:[app stringByAppendingString:@".pack"]]) return [folder stringByAppendingPathComponent:f];
  }
  return nil;
}

int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc < 3) return 2;
    self_path = argv[0], lib = argv[1], folder = @(argv[2]);
    if (argc > 3) return launch(argv + 3, argc - 3);
    if (!MTLCreateSystemDefaultDevice()) return puts("skipped: no Metal here"), 0;
    NSFileManager *fm = NSFileManager.defaultManager;
    check(@"a first launch compiles", @[ @"app.a 1 2 3 4 5 6" ], @"0 0 6");
    check(@"the next compiles nothing", @[ @"app.a 1 2 3 4 5 6" ], @"6 0 0");
    check(@"structs in another order and other padding numbers are the same shader", @[ @"app.a 1r 2r 3r" ], @"3 0 0");
    check(@"one library for a shader asked for twice at once", @[ @"app.a 7 7r 7" ], @"0 0 1");
    check(@"another app has the first one's", @[ @"app.b 1 2 8" ], @"2 2 1");
    check(@"and keeps them as its own", @[ @"app.b 1 2 8" ], @"3 0 0");
    check(@"a source Metal refuses is an error at its function, not a crash, and is not kept", @[ @"app.a x9 1" ], @"1 0 0");
    // Sources this Mac never compiled: macOS keeps the others, and has them all done before the first function is asked for.
    enum { MANY = 16 };
    int base = 1000 + (int)arc4random_uniform(1 << 30);
    NSString *many = @"app.d";
    for (int i = 0; i < MANY; i++) many = [many stringByAppendingFormat:@" %d", base + i];
    NSString *said = check(@"a first launch of many", @[ many ], [NSString stringWithFormat:@"0 0 %d", MANY]);
    int before = [[said componentsSeparatedByString:@" "].lastObject intValue], ok = before <= MANY * 3 / 4;
    printf("%s  has the library waited for before those asked for ahead of it: %d of %d were compiled\n", ok ? "ok  " : "FAIL", before, MANY);
    failed |= !ok;
    NSData *whole = [NSData dataWithContentsOfFile:pack(@"app.a")];
    [fm removeItemAtPath:pack(@"app.b") error:nil];
    [[whole subdataWithRange:NSMakeRange(0, whole.length / 2)] writeToFile:pack(@"app.a") atomically:YES];
    check(@"a pack cut in half keeps its first half", @[ @"app.a 1 2 3 4 5 6 7" ], @"3 0 4");
    check(@"and is whole again", @[ @"app.a 1 2 3 4 5 6 7" ], @"7 0 0");
    NSMutableData *dirty = [NSMutableData dataWithContentsOfFile:pack(@"app.a")];
    for (NSUInteger i = 100; i < dirty.length; i += dirty.length / 2) ((uint8_t *)dirty.mutableBytes)[i] ^= 0x5a;
    [dirty writeToFile:pack(@"app.a") atomically:YES];
    check(@"changed bytes lose what they were in", @[ @"app.a 1 2 3 4 5 6 7" ], @"5 0 2");
    [[NSMutableData dataWithLength:40] writeToFile:pack(@"app.a") atomically:YES];
    check(@"a pack that is none is empty", @[ @"app.a 1" ], @"0 0 1");
    check(@"launches that save together", @[ @"app.c 20 21", @"app.c 22 23", @"app.c 24 25", @"app.c 26 27" ], @"0 0 2");
    check(@"lose nothing of each other's", @[ @"app.c 20 21 22 23 24 25 26 27" ], @"8 0 0");
    // A pack over its limit keeps what the launch used: here at its end, after others that fill it to the last 8 bytes.
    NSData *real = [NSData dataWithContentsOfFile:pack(@"app.c")];
    NSMutableData *big = [[real subdataWithRange:NSMakeRange(0, 16)] mutableCopy];
    for (int i = 0; i < 16; i++) {
      uint32_t size = i < 15 ? 1 << 20 : (16 << 20) - 8 - 40 - (uint32_t)big.length;
      NSMutableData *entry = [NSMutableData dataWithLength:40 + size];
      uint32_t *e = entry.mutableBytes;
      ((uint8_t *)e)[0] = (uint8_t)i;
      e[8] = size;
      e[9] = (uint32_t)crc32(0, (const uint8_t *)(e + 10), size);
      [big appendData:entry];
    }
    [big appendData:[real subdataWithRange:NSMakeRange(16, real.length - 16)]];
    [big writeToFile:pack(@"app.c") atomically:YES];
    check(@"a pack over its limit is cut", @[ @"app.c 20 21 28" ], @"2 0 1");
    NSUInteger size = [NSData dataWithContentsOfFile:pack(@"app.c")].length;
    if (size > 16 << 20 || size < 10 << 20) printf("FAIL  the cut pack has %lu bytes\n", (unsigned long)size), failed = 1;
    check(@"but not of what was used", @[ @"app.c 20 21 28" ], @"3 0 0");
    NSUInteger left = 0;
    for (NSString *f in [fm enumeratorAtPath:folder]) left += [f hasSuffix:@".tmp"];
    if (left) printf("FAIL  %lu temporary files left\n", (unsigned long)left), failed = 1;
    chmod(pack(@"app.a").stringByDeletingLastPathComponent.fileSystemRepresentation, 0500);
    check(@"a folder it cannot write to", @[ @"app.a 1 30" ], @"1 0 1");
    chmod(pack(@"app.a").stringByDeletingLastPathComponent.fileSystemRepresentation, 0700);
    return failed;
  }
}
