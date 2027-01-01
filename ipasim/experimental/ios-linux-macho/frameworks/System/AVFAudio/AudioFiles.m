// AVAudioFile over AudioToolbox's ExtAudioFile.
#import <AVFAudio/AVFAudio.h>
#import <AVFoundation/AVConstants.h>
#import <AudioToolbox/AudioToolbox.h>
#import "AVFAudio_Private.h"

static BOOL failed(OSStatus status, NSError **error) {  // UNDOCUMENTED: the domain
  if (status && error) *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil];
  return status != 0;
}

@implementation AVAudioFile {
  ExtAudioFileRef _file;
  BOOL _writes;
}
- (void)dealloc { [self close]; }
- (BOOL)_apxProcess:(AVAudioCommonFormat)common interleaved:(BOOL)interleaved error:(NSError **)error {  // the format of its buffers
  AudioStreamBasicDescription a = {0};
  UInt32 size = sizeof a;
  if (failed(ExtAudioFileGetProperty(_file, kExtAudioFileProperty_FileDataFormat, &size, &a), error)) return NO;
  _fileFormat = [[AVAudioFormat alloc] initWithStreamDescription:&a];
  _processingFormat = [[AVAudioFormat alloc] initWithCommonFormat:common sampleRate:a.mSampleRate channels:a.mChannelsPerFrame interleaved:interleaved];
  if (!_fileFormat || !_processingFormat) return !failed(kAudioFileUnsupportedDataFormatError, error);
  return !failed(ExtAudioFileSetProperty(_file, kExtAudioFileProperty_ClientDataFormat, sizeof a, _processingFormat.streamDescription), error);
}
- (instancetype)initForReading:(NSURL *)url error:(NSError **)error {
  return [self initForReading:url commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:error];
}
- (instancetype)initForReading:(NSURL *)url commonFormat:(AVAudioCommonFormat)common interleaved:(BOOL)interleaved error:(NSError **)error {
  if (!(self = [super init])) return nil;
  _url = url;
  if (failed(ExtAudioFileOpenURL((__bridge CFURLRef)url, &_file), error) || ![self _apxProcess:common interleaved:interleaved error:error]) return nil;
  return self;
}
- (instancetype)initForWriting:(NSURL *)url settings:(NSDictionary *)settings error:(NSError **)error {
  return [self initForWriting:url settings:settings commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:error];
}
- (instancetype)initForWriting:(NSURL *)url settings:(NSDictionary *)settings commonFormat:(AVAudioCommonFormat)common interleaved:(BOOL)interleaved error:(NSError **)error {
  if (!(self = [super init])) return nil;
  _url = url;
  _writes = YES;
  NSDictionary *types = @{@"wav":@(kAudioFileWAVEType), @"wave":@(kAudioFileWAVEType), @"aif":@(kAudioFileAIFFType), @"aiff":@(kAudioFileAIFFType), @"aifc":@(kAudioFileAIFCType),
                          @"caf":@(kAudioFileCAFType), @"m4a":@(kAudioFileM4AType), @"mp4":@(kAudioFileMPEG4Type), @"aac":@(kAudioFileAAC_ADTSType), @"mp3":@(kAudioFileMP3Type),
                          @"flac":@(kAudioFileFLACType)};
  NSNumber *kind = settings[AVAudioFileTypeKey] ?: types[url.pathExtension.lowercaseString] ?: @(kAudioFileCAFType);  // UNDOCUMENTED: what an unknown extension means
  AudioFileTypeID type = kind.unsignedIntValue;
  UInt32 bits = [settings[AVLinearPCMBitDepthKey] unsignedIntValue], channels = [settings[AVNumberOfChannelsKey] unsignedIntValue];
  AudioStreamBasicDescription a = {.mSampleRate = [settings[AVSampleRateKey] doubleValue], .mFormatID = [settings[AVFormatIDKey] unsignedIntValue], .mChannelsPerFrame = channels};
  if (!a.mFormatID) a.mFormatID = kAudioFormatLinearPCM;  // UNDOCUMENTED, as what is taken for the others that are missing
  if (a.mFormatID == kAudioFormatLinearPCM) {
    BOOL real = [settings[AVLinearPCMIsFloatKey] boolValue], big = [settings[AVLinearPCMIsBigEndianKey] boolValue];
    if (!bits) bits = real ? 32 : 16;
    if (!channels) channels = a.mChannelsPerFrame = 2;
    if (a.mSampleRate <= 0) a.mSampleRate = 44100;
    if (channels > 64 || bits > 64) return failed(kAudioFileUnsupportedDataFormatError, error) ? nil : self;
    // A file has its own order of bytes, whatever the settings say; those of AVAudioFormat are for memory.
    if (type == kAudioFileWAVEType) big = NO;
    if (type == kAudioFileAIFFType || (type == kAudioFileAIFCType && (real || bits != 16))) big = YES;
    a.mFramesPerPacket = 1;
    a.mBitsPerChannel = bits;
    a.mBytesPerFrame = a.mBytesPerPacket = bits / 8 * channels;
    a.mFormatFlags = kAudioFormatFlagIsPacked | (real ? kAudioFormatFlagIsFloat : bits == 8 && type == kAudioFileWAVEType ? 0 : kAudioFormatFlagIsSignedInteger) |
                     (big ? kAudioFormatFlagIsBigEndian : 0);
  }
  if (failed(ExtAudioFileCreateWithURL((__bridge CFURLRef)url, type, &a, NULL, kAudioFileFlags_EraseFile, &_file), error) ||
      ![self _apxProcess:common interleaved:interleaved error:error]) return nil;
  return self;
}
- (void)close {
  @synchronized (self) {
    if (_file && ExtAudioFileDispose(_file)) apx_gap("AVAudioFile: a file could not be written to its end");
    _file = NULL;
  }
}
- (BOOL)isOpen { @synchronized (self) { return _file != NULL; } }
- (AVAudioFramePosition)length {
  SInt64 n = 0;
  UInt32 size = sizeof n;
  @synchronized (self) { if (_file) ExtAudioFileGetProperty(_file, kExtAudioFileProperty_FileLengthFrames, &size, &n); }
  return n;
}
- (AVAudioFramePosition)framePosition {
  SInt64 at = 0;
  @synchronized (self) { if (_file) ExtAudioFileTell(_file, &at); }
  return at;
}
- (void)setFramePosition:(AVAudioFramePosition)at {
  @synchronized (self) { if (_file) ExtAudioFileSeek(_file, _writes ? at : MAX(0, MIN(at, self.length))); }  // UNDOCUMENTED: what happens with one outside of the file
}
- (BOOL)readIntoBuffer:(AVAudioPCMBuffer *)buffer error:(NSError **)error { return [self readIntoBuffer:buffer frameCount:buffer.frameCapacity error:error]; }
- (BOOL)readIntoBuffer:(AVAudioPCMBuffer *)buffer frameCount:(AVAudioFrameCount)frames error:(NSError **)error {
  UInt32 n = MIN(frames, buffer.frameCapacity);
  OSStatus status = kAudio_ParamError;
  @synchronized (self) {
    if (!_file) status = kAudio_FileNotFoundError;
    else if ([buffer.format isEqual:_processingFormat]) status = ExtAudioFileRead(_file, &n, buffer.mutableAudioBufferList);
  }
  [buffer _apxFull];
  buffer.frameLength = status ? 0 : n;  // UNDOCUMENTED: that nothing at the end is no error
  return !failed(status, error);
}
- (BOOL)writeFromBuffer:(const AVAudioPCMBuffer *)buffer error:(NSError **)error {
  OSStatus status = kAudio_ParamError;
  @synchronized (self) {
    if (!_file) status = kAudio_FileNotFoundError;
    else if ([buffer.format isEqual:_processingFormat]) status = ExtAudioFileWrite(_file, buffer.frameLength, buffer.audioBufferList);
  }
  return !failed(status, error);
}
@end
