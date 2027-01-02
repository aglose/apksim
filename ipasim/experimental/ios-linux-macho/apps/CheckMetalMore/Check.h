// What the files of this app share.
#import <Metal/Metal.h>
#import <UIKit/UIKit.h>
#define CHECK(x) do { if (!(x)) { NSLog(@"FAIL %s:%d %s", __func__, __LINE__, #x); exit(1); } } while (0)
#define NEAR(a, b, by) do { double a_ = (a), b_ = (b); if (!(fabs(a_ - b_) <= (by))) { NSLog(@"FAIL %s:%d %s is %g, not %g", __func__, __LINE__, #a, a_, b_); exit(1); } } while (0)
extern id<MTLDevice> device;
extern id<MTLCommandQueue> queue;
id<MTLTexture> texture(MTLPixelFormat f, NSUInteger w, NSUInteger h);
void finish(id<MTLCommandBuffer> b);  // and that nothing went wrong
void failed(id<MTLCommandBuffer> b);  // and that it did not work
void missing(id object, Protocol *p);
void filters(void);   // filters.m: MetalPerformanceShaders
void four(void), screen(void);  // four.m: Metal 4, ScreenCaptureKit
