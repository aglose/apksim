// Sound from a node: louder near the listener, and from the side where it is.
#import "SceneKit_Private.h"

@implementation SCNAudioSource {
 @package
  NSURL *_url;
}
+ (instancetype)audioSourceNamed:(NSString *)name { return [[self alloc] initWithFileNamed:name]; }
- (instancetype)init {
  if ((self = [super init])) _positional = YES, _volume = _rate = 1;
  return self;
}
- (instancetype)initWithFileNamed:(NSString *)name { return [self initWithURL:name.length ? [NSBundle.mainBundle URLForResource:name withExtension:nil] : nil]; }
- (instancetype)initWithURL:(NSURL *)url {
  if (!url || (url.isFileURL && ![NSFileManager.defaultManager fileExistsAtPath:url.path])) return nil;
  if ((self = [self init])) _url = [url copy];
  return self;
}
- (void)load {}  // the player reads the file itself
- (void)setReverbBlend:(float)v { _reverbBlend = v; if (v) apx_gap("SceneKit: a sound has no reverberation"); }
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)zone {
  SCNAudioSource *s = [self.class new];
  s->_url = _url, s->_positional = _positional, s->_volume = _volume, s->_rate = _rate, s->_reverbBlend = _reverbBlend, s->_loops = _loops, s->_shouldStream = _shouldStream;
  return s;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) {
    _url = [c decodeObjectOfClass:NSURL.class forKey:@"url"], _positional = [c decodeBoolForKey:@"positional"], _volume = [c decodeFloatForKey:@"volume"];
    _rate = [c decodeFloatForKey:@"rate"], _loops = [c decodeBoolForKey:@"loops"], _shouldStream = [c decodeBoolForKey:@"streams"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_url forKey:@"url"], [c encodeBool:_positional forKey:@"positional"], [c encodeFloat:_volume forKey:@"volume"];
  [c encodeFloat:_rate forKey:@"rate"], [c encodeBool:_loops forKey:@"loops"], [c encodeBool:_shouldStream forKey:@"streams"];
}
@end

@interface SCNAudioPlayer () <AVAudioPlayerDelegate>
@end
@implementation SCNAudioPlayer {
  AVAudioPlayer *_player;
  void (^_ended)(void);
}
- (instancetype)initWithSource:(SCNAudioSource *)source {
  if ((self = [super init])) _audioSource = source;
  return self;
}
- (instancetype)initWithAVAudioNode:(AVAudioNode *)node {
  if ((self = [super init])) _audioNode = node, apx_gap("SceneKit: a sound of an AVAudioNode is not placed in the scene");
  return self;
}
+ (instancetype)audioPlayerWithAVAudioNode:(AVAudioNode *)node { return [[self alloc] initWithAVAudioNode:node]; }
+ (instancetype)audioPlayerWithSource:(SCNAudioSource *)source { return [[self alloc] initWithSource:source]; }
- (void)_apxStart:(void (^)(void))done {
  _ended = [done copy];
  if (!_audioSource) return;
  _player = [[NSClassFromString(@"AVAudioPlayer") alloc] initWithContentsOfURL:_audioSource->_url error:NULL];
  _player.delegate = self, _player.numberOfLoops = _audioSource.loops ? -1 : 0, _player.volume = _audioSource.volume;
  if (_audioSource.rate != 1) _player.enableRate = YES, _player.rate = _audioSource.rate;
  if (_willStartPlayback) _willStartPlayback();
  if (![_player play]) dispatch_async(dispatch_get_main_queue(), ^{ [self _apxOver]; });  // a file that cannot be played has ended
}
- (void)_apxOver {
  void (^ended)(void) = _ended;
  _ended = nil;
  if (!ended) return;
  if (_didFinishPlayback) _didFinishPlayback();
  ended();
}
- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)p successfully:(BOOL)yes { [self _apxOver]; }
- (void)_apxStop { _ended = nil, [_player stop], _player = nil; }
- (void)_apxFrom:(M4)source to:(M4)ear {  // UNDOCUMENTED: as loud as given up to one unit away, then less by the distance
  if (!_player) return;
  float volume = _audioSource.volume, pan = 0;
  if (_audioSource.positional) {
    V3 d = source.columns[3].xyz - ear.columns[3].xyz;
    float far = simd_length(d);
    volume /= fmaxf(1, far);
    if (far > 1e-4f) pan = MIN(1, MAX(-1, simd_dot(d / far, apx_unit(ear.columns[0].xyz, (V3){1, 0, 0}))));
  }
  if (fabsf(_player.volume - volume) > 0.01f) _player.volume = volume;
  if (fabsf(_player.pan - pan) > 0.02f) _player.pan = pan;
}
@end
