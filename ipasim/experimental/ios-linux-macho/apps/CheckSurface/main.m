// IOSurface: its numbers and its use by the processor, by Core Video, by Metal and as the contents of layers. The last view presents its
// surfaces as Flutter's own Metal layer does: they become contents as soon as the command buffer that fills them is scheduled.
#import <CoreVideo/CoreVideo.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#import <UIKit/UIKit.h>

#define CHECK(x) do { if (!(x)) { NSLog(@"FAIL %s:%d %s", __func__, __LINE__, #x); exit(1); } } while (0)
#define ID(x) ((__bridge id)(x))

static NSDictionary *shape(int width, int height, OSType format, int bytes) {
  return @{ID(kIOSurfaceWidth): @(width), ID(kIOSurfaceHeight): @(height), ID(kIOSurfacePixelFormat): @(format), ID(kIOSurfaceBytesPerElement): @(bytes)};
}
static IOSurface *filled(int width, int height, uint32_t (^at)(int, int)) {
  IOSurface *s = [[IOSurface alloc] initWithProperties:shape(width, height, kCVPixelFormatType_32BGRA, 4)];
  CHECK(s && ![s lockWithOptions:0 seed:NULL]);
  for (int y = 0; y < height; y++) for (int x = 0; x < width; x++) ((uint32_t *)((char *)s.baseAddress + y * s.bytesPerRow))[x] = at(x, y);
  CHECK(![s unlockWithOptions:0 seed:NULL]);
  return s;
}

static IOSurfaceID one(IOSurfaceRef s) {
  CHECK(s && IOSurfaceGetWidth(s) == 30 && IOSurfaceGetHeight(s) == 20 && IOSurfaceGetPixelFormat(s) == 'BGRA' && IOSurfaceGetBytesPerElement(s) == 4);
  size_t row = IOSurfaceGetBytesPerRow(s);
  CHECK(row >= 120 && row == IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, 120) && !(row % IOSurfaceGetPropertyAlignment(kIOSurfaceBytesPerRow)));
  CHECK(IOSurfaceGetAllocSize(s) >= 20 * row && IOSurfaceGetPlaneCount(s) == 0 && IOSurfaceGetElementWidth(s) == 1 && IOSurfaceGetElementHeight(s) == 1);
  CHECK(IOSurfaceAlignProperty(kIOSurfaceWidth, 33) == 33 && IOSurfaceGetPropertyAlignment(kIOSurfaceWidth) == 1);
  CHECK(IOSurfaceGetPropertyMaximum(kIOSurfaceWidth) >= 4096 && !IOSurfaceGetPropertyMaximum(kIOSurfacePixelFormat));
  CHECK(CFGetTypeID(s) == IOSurfaceGetTypeID() && [ID(s) isKindOfClass:IOSurface.class]);
  // Seeds: only an unlock after writing makes a new one.
  uint32_t a = 0, b = 0;
  uint8_t *p = IOSurfaceGetBaseAddress(s);
  CHECK(!IOSurfaceLock(s, 0, &a) && p && !p[0] && !p[19 * row + 119]);
  p[19 * row + 119] = 7;
  CHECK(!IOSurfaceUnlock(s, 0, &b) && b == a + 1 && IOSurfaceGetSeed(s) == b);
  CHECK(!IOSurfaceLock(s, kIOSurfaceLockReadOnly, &a) && a == b && !IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, &a) && a == b);
  // Values.
  CHECK(!IOSurfaceCopyValue(s, kIOSurfaceColorSpace) && !IOSurfaceCopyAllValues(s));
  IOSurfaceSetValue(s, kIOSurfaceColorSpace, kCGColorSpaceSRGB);
  IOSurfaceSetValues(s, (__bridge CFDictionaryRef)@{@"own": @[@1, @2]});
  CHECK([CFBridgingRelease(IOSurfaceCopyValue(s, kIOSurfaceColorSpace)) isEqual:ID(kCGColorSpaceSRGB)] && [[ID(s) allAttachments] count] == 2);
  IOSurfaceRemoveValue(s, kIOSurfaceColorSpace);
  CHECK([[ID(s) attachmentForKey:@"own"] count] == 2 && ![ID(s) attachmentForKey:ID(kIOSurfaceColorSpace)]);
  IOSurfaceRemoveAllValues(s);
  CHECK(![ID(s) allAttachments]);
  // Uses, numbers, and one that is gone.
  IOSurfaceIncrementUseCount(s);
  CHECK(IOSurfaceIsInUse(s) && IOSurfaceGetUseCount(s) == 1);
  IOSurfaceDecrementUseCount(s);
  CHECK(!IOSurfaceIsInUse(s));
  uint32_t old = 9;
  CHECK(!IOSurfaceSetPurgeable(s, kIOSurfacePurgeableVolatile, &old) && old == kIOSurfacePurgeableNonVolatile);
  CHECK(!IOSurfaceSetPurgeable(s, kIOSurfacePurgeableKeepCurrent, &old) && old == kIOSurfacePurgeableVolatile);
  IOSurfaceID number = IOSurfaceGetID(s);
  IOSurfaceRef same = IOSurfaceLookup(number);
  CHECK(number && same == s);
  CFRelease(same);
  return number;
}
static void numbers(void) {
  IOSurfaceRef s = IOSurfaceCreate((__bridge CFDictionaryRef)shape(30, 20, 'BGRA', 4));
  IOSurfaceID number;
  @autoreleasepool { number = one(s); }
  CFRelease(s);
  CHECK(!IOSurfaceLookup(number));

  // Planes: one after the other, or where they are told to be.
  NSDictionary *(^plane)(int, int, int) = ^(int w, int h, int each) {
    return @{ID(kIOSurfacePlaneWidth): @(w), ID(kIOSurfacePlaneHeight): @(h), ID(kIOSurfacePlaneBytesPerElement): @(each)};
  };
  NSMutableDictionary *d = [shape(64, 32, '420f', 1) mutableCopy];
  d[ID(kIOSurfacePlaneInfo)] = @[plane(64, 32, 1), plane(32, 16, 2)];
  IOSurface *planar = [[IOSurface alloc] initWithProperties:d];
  CHECK(planar.planeCount == 2 && [planar widthOfPlaneAtIndex:1] == 32 && [planar heightOfPlaneAtIndex:1] == 16 && [planar bytesPerElementOfPlaneAtIndex:1] == 2);
  char *first = [planar baseAddressOfPlaneAtIndex:0], *second = [planar baseAddressOfPlaneAtIndex:1];
  CHECK(second >= first + 32 * [planar bytesPerRowOfPlaneAtIndex:0] && second + 16 * [planar bytesPerRowOfPlaneAtIndex:1] <= (char *)planar.baseAddress + planar.allocationSize);
  // What cannot be.
  d[ID(kIOSurfacePlaneInfo)] = @[];
  CHECK(![[IOSurface alloc] initWithProperties:d] && ![[IOSurface alloc] initWithProperties:@{}]);
  NSMutableDictionary *small = [shape(30, 20, 'BGRA', 4) mutableCopy];
  small[ID(kIOSurfaceAllocSize)] = @100;
  CHECK(![[IOSurface alloc] initWithProperties:small]);
  small[ID(kIOSurfaceAllocSize)] = nil, small[ID(kIOSurfaceBytesPerRow)] = @64;
  CHECK(![[IOSurface alloc] initWithProperties:small]);
  small[ID(kIOSurfaceBytesPerRow)] = @(1ull << 32), small[ID(kIOSurfaceHeight)] = @(1ull << 32);
  CHECK(![[IOSurface alloc] initWithProperties:small]);
  CHECK([[IOSurface alloc] initWithProperties:@{IOSurfacePropertyKeyAllocSize: @5000}].allocationSize >= 5000);
}

static void buffers(void) {
  CVPixelBufferRef b = NULL, over = NULL;
  CHECK(!CVPixelBufferCreate(NULL, 30, 20, 'BGRA', NULL, &b) && !CVPixelBufferGetIOSurface(b));
  CVPixelBufferRelease(b);
  CFDictionaryRef wanted = (__bridge CFDictionaryRef)@{ID(kCVPixelBufferIOSurfacePropertiesKey): @{}};
  CHECK(!CVPixelBufferCreate(NULL, 30, 20, 'BGRA', wanted, &b));
  IOSurfaceRef s = CVPixelBufferGetIOSurface(b);
  CHECK(s && IOSurfaceGetWidth(s) == 30 && IOSurfaceGetPixelFormat(s) == 'BGRA' && IOSurfaceGetBaseAddress(s) == CVPixelBufferGetBaseAddress(b));
  CHECK(IOSurfaceGetBytesPerRow(s) == CVPixelBufferGetBytesPerRow(b));
  uint32_t seed = IOSurfaceGetSeed(s);
  CHECK(!CVPixelBufferLockBaseAddress(b, 0) && !CVPixelBufferUnlockBaseAddress(b, 0) && IOSurfaceGetSeed(s) == seed + 1);
  CHECK(!CVPixelBufferCreateWithIOSurface(NULL, s, NULL, &over) && CVPixelBufferGetIOSurface(over) == s && CVPixelBufferGetBaseAddress(over) == CVPixelBufferGetBaseAddress(b));
  CVPixelBufferRelease(b);
  memset(CVPixelBufferGetBaseAddress(over), 1, 20 * CVPixelBufferGetBytesPerRow(over));  // it keeps the surface
  CHECK(CVPixelBufferGetWidth(over) == 30 && CVPixelBufferGetHeight(over) == 20 && CVPixelBufferGetPixelFormatType(over) == 'BGRA' && !CVPixelBufferIsPlanar(over));
  CVPixelBufferRelease(over);
  CHECK(!CVPixelBufferCreate(NULL, 33, 17, '420f', wanted, &b));
  s = CVPixelBufferGetIOSurface(b);
  CHECK(IOSurfaceGetPlaneCount(s) == 2 && IOSurfaceGetBytesPerElementOfPlane(s, 1) == 2 && IOSurfaceGetWidthOfPlane(s, 1) == 17);
  CVPlanarPixelBufferInfo_YCbCrBiPlanar *info = CVPixelBufferGetBaseAddress(b);
  for (size_t i = 0; i < 2; i++) CHECK(IOSurfaceGetBaseAddressOfPlane(s, i) == CVPixelBufferGetBaseAddressOfPlane(b, i));
  CHECK((char *)info + CFSwapInt32BigToHost((uint32_t)info->componentInfoCbCr.offset) == IOSurfaceGetBaseAddressOfPlane(s, 1));
  CVPixelBufferRelease(b);
}

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLTexture> over(IOSurface *s, MTLPixelFormat format, NSUInteger plane) {
  IOSurfaceRef c = (__bridge IOSurfaceRef)s;
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:IOSurfaceGetWidthOfPlane(c, plane) height:IOSurfaceGetHeightOfPlane(c, plane) mipmapped:NO];
  d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
  return [device newTextureWithDescriptor:d iosurface:c plane:plane];
}
static id<MTLCommandBuffer> clear(id<MTLTexture> t, MTLClearColor color) {
  MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
  pass.colorAttachments[0].texture = t;
  pass.colorAttachments[0].loadAction = MTLLoadActionClear;
  pass.colorAttachments[0].storeAction = MTLStoreActionStore;
  pass.colorAttachments[0].clearColor = color;
  id<MTLCommandBuffer> b = [queue commandBuffer];
  [[b renderCommandEncoderWithDescriptor:pass] endEncoding];
  return b;
}
static void textures(void) {
  IOSurface *s = filled(8, 4, ^uint32_t(int x, int y) { return (uint32_t)(y * 16 + x); });
  id<MTLTexture> t = over(s, MTLPixelFormatBGRA8Unorm, 0);
  CHECK(t.width == 8 && t.height == 4 && t.iosurface == (__bridge IOSurfaceRef)s && t.iosurfacePlane == 0 && ![device newTextureWithDescriptor:[MTLTextureDescriptor new]].iosurface);
  uint32_t one = 0;
  [t getBytes:&one bytesPerRow:32 fromRegion:MTLRegionMake2D(5, 3, 1, 1) mipmapLevel:0];
  CHECK(one == 3 * 16 + 5);
  // Whoever locks waits for Metal, and does not have to when he says so. An event holds the work back until it was seen.
  id<MTLSharedEvent> event = [device newSharedEvent];
  id<MTLCommandBuffer> b = clear(t, MTLClearColorMake(1, 0, 0, 1)), before = [queue commandBuffer];
  CHECK(![s lockWithOptions:kIOSurfaceLockAvoidSync seed:NULL] && ![s unlockWithOptions:0 seed:NULL]);  // nothing was committed yet
  [before encodeWaitForEvent:event value:1];
  [before commit];
  [b commit];
  CHECK([s lockWithOptions:kIOSurfaceLockAvoidSync seed:NULL]);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_global_queue(0, 0), ^{ event.signaledValue = 1; });
  CHECK(![s lockWithOptions:kIOSurfaceLockReadOnly seed:NULL] && *(uint32_t *)s.baseAddress == 0xffff0000 && event.signaledValue == 1);
  CHECK(![s unlockWithOptions:kIOSurfaceLockReadOnly seed:NULL]);
  // Planes as textures.
  NSMutableDictionary *d = [shape(16, 8, '420f', 1) mutableCopy];
  d[ID(kIOSurfacePlaneInfo)] = @[@{ID(kIOSurfacePlaneWidth): @16, ID(kIOSurfacePlaneHeight): @8, ID(kIOSurfacePlaneBytesPerElement): @1},
                                 @{ID(kIOSurfacePlaneWidth): @8, ID(kIOSurfacePlaneHeight): @4, ID(kIOSurfacePlaneBytesPerElement): @2}];
  IOSurface *planar = [[IOSurface alloc] initWithProperties:d];
  id<MTLTexture> chroma = over(planar, MTLPixelFormatRG8Unorm, 1);
  CHECK(chroma.iosurfacePlane == 1);
  b = clear(chroma, MTLClearColorMake(0, 1, 0, 1));
  [b commit];
  [b waitUntilCompleted];
  uint8_t *p = [planar baseAddressOfPlaneAtIndex:1];
  CHECK(p[0] == 0 && p[1] == 255 && !((uint8_t *)[planar baseAddressOfPlaneAtIndex:0])[0]);
}

@interface Own : UIView
@end
@implementation Own {
  IOSurface *_surface[3];
  id<MTLTexture> _texture[3];
  int _next;
}
- (void)present:(MTLClearColor)color {
  int i = _next++ % 3;
  if (!_surface[i]) {
    _surface[i] = [[IOSurface alloc] initWithProperties:shape(900, 900, 'BGRA', 4)];
    _texture[i] = over(_surface[i], MTLPixelFormatBGRA8Unorm, 0);
  }
  id<MTLCommandBuffer> b = clear(_texture[i], color);
  [b commit];
  [b waitUntilScheduled];
  [self.layer setNeedsDisplay];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.layer.contents = _surface[i];
  [CATransaction commit];
  CHECK(_surface[i].isInUse && !_surface[(i + 1) % 3].isInUse);
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate {
  Own *_own;
  int _count;
}
- (void)next:(UIButton *)b {
  static const MTLClearColor colors[] = {{1, 0, 0, 1}, {0, 1, 0, 1}, {0, 0, 1, 1}, {1, 1, 0, 1}};
  [_own present:colors[_count++ % 4]];
}
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  numbers();
  buffers();
  device = MTLCreateSystemDefaultDevice();
  queue = [device newCommandQueue];
  textures();
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  UIView *root = self.window.rootViewController.view;
  root.backgroundColor = UIColor.whiteColor;
  UIView *(^add)(int, NSString *, UIView *) = ^(int i, NSString *name, UIView *v) {
    v.frame = CGRectMake(20 + i % 3 * 120, 160 + i / 3 * 120, 100, 100);
    v.isAccessibilityElement = YES;
    v.accessibilityLabel = name;
    [root addSubview:v];
    return v;
  };
  // Red above blue; half of green, seen through; numbers of 16 bits; the way that Flutter presents.
  add(0, @"two colours", [UIView new]).layer.contents = filled(10, 10, ^uint32_t(int x, int y) { return y < 5 ? 0xffff0000 : 0xff0000ff; });
  add(1, @"half", [UIView new]).layer.contents = filled(10, 10, ^uint32_t(int x, int y) { return 0x80008000; });
  IOSurface *halves = [[IOSurface alloc] initWithProperties:shape(4, 4, kCVPixelFormatType_64RGBAHalf, 8)];
  for (int i = 0; i < 16; i++) memcpy((char *)halves.baseAddress + i / 4 * halves.bytesPerRow + i % 4 * 8, (uint16_t[]){0x3c00, 0x3800, 0, 0x3c00}, 8);
  add(2, @"halves", [UIView new]).layer.contents = halves;
  _own = (Own *)add(3, @"own", [Own new]);
  // A clipped, fading parent creates a group whose origin differs from the screen.
  // The left half of the glass must still sample red and the right half blue.
  UIView *group = add(4, @"group glass", [UIView new]);
  group.clipsToBounds = YES;
  group.alpha = 0.5;
  group.backgroundColor = UIColor.blueColor;
  UIView *left = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 50, 100)];
  left.backgroundColor = UIColor.redColor;
  [group addSubview:left];
  UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:[UIGlassEffect effectWithStyle:UIGlassEffectStyleClear]];
  glass.frame = group.bounds;
  [group addSubview:glass];
  UIView *material = add(5, @"material", [UIView new]);
  material.backgroundColor = UIColor.blackColor;
  UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialLight]];
  blur.frame = material.bounds;
  [material addSubview:blur];
  // Here the colour is outside the offscreen group, and only the effect fades.
  UIView *black = add(6, @"fading material", [UIView new]);
  black.backgroundColor = UIColor.blackColor;
  UIVisualEffectView *fade = [[UIVisualEffectView alloc] initWithEffect:blur.effect];
  fade.frame = black.bounds;
  fade.alpha = 0.5;
  [black addSubview:fade];
  UIView *red = add(7, @"fading glass", [UIView new]);
  red.backgroundColor = UIColor.redColor;
  UIVisualEffectView *pane = [[UIVisualEffectView alloc] initWithEffect:glass.effect];
  pane.frame = red.bounds;
  pane.alpha = 0.5;
  [red addSubview:pane];
  UIView *masked = add(8, @"masked material", [UIView new]);
  masked.backgroundColor = UIColor.blackColor;
  UIVisualEffectView *cut = [[UIVisualEffectView alloc] initWithEffect:blur.effect];
  cut.frame = masked.bounds;
  UIView *mask = [[UIView alloc] initWithFrame:CGRectInset(cut.bounds, 10, 10)];
  mask.backgroundColor = UIColor.whiteColor;
  cut.maskView = mask;
  [masked addSubview:cut];
  UIView *tilted = add(9, @"tilted material", [UIView new]);
  tilted.backgroundColor = UIColor.blackColor;
  UIVisualEffectView *turn = [[UIVisualEffectView alloc] initWithEffect:blur.effect];
  turn.frame = tilted.bounds;
  CATransform3D t = CATransform3DIdentity;
  t.m14 = 0.001;
  turn.layer.transform = t;
  [tilted addSubview:turn];
  add(10, @"material snapshot", [blur snapshotViewAfterScreenUpdates:YES]);
  UIBackgroundExtensionView *echo = [UIBackgroundExtensionView new];
  add(11, @"reflected material", echo);
  echo.automaticallyPlacesContentView = NO;
  UIView *picture = [[UIView alloc] initWithFrame:CGRectInset(echo.bounds, 15, 15)];
  picture.backgroundColor = UIColor.blackColor;
  UIVisualEffectView *reflected = [[UIVisualEffectView alloc] initWithEffect:blur.effect];
  reflected.frame = picture.bounds;
  [picture addSubview:reflected];
  echo.contentView = picture;
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setTitle:@"Next" forState:UIControlStateNormal];
  b.frame = CGRectMake(20, 100, 80, 40);
  [b addTarget:self action:@selector(next:) forControlEvents:UIControlEventTouchUpInside];
  [root addSubview:b];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 60, 200, 24)];
  l.text = @"Checks passed";
  [root addSubview:l];
  [self.window makeKeyAndVisible];
  [self next:nil];
  return YES;
}
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); } }
