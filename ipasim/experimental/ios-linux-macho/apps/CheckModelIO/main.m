// Models: the shapes that Model I/O makes, what it does with meshes, the files it reads and writes, and what Metal's and SceneKit's kits take over from it.
#import "Check.h"

static int passed, failed;
void check(BOOL ok, const char *file, int line, NSString *what) {
  if (ok) passed++;
  else failed++, NSLog(@"FAIL %s:%d: %@", file, line, what);
}
NSURL *own(NSString *name) { return [NSBundle.mainBundle URLForResource:name withExtension:nil]; }
NSURL *file(NSString *name, id contents) {
  NSURL *u = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
  [NSFileManager.defaultManager removeItemAtURL:u error:NULL];
  if (contents) [[contents isKindOfClass:NSString.class] ? [contents dataUsingEncoding:NSUTF8StringEncoding] : contents writeToURL:u atomically:YES];
  return u;
}
MDLMesh *first(MDLAsset *a) { return (MDLMesh *)[a childObjectsOfClass:MDLMesh.class].firstObject; }
V4 value(MDLMesh *m, NSString *attribute, NSUInteger i) {
  MDLVertexAttributeData *d = [m vertexAttributeDataForAttributeNamed:attribute asFormat:MDLVertexFormatFloat4];
  V4 v = {NAN, NAN, NAN, NAN};
  if (d && i < m.vertexCount) memcpy(&v, (char *)d.dataStart + i * d.stride, 16);
  return v;
}
uint32_t indexAt(MDLSubmesh *s, NSUInteger i) {
  const void *p = s.indexBuffer.map.bytes;
  return i >= s.indexCount ? UINT32_MAX : s.indexType == MDLIndexBitDepthUInt8 ? ((const uint8_t *)p)[i] : s.indexType == MDLIndexBitDepthUInt16 ? ((const uint16_t *)p)[i] : ((const uint32_t *)p)[i];
}
double volume(MDLMesh *m, double *area, double *agree) {
  MDLVertexAttributeData *p = [m vertexAttributeDataForAttributeNamed:MDLVertexAttributePosition asFormat:MDLVertexFormatFloat4], *n = [m vertexAttributeDataForAttributeNamed:MDLVertexAttributeNormal asFormat:MDLVertexFormatFloat4];
  if (!p) return NAN;
  double sum = 0, all = 0, least = 1;
  for (MDLSubmesh *whole in m.submeshes) {
    MDLSubmesh *s = [[MDLSubmesh alloc] initWithMDLSubmesh:whole indexType:MDLIndexBitDepthUInt32 geometryType:MDLGeometryTypeTriangles];
    const uint32_t *i = s.indexBuffer.map.bytes;
    for (NSUInteger t = 0; t + 2 < s.indexCount; t += 3) {
      V4 v[3], w[3] = {0};
      for (int k = 0; k < 3; k++) {
        if (i[t + k] >= m.vertexCount) return NAN;
        memcpy(&v[k], (char *)p.dataStart + i[t + k] * p.stride, 16);
        if (n) memcpy(&w[k], (char *)n.dataStart + i[t + k] * n.stride, 16);
      }
      V3 c = simd_cross(v[1].xyz - v[0].xyz, v[2].xyz - v[0].xyz);
      double l = simd_length(c);
      sum += simd_dot(v[0].xyz, c) / 6, all += l / 2;
      if (l > 1e-7) for (int k = 0; k < 3; k++) least = MIN(least, simd_dot(c, w[k].xyz) / l);
    }
  }
  if (area) *area = all;
  if (agree) *agree = least;
  return sum;
}
@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  self.window = [UIWindow new];
  self.window.rootViewController = [UIViewController new];
  [self.window makeKeyAndVisible];
  dispatch_async(dispatch_get_main_queue(), ^{
    void (*all[])(void) = {values, shapes, meshes, files, looks, metal, scenes};
    const char *only = getenv("CHECK_PART");  // one of them, while working on it
    for (int i = 0; i < 7; i++) {
      if (only && atoi(only) != i) continue;
      NSDate *from = NSDate.date;
      @autoreleasepool { all[i](); }
      NSLog(@"part %d took %.1f s", i, -from.timeIntervalSinceNow);
    }
    NSLog(@"CheckModelIO: %d passed, %d failed", passed, failed);
  });
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
