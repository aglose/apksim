// Opus encoding of the app's sound for `apksim serve`'s tabs on macOS (dev.apksim.video.OpusEncoder): AudioToolbox's
// own Opus encoder (kAudioFormatOpus through an AudioConverter), so nothing is linked or shipped for it. Input is 48 kHz
// 16-bit PCM, interleaved, one Opus frame per call (AudioTap resamples and frames it); output is one raw Opus packet
// (RFC 6716), which WebCodecs' AudioDecoder takes as is. The same JNI functions as native/linux/opusenc_linux.c;
// AudioToolbox has no application or complexity setting, so those are ignored here (its lookahead is the AUDIO
// application's, 312 samples).
#include <AudioToolbox/AudioToolbox.h>
#include <jni.h>
#include <stdlib.h>

typedef struct {
  AudioConverterRef conv;
  int channels;
  int frame;
  int lookahead;
  // The frame being fed to the converter by its input callback.
  const SInt16 *feed;
  UInt32 feedFrames;
} OpusStream;

static const OSStatus kNoMoreInput = 'nmin';

static OSStatus feedInput(AudioConverterRef c, UInt32 *frames, AudioBufferList *buffers,
                          AudioStreamPacketDescription **descriptions, void *user) {
  OpusStream *s = user;
  if (s->feedFrames == 0) {
    *frames = 0;
    buffers->mBuffers[0].mData = NULL;
    buffers->mBuffers[0].mDataByteSize = 0;
    return kNoMoreInput;  // this call's frame is all taken: the converter keeps what it has for the next call
  }
  UInt32 n = *frames < s->feedFrames ? *frames : s->feedFrames;
  buffers->mBuffers[0].mData = (void *)s->feed;
  buffers->mBuffers[0].mDataByteSize = n * 2 * s->channels;
  buffers->mBuffers[0].mNumberChannels = s->channels;
  s->feed += n * s->channels;
  s->feedFrames -= n;
  *frames = n;
  return noErr;
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_video_OpusEncoder_nativeAvailable(JNIEnv *env, jclass c) {
  return JNI_TRUE;  // whether it opens is for nativeOpen to say (OpusEncoder.works)
}

JNIEXPORT jlong JNICALL Java_dev_apksim_video_OpusEncoder_nativeOpen(JNIEnv *env, jclass c, jint channels, jint bitrate,
                                                                     jint frame, jboolean lowDelay, jint complexity) {
  if (channels < 1 || channels > 2 || bitrate < 6000 || bitrate > 510000 || (frame != 480 && frame != 960)) return 0;
  AudioStreamBasicDescription in = {0};
  in.mSampleRate = 48000;
  in.mFormatID = kAudioFormatLinearPCM;
  in.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
  in.mBytesPerPacket = in.mBytesPerFrame = 2 * channels;
  in.mFramesPerPacket = 1;
  in.mChannelsPerFrame = channels;
  in.mBitsPerChannel = 16;
  AudioStreamBasicDescription out = {0};
  out.mSampleRate = 48000;
  out.mFormatID = kAudioFormatOpus;
  out.mChannelsPerFrame = channels;
  out.mFramesPerPacket = frame;
  AudioConverterRef conv = NULL;
  if (AudioConverterNew(&in, &out, &conv) != noErr || !conv) return 0;
  UInt32 rate = bitrate;
  AudioConverterSetProperty(conv, kAudioConverterEncodeBitRate, sizeof rate, &rate);
  AudioConverterPrimeInfo prime = {0};
  UInt32 size = sizeof prime;
  AudioConverterGetProperty(conv, kAudioConverterPrimeInfo, &size, &prime);
  OpusStream *s = calloc(1, sizeof *s);
  if (!s) {
    AudioConverterDispose(conv);
    return 0;
  }
  s->conv = conv;
  s->channels = channels;
  s->frame = frame;
  s->lookahead = (int)prime.leadingFrames;
  return (jlong)(intptr_t)s;
}

JNIEXPORT jint JNICALL Java_dev_apksim_video_OpusEncoder_nativeLookahead(JNIEnv *env, jclass c, jlong h) {
  OpusStream *s = (OpusStream *)(intptr_t)h;
  return s ? s->lookahead : 0;
}

JNIEXPORT jint JNICALL Java_dev_apksim_video_OpusEncoder_nativeEncode(JNIEnv *env, jclass c, jlong h, jshortArray pcm,
                                                                     jint offset, jbyteArray outArray) {
  OpusStream *s = (OpusStream *)(intptr_t)h;
  if (!s || !pcm || !outArray) return -1;
  jsize n = (*env)->GetArrayLength(env, pcm);
  jsize cap = (*env)->GetArrayLength(env, outArray);
  if (offset < 0 || offset > n - s->frame * s->channels || cap < 1) return -1;
  SInt16 in[960 * 2];
  unsigned char packet[1500];
  (*env)->GetShortArrayRegion(env, pcm, offset, s->frame * s->channels, in);
  s->feed = in;
  s->feedFrames = s->frame;
  AudioBufferList list;
  list.mNumberBuffers = 1;
  list.mBuffers[0].mData = packet;
  list.mBuffers[0].mDataByteSize = cap < (jsize)sizeof packet ? cap : (UInt32)sizeof packet;
  list.mBuffers[0].mNumberChannels = s->channels;
  AudioStreamPacketDescription desc;
  UInt32 packets = 1;
  OSStatus err = AudioConverterFillComplexBuffer(s->conv, feedInput, s, &packets, &list, &desc);
  s->feed = NULL;
  s->feedFrames = 0;
  if (err != noErr && err != kNoMoreInput) return -2;
  if (packets == 0) return 0;  // nothing out for this frame (not seen: AudioToolbox gives one packet per frame)
  int len = (int)list.mBuffers[0].mDataByteSize;
  if (len > 0) (*env)->SetByteArrayRegion(env, outArray, 0, len, (const jbyte *)packet);
  return len;
}

JNIEXPORT void JNICALL Java_dev_apksim_video_OpusEncoder_nativeClose(JNIEnv *env, jclass c, jlong h) {
  OpusStream *s = (OpusStream *)(intptr_t)h;
  if (!s) return;
  AudioConverterDispose(s->conv);
  free(s);
}
