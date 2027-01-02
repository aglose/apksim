// Actions of particles and in archives, the blend modes that Core Graphics lacks, and sounds as the scene's engine renders them.
#import "Check.h"
#import <AVFoundation/AVFoundation.h>

static SKSpriteNode *over(SKBlendMode mode, UIColor *color, CGFloat x) {
  SKSpriteNode *n = [SKSpriteNode spriteNodeWithColor:color size:CGSizeMake(40, 40)];
  n.position = CGPointMake(x, 100), n.blendMode = mode, n.zPosition = 1;
  return n;
}
static SKNode *ground(UIColor *color) {  // y goes up in it, and down in its picture
  SKNode *n = [SKNode node];
  SKSpriteNode *back = [SKSpriteNode spriteNodeWithColor:color size:CGSizeMake(200, 200)];
  back.position = CGPointMake(100, 100), back.zPosition = -1;
  [n addChild:back];
  return n;
}
static UIImage *shot(SKNode *n) {
  SKTexture *t = [stage textureFromNode:n crop:CGRectMake(0, 0, 200, 200)];
  return [UIImage imageWithCGImage:t.CGImage scale:CGImageGetWidth(t.CGImage) / 200. orientation:UIImageOrientationUp];
}
static void blending(void) {
  UIColor *back = [UIColor colorWithRed:.8 green:.4 blue:.2 alpha:1];
  SKNode *s = ground(back);
  SKSpriteNode *clear = [SKSpriteNode spriteNodeWithColor:[UIColor colorWithWhite:1 alpha:.5] size:CGSizeMake(40, 40)];
  clear.position = CGPointMake(170, 100), clear.blendMode = SKBlendModeMultiplyAlpha, clear.zRotation = M_PI_4;
  [s addChild:over(SKBlendModeSubtract, [UIColor colorWithRed:.2 green:.6 blue:0 alpha:1], 30)], [s addChild:over(SKBlendModeMultiplyX2, [UIColor colorWithRed:.5 green:.25 blue:1 alpha:1], 100)], [s addChild:clear];
  UIImage *p = shot(s);
  CHECK(alike(dot(p, 30, 100), [UIColor colorWithRed:.6 green:0 blue:.2 alpha:1]));
  CHECK(alike(dot(p, 100, 100), [UIColor colorWithRed:.8 green:.2 blue:.4 alpha:1]));
  CHECK(alike(dot(p, 65, 100), back) && alike(dot(p, 152, 82), back));  // beside them, and beyond a corner of the turned one
  CGFloat r = 0, g = 0, b = 0, a = 0;
  [dot(p, 170, 100) getRed:&r green:&g blue:&b alpha:&a];
  CHECK(r * a < .5);
}
static void particles(void) {
  SKNode *s = ground(UIColor.blackColor);
  SKEmitterNode *e = [SKEmitterNode new];
  e.particleSize = CGSizeMake(20, 20), e.particleColor = UIColor.whiteColor, e.particleLifetime = 100, e.particleBirthRate = 60, e.numParticlesToEmit = 1, e.position = CGPointMake(50, 100);
  e.particleAction = [SKAction sequence:@[[SKAction group:@[[SKAction moveByX:100 y:0 duration:1], [SKAction colorizeWithColor:UIColor.greenColor colorBlendFactor:1 duration:1]]], [SKAction waitForDuration:1], [SKAction removeFromParent]]];
  [s addChild:e];
  [e advanceSimulationTime:1.5];
  UIImage *p = shot(s);
  CHECK(alike(dot(p, 150, 100), UIColor.greenColor) && alike(dot(p, 50, 100), UIColor.blackColor));
  [e advanceSimulationTime:1];
  CHECK(alike(dot(shot(s), 150, 100), UIColor.blackColor));  // it took itself away
  // An action that does nothing to be seen leaves a row of particles as it is, though the first ones have ended.
  UIImage *rows[2];
  for (int k = 0; k < 2; k++) {
    SKNode *g = ground(UIColor.blackColor);
    SKEmitterNode *row = [SKEmitterNode new];
    row.particleSize = CGSizeMake(6, 6), row.particleColor = UIColor.whiteColor, row.particleLifetime = 1, row.particleBirthRate = 10, row.particleSpeed = 100, row.position = CGPointMake(50, 100);
    if (k) row.particleAction = [SKAction moveByX:0 y:0 duration:100];
    [g addChild:row];
    for (int i = 0; i < 60; i++) [row advanceSimulationTime:.05];
    rows[k] = shot(g);
  }
  int lit = 0, other = 0;
  for (int x = 40; x < 160; x++) { UIColor *a = dot(rows[0], x, 100); lit += alike(a, UIColor.whiteColor), other += !alike(a, dot(rows[1], x, 100)); }
  check(lit > 30 && other < 3, __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%d points are lit, %d are others with an action", lit, other]);
  [e resetSimulation];
  e.particleAction = [SKAction animateWithTextures:@[] timePerFrame:.1], e.numParticlesToEmit = 100;
  [e advanceSimulationTime:3];
  e.particleAction = nil;
  [e advanceSimulationTime:1];
}
static id through(id object, Class kind) {
  NSError *error = nil;
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:object requiringSecureCoding:YES error:&error];
  id r = d ? [NSKeyedUnarchiver unarchivedObjectOfClass:kind fromData:d error:&error] : nil;
  if (error) NSLog(@"%@", error);
  return r;
}
static SKNode *after(SKAction *a, double sec) {  // a sprite that ran it for so long
  SKSpriteNode *n = [SKSpriteNode spriteNodeWithColor:UIColor.redColor size:CGSizeMake(10, 10)];
  SKScene *s = [SKScene sceneWithSize:CGSizeMake(200, 200)];
  SKRenderer *r = [SKRenderer rendererWithDevice:MTLCreateSystemDefaultDevice()];
  r.scene = s;
  [s addChild:n], [r updateAtTime:1], [n runAction:a];
  for (int i = 1; i <= sec * 50; i++) [r updateAtTime:1 + i * .02];
  return n;
}
static void archives(void) {
  UIBezierPath *path = [UIBezierPath bezierPath];
  [path moveToPoint:CGPointZero], [path addLineToPoint:CGPointMake(60, 80)];
  SKAction *move = [SKAction moveByX:30 y:40 duration:1];
  move.timingMode = SKActionTimingEaseIn;
  for (SKAction *a in @[move, move.reversedAction, [SKAction sequence:@[[SKAction moveTo:CGPointMake(5, 6) duration:.2], [SKAction repeatAction:[SKAction rotateByAngle:1 duration:.2] count:3]]],
                        [SKAction group:@[[SKAction fadeAlphaTo:.3 duration:.5], [SKAction resizeToWidth:50 height:20 duration:.5], [SKAction scaleXTo:2 y:3 duration:.4]]],
                        [SKAction followPath:path.CGPath asOffset:YES orientToPath:YES duration:1], [SKAction followPath:path.CGPath asOffset:NO orientToPath:NO speed:50].reversedAction, [SKAction colorizeWithColor:UIColor.blueColor colorBlendFactor:.5 duration:.5]]) {
    SKAction *b = through(a, SKAction.class);
    SKSpriteNode *x = (SKSpriteNode *)after(a, .7), *y = (SKSpriteNode *)after(b, .7);
    check(b && b.duration == a.duration && hypot(x.position.x - y.position.x, x.position.y - y.position.y) < .01 && fabs(x.zRotation - y.zRotation) < .001 && fabs(x.alpha - y.alpha) < .001 && fabs(x.xScale - y.xScale) < .001 &&
          fabs(x.size.width - y.size.width) < .01 && fabs(x.colorBlendFactor - y.colorBlendFactor) < .001, __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"kept, %@ does another thing: %@ %g and %@ %g", a, x, x.alpha, y, y.alpha]);
    CHECK(x.position.x || x.zRotation || x.alpha != 1 || x.colorBlendFactor);
  }
  SKAction *code = through([SKAction sequence:@[[SKAction runBlock:^{ CHECK(NO); }], [SKAction moveByX:5 y:0 duration:0]]], SKAction.class);
  CHECK(after(code, .1).position.x == 5);
  SKAction *deep = [SKAction moveByX:1 y:0 duration:0];
  for (int i = 0; i < 300; i++) deep = [SKAction sequence:@[deep, [SKAction moveByX:1 y:0 duration:0]]];
  NEAR(after(through(deep, SKAction.class), .1).position.x, 301, 1e-6);
  CHECK([SKAction repeatAction:(id _Nonnull)nil count:0].duration == 0);
  SKAction *textures = through([SKAction animateWithTextures:@[[SKTexture textureWithImage:seen(stage)]] timePerFrame:.1], SKAction.class);
  CHECK(((SKSpriteNode *)after(textures, .2)).texture != nil);
}

// ---- Sounds ----
static NSURL *tone(void) {  // a second of 441 Hz
  NSURL *u = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"tone.wav"]];
  uint32_t rate = 44100, bytes = rate * 2, parts[] = {36 + bytes, 16, 1 | 1 << 16, rate, rate * 2, 2 | 16 << 16};
  NSMutableData *d = [NSMutableData dataWithBytes:"RIFF" length:4];
  [d appendBytes:&parts[0] length:4], [d appendBytes:"WAVEfmt " length:8], [d appendBytes:&parts[1] length:20], [d appendBytes:"data" length:4], [d appendBytes:&bytes length:4];
  for (uint32_t i = 0; i < rate; i++) { int16_t v = 16000 * sin(2 * M_PI * 441 * i / rate); [d appendBytes:&v length:2]; }
  [d writeToURL:u atomically:YES];
  return u;
}
static void heard(AVAudioEngine *e, double *left, double *right) {  // how loud the next tenth of a second is
  AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:e.manualRenderingFormat frameCapacity:4410];
  NSError *error = nil;
  *left = *right = 0;
  if ([e renderOffline:4410 toBuffer:b error:&error] != AVAudioEngineManualRenderingStatusSuccess) { NSLog(@"rendering: %@", error); return; }
  for (AVAudioFrameCount i = 0; i < b.frameLength; i++) *left += pow(b.floatChannelData[0][i], 2), *right += pow(b.floatChannelData[1][i], 2);
  *left = sqrt(*left / 4410), *right = sqrt(*right / 4410);
}
static void sounds(void) {
  SKScene *s = [SKScene sceneWithSize:CGSizeMake(200, 200)];
  NSError *error = nil;
  NEED([s.audioEngine enableManualRenderingMode:AVAudioEngineManualRenderingModeOffline format:[[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100 channels:2] maximumFrameCount:4410 error:&error]);
  SKRenderer *r = [SKRenderer rendererWithDevice:MTLCreateSystemDefaultDevice()];
  r.scene = s;
  __block double now = 1, left = 0, right = 0;
  void (^on)(double) = ^(double sec) { for (int i = 0; i < 5; i++) [r updateAtTime:now += sec / 5]; heard(s.audioEngine, &left, &right); [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]]; };  // the loop: a file that has ended is put in again
  SKAudioNode *n = [[SKAudioNode alloc] initWithURL:tone()];
  CHECK(n.avAudioNode && n.positional && n.autoplayLooped);
  n.positional = NO;
  [s addChild:n], [r updateAtTime:now], on(.1);
  CHECK(s.audioEngine.running && left > .1), NEAR(left, right, .01);
  double full = left;
  for (int i = 0; i < 15; i++) on(.01);
  NEAR(left, full, .05);  // it begins again
  [n runAction:[SKAction changeVolumeTo:.5 duration:.1]], on(.2);
  NEAR(left, full / 2, .02);
  [n runAction:[SKAction changeVolumeTo:1 duration:0]], [n runAction:[SKAction changeOcclusionTo:-20 duration:.1]], on(.2);
  NEAR(left, full / 10, .02);
  [n runAction:[SKAction changeOcclusionTo:0 duration:0]], [n runAction:[SKAction stereoPanTo:1 duration:0]], on(.2);
  CHECK(right > .1 && left < .02);
  [n runAction:[SKAction stereoPanTo:0 duration:0]];
  n.positional = YES, n.position = CGPointMake(-60, 0), on(.2);
  CHECK(left > right * 1.5 && right > .01);
  n.position = CGPointZero, [n runAction:[SKAction changeReverbTo:1 duration:0]], on(.2);
  [n runAction:[SKAction stop]], on(.05);
  check(left > .0005, __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"the room is %g loud", left]);  // the room still sounds
  [n runAction:[SKAction changeReverbTo:0 duration:0]];
  [n runAction:[SKAction play]], on(.2), on(.2);
  CHECK(left > .1);
  [n removeFromParent], on(.2), on(.2);
  double rest = left;
  CHECK(rest < .1 && !n.avAudioNode.engine);
  // A node of the app's own.
  __block double phase = 0;
  AVAudioSourceNode *own = [[AVAudioSourceNode alloc] initWithFormat:[[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100 channels:1] renderBlock:^OSStatus(BOOL *silent, const AudioTimeStamp *t, AVAudioFrameCount frames, AudioBufferList *out) {
    for (AVAudioFrameCount i = 0; i < frames; i++) ((float *)out->mBuffers[0].mData)[i] = .5 * sin(phase += .1);
    return noErr;
  }];
  SKAudioNode *made = [[SKAudioNode alloc] initWithAVAudioNode:own];
  [s addChild:made], on(.1);
  CHECK(left > .1 && own.engine == s.audioEngine);
  [made removeFromParent], on(.1);
}
// One that another scene has taken over is none of the first one's business.
static void passed_on(void) {
  SKScene *s[2];
  SKRenderer *r[2];
  for (int k = 0; k < 2; k++) {
    s[k] = [SKScene sceneWithSize:CGSizeMake(200, 200)], r[k] = [SKRenderer rendererWithDevice:MTLCreateSystemDefaultDevice()];
    NEED([s[k].audioEngine enableManualRenderingMode:AVAudioEngineManualRenderingModeOffline format:[[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100 channels:2] maximumFrameCount:4410 error:NULL]);
    r[k].scene = s[k];
  }
  SKAudioNode *n = [[SKAudioNode alloc] initWithURL:tone()];
  n.autoplayLooped = NO;
  [s[0] addChild:n], [n runAction:[SKAction play]], [r[0] updateAtTime:1], [r[0] updateAtTime:1.1];
  CHECK(n.avAudioNode.engine == s[0].audioEngine);
  [n removeFromParent], [s[1] addChild:n], [n runAction:[SKAction play]], [r[1] updateAtTime:1], [r[1] updateAtTime:1.1];
  CHECK(n.avAudioNode.engine == s[1].audioEngine);
  [r[0] updateAtTime:1.2], [r[0] updateAtTime:1.3];
  CHECK(n.avAudioNode.engine == s[1].audioEngine);
}
void more(void) { blending(), particles(), archives(), sounds(), passed_on(); }
