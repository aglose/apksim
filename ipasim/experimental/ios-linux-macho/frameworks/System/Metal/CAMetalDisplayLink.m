// A display link that brings a drawable along, and what a layer is told of the light in its pixels.
#import "Metal_Private.h"
#import "QuartzCore_Private.h"
#import <QuartzCore/QuartzCore.h>

@implementation CAEDRMetadata
// The screen has no more than white, so that nothing is mapped: what is brighter is cut, whatever the metadata say.
- (instancetype)_apxNew __attribute__((objc_method_family(init))) { return [super init]; }
+ (BOOL)isAvailable { return NO; }
+ (CAEDRMetadata *)HLGMetadata { return [[self alloc] _apxNew]; }
+ (CAEDRMetadata *)HLGMetadataWithAmbientViewingEnvironment:(NSData *)data { return [[self alloc] _apxNew]; }
+ (CAEDRMetadata *)HDR10MetadataWithDisplayInfo:(NSData *)display contentInfo:(NSData *)content opticalOutputScale:(float)scale { return [[self alloc] _apxNew]; }
+ (CAEDRMetadata *)HDR10MetadataWithMinLuminance:(float)least maxLuminance:(float)most opticalOutputScale:(float)scale { return [[self alloc] _apxNew]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {}
- (instancetype)initWithCoder:(NSCoder *)coder { return [self _apxNew]; }
@end

@interface CAMetalDisplayLinkUpdate () { @package id<CAMetalDrawable> _drawable; CFTimeInterval _targetTimestamp, _targetPresentationTimestamp; }
@end
@implementation CAMetalDisplayLinkUpdate
@synthesize drawable = _drawable, targetTimestamp = _targetTimestamp, targetPresentationTimestamp = _targetPresentationTimestamp;
@end
@interface CAMetalDisplayLink ()
- (void)_apxTick:(CADisplayLink *)link;
@end
@interface ApxMetalTicks : NSObject { @package __weak CAMetalDisplayLink *_whose; CAMetalDisplayLink *_held; }  // held: while it is on a run loop, which keeps it as long
@end
@implementation ApxMetalTicks
- (void)tick:(CADisplayLink *)link { CAMetalDisplayLink *l = _whose; if (l) [l _apxTick:link]; else [link invalidate]; }
@end
@implementation CAMetalDisplayLink {
  CAMetalLayer *_layer;
  CADisplayLink *_link;
  ApxMetalTicks *_ticks;
  BOOL _over;
}
- (instancetype)initWithMetalLayer:(CAMetalLayer *)layer {
  if (!(self = [super init])) return nil;
  ApxMetalTicks *t = [ApxMetalTicks new];
  t->_whose = self, _ticks = t;
  _layer = layer, _preferredFrameLatency = 1, _link = [CADisplayLink displayLinkWithTarget:t selector:@selector(tick:)];  // UNDOCUMENTED: a latency of 1 at first
  return self;
}
- (void)dealloc { [_link invalidate]; }
// "The run loop releases the display link if it no longer associates with any run modes": until then an app need not keep it. A CADisplayLink here is taken
// from all modes at once.
- (void)addToRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
  if (!loop || _over) return;
  _ticks->_held = self;
  [_link addToRunLoop:loop forMode:mode];
}
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
  CAMetalDisplayLink *keep = self;
  [_link removeFromRunLoop:loop forMode:mode];
  keep->_ticks->_held = nil;
}
- (void)invalidate {
  CAMetalDisplayLink *keep = self;
  _over = YES;
  [_link invalidate];
  keep->_ticks->_held = nil;
}
- (BOOL)isPaused { return _link.paused; }
- (void)setPaused:(BOOL)paused { _link.paused = paused; }
- (CAFrameRateRange)preferredFrameRateRange { return _link.preferredFrameRateRange; }
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range { _link.preferredFrameRateRange = range; }
- (void)_apxTick:(CADisplayLink *)link {
  id<CAMetalDisplayLinkDelegate> to = self.delegate;
  if (!to || !_layer._apxHasDrawable) return;  // all are still on their way: this frame is left out, and the thread does not wait
  CAMetalDisplayLinkUpdate *u = [CAMetalDisplayLinkUpdate new];
  if (!(u->_drawable = [_layer nextDrawable])) return;
  u->_targetTimestamp = link.targetTimestamp;
  u->_targetPresentationTimestamp = link.targetTimestamp + link.duration * MAX(_preferredFrameLatency, 1.0f);
  [to metalDisplayLink:self needsUpdate:u];
}
@end
