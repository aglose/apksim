# Video, audio, camera and per-instance costs

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## Standalone ART containers

The ART kit's MediaExtractor and MediaMuxer dispatch through KitNatives into MediaSamples and
MediaOutput. The guest owns the cursor. A duplicate remains open after the calling stream is closed.
MediaOutput takes a private offset so truncating and extending the MP4 leaves the caller's position alone.
Ordinary descriptor duplicates still share a position. MediaSamplesTest checks this with a pre-sized file.
The reader bounds reads to the descriptor range and interleaves selected tracks by presentation time.
ContainerReader uses the default engine's Mp4, WebM and OggOpus parsers. ContainerWriter sends
the same Mp4Writer output to GuestFiles, with no host path lookup. Both build scripts compile those
JDK-only classes. Run art/kit/build.sh after a DEX API change. MediaSamplesTest checks sliced files,
WebM, Ogg Opus, seek and release. MediaFilesTest round-trips H.264 with B-frames, HEVC and AAC
through both engines. Neither container API decodes pictures or plays audio.

The ART MediaMetadataRetriever keeps a MediaExtractor for its input and releases the old one on
replacement. ContainerReader gets metadata from the parsed tracks. It converts a time to a presentation
index by counting samples with earlier timestamps. MediaSamplesTest covers descriptor slices,
replacement, track properties and time selection even without an external decoder.

Only when the host sets APKSIM_ART_FFMPEG to an absolute executable path can FrameReader decode
H.264, HEVC, VP8 or VP9 pictures. WebM samples get an IVF header. Before the first decode, the engine checks whether the executable accepts
`-fps_mode passthrough` or the older `-vsync passthrough` with `-version`. These probes have no
media input and time out after five seconds each. A decode failure never retries the guest data.
The engine sends parameter sets and whole groups of samples in decoding order through
a pipe. FFmpeg reorders B frames before trimming by index, applying rotation and scaling. The kit
creates the requested Android bitmaps from ARGB pixels. This assumes closed groups of pictures with
one displayed frame per sample. There is no seeking into open groups, remote input or audio decoding.
A request is limited to 4,096 encoded samples, 32 MiB input, 512 output frames and 12,582,912 pixels
of total output, with a 15-second process timeout. The helper gets no guest filenames or URLs.
Use only a trusted binary and media. Set the variable when running scripts/art-automation-check.py
with --compose-apks to require three additional AndroidX tests, including a rotated sequence across
two key frames. The class also has two tests restricted to Robolectric by their own assumptions.

When the native Opus decoder is missing, `PipeOpus` probes the configured FFmpeg with one silent
narrowband SILK packet. Select libopus explicitly because FFmpeg's built-in decoder can hold back
24 samples while resampling narrowband audio. Each active decoder keeps a process for prediction across packets, with a limit of eight
processes. One packet goes into each Ogg page. The decoder reads the corresponding number of
48 kHz PCM samples with a five-second timeout. The guest receives neither a process nor a pipe.
`MediaCodecParityTest` checks Ogg and WebM playback, codec delay, seek preroll, transitions between
SILK and CELT and flushing one of eight live decoders. A flush can release the old pipe and
then lose its slot to another decoder. In that case the kit cancels callbacks, revokes buffers
and rejects further buffer operations until a successful flush or reconfiguration. Validation
errors before closing the old pipe leave the decoder usable. The callback pump and flush share a lock
while reserving buffers or replacing the session. Guest callbacks run outside the lock, and an old
callback cannot clear a newer generation's pending work. The regression covers both failure paths,
including retry followed by asynchronous restart and preserving issued slots on validation failure.
A second check flushes and restarts inside an input callback. Reset blocks new pumps before disposal,
and a superseded pump leaves an undelivered format change for its successor. A separate teardown
lock lets a concurrent release wait for reset without holding the callback lock over disposal.

When native AAC is unavailable, `PipeAac` probes the same executable separately for the decoder
and encoder. Each session starts its process at the first complete frame. Eight AAC processes can
run at once, with a five-second timeout per transfer. One FLV audio tag per access unit keeps
the AudioSpecificConfig and avoids the raw PCM demuxer's rate-dependent buffering. The first
short AAC packet gets an ignorable data element to meet FFmpeg's 32-byte minimum probe size.
The streaming WAV header reports the actual output format, including SBR and parametric stereo.
MediaCodec retains the latest queued AAC configuration for flush. AudioMixer also picks up
the first packet's format after a seek. This assumes one 1024-sample LC core per packet, mono
or stereo, with any in-band extension present from the first packet. A new configuration starts
a new stream. Input access units are limited to 8184 bytes and configurations to 64 bytes.
The encoder buffers up to 16 MiB of undrained packets including estimated overhead while
waiting for the recorder to start its video track. It sets the PCM rate with asetrate, strips the
ADTS headers and drains one frame of
encoder delay at EOS. MediaCodecParityTest covers the process limit, silent first packet,
HE-AAC format changes, seeking, timestamps and round trips.

When VideoToolbox is missing, `PipeAvc` encodes H.264 with the configured FFmpeg's libx264. Before the encoder
is listed, a probe encodes three pictures and needs a key frame first and on request, each returned at once. Each encoder keeps one process, with a limit of eight encoders. Pictures go in as I420 in an IVF stream. The IVF
timestamps count in even milliseconds. An odd timestamp marks a key frame for
`-force_key_frames expr:mod(round(t*1000),2)`. FFmpeg subtracts the first timestamp, so that one is always 0.
Packets come out as FLV tags, which carry their lengths and the parameter sets. Each packet is read before the next picture
goes in, with a five-second timeout (15 for the first), so nothing is left to drain at the end of the stream. `-fflags nobuffer` loses the
first picture, and the default probe sizes hold pictures back. A new bit rate starts a new process with a key frame, at most
twice in a second of video. x264 chooses the SPS level by the bit rate, so later processes are given the first one's
level and a changed SPS or PPS is an error. One thread and a constant frame rate give the same packets for the same pictures.
Without VBV, a constant bit rate only narrows x264's rate tolerance. `Surface` pictures become limited-range BT.709 in Java.
The encoder uses a host session for both buffer and surface input, but reports software encoding.
The portable tests check its key frames, parameter sets, bitrate changes, session limits and round trips.

ART MediaPlayer presents local video to a Surface on a Handler, using the extractor's presentation
index and batches of at most eight frames scaled to fit within 640 by 640. VideoView uses this player.
Prepare checks the first frame, including when no Surface is attached. Decoding
can block the looper. Seeking selects the nearest picture without distinguishing sync modes.

With the decoder configured, MediaCodecList exposes the two Surface decoders that
MediaCodec can create by name or MIME type (AVC and HEVC). Encoded samples are bounded to
2 MiB per input buffer and 512 pictures or 32 MiB per group. A key frame or EOS closes a group.
Dequeue decodes batches in presentation order, pairing sorted timestamps with reordered pixels.
A rendered buffer posts the caller's nanosecond timestamp to ImageReader or SurfaceTexture. The
boolean overload uses the sample presentation time converted to nanoseconds.
Flush drops outstanding buffers and queued pictures. On both backends a callback decoder waits for
another start before returning input buffers. A synchronous decoder resumes without another start.
The FFmpeg video decoder has no secure mode or raw output mode.
Run MediaSamplesTest both with APKSIM_ART_FFMPEG unset and with a trusted FFmpeg path to check
discovery, errors, playback pixels, seek and completion, extractor-to-codec output and buffer ownership.

For both decoder backends, `MediaCodec.releaseOutputBuffer` sends the frame, time and format rotation
to `GuestSurface.video`. A view fits the picture to its buffer after a clockwise quarter turn, half turn
or three-quarter turn. MediaSync uses the output Surface directly. An encoder fits the unturned frame
to its input size. An ImageReader and a standalone SurfaceTexture get the unturned frame at its decoded
size. Drawing through lockCanvas used to shrink it to their default size. The reader keeps its defaults
for the next producer and uses each frame's dimensions for its planes and hardware buffer. The texture
matrix still has only the vertical flip. `MediaCodecsTest` checks rotations, MediaSync, encoder input
and YUV luma. `SurfaceProducerTest` checks PRIVATE images and timestamps. `SurfaceMovieTest` exercises
the same delivery on hosts without a decoder, including a negative rotation and odd chroma stride.

ART audio uses one `AudioMixer` per guest. The guest submits accepted AudioTrack writes, decodes
SoundPool samples on load (the completion callback is posted), and feeds MediaPlayer from its
extractor in order. The queue targets 1.25 seconds at normal speed or 262,144 frames, whichever
comes first. Only a seek drops earlier PCM. When a guest callback runs late, real-time completion
and looping wait for the remaining audio to drain. Virtual clocks still complete at guest time.
`AudioMediaParityTest` stalls the guest looper past the end of a short AAC clip and a WAV longer
than the queue. A WebM's `DiscardPadding` is left out of each Opus block, and Opus of several streams is not heard, as in the default
runtime (`opusBlocks`). SoundPool reports such a file as a failed load, where the default runtime loads it as a silent sound. The mixer makes a 10 ms block at a time and makes up for late wakes, up to 90 ms on a speaker (its ring holds
100 ms) and 1 s in silence. A voice has no sound in blocks that were due before it began, or began again after a seek.
Listeners get the time a block was due. `lateMixer` in the same test holds the thread back. Only the mixer thread opens, writes and releases
the CoreAudio output in `libsimaudio` or the Windows Java Sound `SourceDataLine`. The latter takes 48 kHz stereo
signed 16-bit little-endian PCM. Write only whole frames that fit now, so a full queue cannot stall the mixer.
`SpeakerTest` uses a substitute line to check the writes and cleanup without a sound device. A test tap sees the mixed 48 kHz stereo PCM before output
even when headless. Missing speakers leave the guest clocks running. Playback rate uses nearest
sample resampling, without pitch correction. Ogg support is Opus only. MP3 and ADTS frame offsets (`MediaProbe.extracted`)
use the same sample table as MP4. For MediaRecorder, the kit drains simulated input periodically,
at pause and at stop. A mic switch encodes the previous source up to the switch even if the looper
was busy. The JVM client's `audio()` receives each voice before stereo mixing, at its effective
sample rate. The mixer copies the source range consumed each turn, so a blocking write longer
than the track buffer reaches listeners in order while the writer is still waiting.
`AudioMediaParityTest` checks a 57,600-frame ramp, the MediaSync startup lock and overdue player
events. Pass the debug composeapp APK to also check decoded asset and raw resource playback.
`SoundTest` supplies a host output snapshot, including an empty list, and checks routing.
`AudioMediaParityTest` plays back synthetic and WAV recordings after switching the mic off, and one of what a program
sent over `micwatch`.

On macOS ARM64, ART also exposes `MediaCodec` video/audio encoders and decoders (`MacCodecs` / `MediaCodecPeer`),
persistent encoder input surfaces (`MediaCodec.createPersistentInputSurface`, `setInputSurface`), and `MediaRecorder`
(MP4/3GP muxing of surface video via H.264 `MediaCodec` + timed AAC-LC audio via `MediaMuxer`, plus Camera2 recorder
surfaces). Across platforms, ART implements the simulated microphone (`--mic off|synthetic|live|FILE.wav`, `mic` control
and `adb shell apksim mic` commands, `micwatch` below, `AudioRecord`, `PackageManager.FEATURE_MICROPHONE`), `--audio on|mute|off`,
`android.media.audiofx.Visualizer`, `MediaSync` / `SyncParams` / `MediaTimestamp` / `MediaPlayer` `PlaybackParams`
and HTTP/WAV data sources, and writable `GuestMedia` (`MediaStore` insert/query/update/delete/scan/generation and
`apksim.pushed` xattr ownership). Checked by `AudioMediaParityTest` and the `Media*`, `MicrophoneTest`,
`AudioRecordProbeTest`, `VisualizerTest`, and `CameraTest#aCameraSessionWritesToTheRecorderSurface` suites in
`scripts/art-guest-check.py`.

## Video
WebRTC (libwebrtc in the APK) works end to end: `bionic_net.c` translates sockets and emulates the netlink
interface dump; `HostNetworks` shows the host's interfaces to ConnectivityManager (libwebrtc ignores unnamed ones);
`SimVideoDecoderFactory` adds H.264 (`VtH264Decoder`: VideoToolbox, `native/videotoolbox.m`; on Linux libavcodec, below); `SimEglRenderer`
draws frames without GL into TextureViews and SurfaceViews via `VideoSurfaces` ("WebRTC's renderer" below). The translator substitutes
these for `DefaultVideoDecoderFactory` and `EglRenderer` (`MethodTranslator.SUBSTITUTES`). `runtime/stubs/` holds
compile-only org.webrtc signatures: never give a stub field an initializer, javac inlines constants. Code that runs
for every app (startup, shadows) must not touch a class that references org.webrtc: APKs without libwebrtc then fail
to start (NoClassDefFoundError). `VideoToolbox` holds the natives for both paths and references no APK library.
`scripts/train.sh` trains on the test app, so a regression like that shows up there as a failed stage.

A Surface leads to one of two consumers, whoever draws into it (`SurfaceTarget`: a Canvas, HWUI, native EGL, a codec, the
fake camera): an app's ImageReader, or a SurfaceTexture, shown by a view (`VideoSurfaces`) or read by the app.
- *A released Surface*: a codec, a MediaSync and both camera APIs look its consumer up when they are given the Surface and keep that
  (`SurfaceTarget.Producer`), as a device's have a reference of their own to the buffer queue (android-16.0.0_r1: `native_configure` in
  android_media_MediaCodec.cpp, `setPreviewSurface` in android_hardware_Camera.cpp). They looked it up for every frame, and a Surface that is released
  or returned through a Parcel leads to none, so the picture stopped (issue 1786). HWUI, native windows and EGL kept it before. What a `Producer` has is weak: a
  closed or released consumer takes no more frames, and one that is garbage goes. A camera request made later can still name the
  released Surface, and a session looks up the outputs it has at its creation, also when another one is deferred. ART: rendering.md, "Software ES 2 and 3". Not done: a codec whose consumer has gone runs on and its frames go nowhere, where a device's reports a fatal error.
- *ImageReader* (`ShadowSimImageReader`): an app's reader hands out the frames queued in it, and null when there is none.
  Robolectric's gave an Image whenever it was asked, so `acquireLatestImage`, which acquires until there is no more, never
  returned. Each RGB or PRIVATE image is a `GraphicFrame`, a direct buffer that a `HardwareBuffer` (`ShadowSimHardwareBuffer`),
  a Bitmap (`Bitmap.wrapHardwareBuffer`: a copy, `ShadowSimBitmap`) and native code's `AHardwareBuffer` share. A frame of a Canvas or the camera is dropped
  while every buffer is queued or acquired; HWUI, EGL and codecs (into YUV_420_888 too), which a device makes wait there, lose their oldest queued frame
  instead, so the last one drawn is what the app gets. The listener's call for the frame that went stands for the new one while it is
  still to come or running: an app that acquires once a call got null for each frame dropped. A listener that returned without taking an image is called
  again (it may only have been busy, and would hear of no other frame), so one that leaves its images to another thread can still find none there,
  which `acquireNextImage` may answer on a device too. Calls are counted for each listener: those a quit thread never made say nothing to the next one.
  The readers HWUI itself renders into here (`ShadowSimImageReader.raster`, and those Robolectric's shadows
  make) stay the native ones.
- *Plane bytes*: a Canvas's and the camera's images are R, G, B, A (premultiplied), as on a device. HWUI's, EGL's and a codec's are in a Bitmap's
  order, blue first on a Mac: apps read them with `Bitmap.copyPixelsFromBuffer`, which takes that order here
  (`RenderingUpgradeTest`). An app that reads those bytes itself has red and blue exchanged. Not done: a device's order for both.
- *Frame memory*: `GraphicFrame` keeps the last three buffers let go for the next frames of their size, also those whose bytes an app was given
  (`Image.getPlanes`, `AHardwareBuffer_lock`): a closed Image's plane then shows a later frame, and on a device it is not to be read at all. Only a buffer
  nobody was given is ever freed; another one goes with the garbage collector, told to `NativeMemory`. Left to it each time, a 1280x720 RGBA reader
  read at 60 fps went from 170 MB to 3.1 GB and back; now it stays at 150-165 MB.
- *Timestamps*: a codec's picture has its presentation time (`releaseOutputBuffer(index, true)`), or the time the app gave, and the camera's the
  request's SENSOR_TIMESTAMP, in a reader and in a SurfaceTexture alike; what a Canvas, HWUI or EGL drew has the time it was posted.
- *SurfaceTexture* (`ShadowSimSurfaceTexture`): one no view shows queues up to three frames, calls the listener, and `updateTexImage` puts the oldest in the
  app's texture (native.md "External textures"; without a GLES library it only moves the queue). `getTransformMatrix` is the identity until there is a
  frame, then a device's upside-down one. It was all zeroes, which Flutter's engine inverts, and ended the app on.
- *HardwareRenderer* (`ShadowSimHardwareRenderer`; `lockHardwareCanvas` is one): `setSurface` on a consumer's Surface draws into a native reader of
  apksim's, and each synced frame is copied to the consumer. The app's draws go through HWUI's CPU pipeline. A view keeps the picture it
  shows, so its frames take turns in a `PicturePool` (four, under the pins below; `EglWindow` has one too). A new Bitmap for each made
  `apksim://nativegl?draw=hardware` collect garbage 126 times in 45 s, the footprint going between 199 and 265 MB; now it collects
  nothing and stays at 232 MB.
- *HardwareBuffers left open* go with the garbage collector (HardwareBuffer's `finalize` calls `close`), and each new one is reported to
  `NativeMemory` (which counts those of 300,000 bytes or more; smaller ones wait for the next collection): the framework's registry reports only what has a native free function, and these have none. An app that closes none of
  120 buffers of 4 MB a second went past 5 GB; now it stays below 270 MB.
- *lockCanvas* (`ShadowSimSurface`; `SurfaceHolder`'s and `TextureView`'s too): a reader or lone SurfaceTexture gets a copy of a Bitmap the
  Surface keeps, so what is outside a dirty rectangle stays; a view's has the pool below. `nativeLockCanvas` returns the Surface's own handle, as on a
  device (with another the framework logs a warning at every post), so the `nativeRelease` that ends `unlockCanvasAndPost` is told from the Surface's (`POSTED`).
  After a taken window detaches, its Java wrappers refuse software and hardware locks before the fallback
  Canvas or a cached HWUI context can draw. `SurfaceTarget.disconnectedWindow` also guards the software buffer
  and HWUI raster allocations. Only a taken texture needs an attached view. A standalone texture can still
  use its 1x1 default (native.md, issue 1144).
- *Parcels*: the Surface of a SurfaceTexture is written as the texture's number and read as a new Surface of the same texture, also once the first
  one is released (an AIDL return value). It was read as an invalid one. Another process of the app or another app still reads an invalid one, as it has none of
  this one's textures. An ImageReader's is written in the same way, as the reader's number, and its copy gets a handle of ours that
  `ShadowSimImageReader.READERS` knows (#1768: on Linux the native code's copy was invalid).
  A Surface that is neither's (a window's own) is still the native code's.
- *Checks*: `SurfaceProducerTest` (every producer into a reader and a SurfaceTexture), `SurfaceCanvasTest`, `CameraTest`, and `scripts/native-gl-check.py` for
  the holder's canvases, as a test run has Robolectric's holder.
- *Not done*: a producer never waits for a free buffer (an encoder's Surface excepted: "Encoders", *Room*); `ImageWriter`; YUV `HardwareBuffer`s; a hardware Bitmap is an immutable ARGB_8888 one.

A software producer can lock the Surface of a registered texture. `ShadowSimSurface` uses the buffer
size or the view size, widens the dirty region to the full frame and publishes on unlock through `VideoSurfaces`.
This lets Rive Android 11.10.0 draw through its Canvas fallback after its native EGL probe fails (looked at before native code had EGL: `nativegl.c`; not again since).
View draws and bitmap copies pin the selected picture for the duration of the call. Hardware display lists and
`Picture` recordings can still read the bitmap after draw returns. Keep the two latest distinct recorded frames
pinned across producer updates, since HWUI can rasterize the preceding frame while the next is being recorded.
Detaching drops the current and recorded references. When the producer replaces a busy or resized pool slot or
releases the Surface, its retired bitmap is recycled after its last pin drops. A locked frame stays writable until
unlock. A matching unlock after release intentionally discards the unfinished frame, for Java and JNI producers
alike. The last posted picture remains visible until replaced or detached.

A direct JNI worker can enter lock before layout or during teardown, even before its first frame. Rive queries
the canvas width even if lock threw. Return a private 1x1 discard canvas in that case and recycle it on unlock.
Java callers still get the normal exception when locking a released surface. `SurfaceCanvasTest` covers Java
release, slow reads, resizing and deferred rasterization. It does not exercise the direct JNI late lock.
A hardware canvas is a HardwareRenderer's (above).

Recorded video: `ShadowSimMediaCodec` lists `apksim.avc.decoder` (H.264) and `apksim.hevc.decoder` (HEVC Main/Main10),
both on VideoToolbox, and `apksim.aac.decoder` / `apksim.mp3.decoder` on AudioToolbox (`native/audio.m`) in
MediaCodecList, and registers each with Robolectric's MediaCodec under both its type and its name (players create
codecs by name; a miss falls back to Robolectric's 512-byte fake). The AAC decoder takes its format from the stream's
AudioSpecificConfig (csd-0), not the app's rate: AudioToolbox lists the layers it describes and the richest it plays is
decoded (HE-AAC v2, HE-AAC, AAC-LC), and the codec's output format (`getOutputFormat`, and Media3's asynchronous
output-format callback, which Robolectric rebuilds from the configure call's keys) gets that layer's rate and channels,
as a device's decoder reports them. Players read only an HE-AAC config's AAC-LC core (22050 Hz, mono for v2), and before
(2026-11-15) apksim decoded just that core: half the rate, no SBR band, no parametric stereo (`play aac-he*.m4a` in
`scripts/media-protocols-check.py`). ADTS and MPEG-TS can signal HE-AAC only in the frames (implicit: an AAC-LC
config at up to 24 kHz): the first frame goes, behind an ADTS header, to AudioToolbox's own ADTS parser
(`SimAudio.nativeSniffSbr`), which finds SBR and parametric stereo in it; found, the decoder is made again from the
explicit config that stands for (`explicitHe`) and the app gets a new output format before any PCM
(`outputFormatChanged`: the next dequeue's INFO_OUTPUT_FORMAT_CHANGED, or the callback Robolectric posts in async mode),
as a device's decoder does once it sees SBR. Up to 8 frames are tried (a low-bitrate stream's first frame can be too
short to show it: `aac-he-24k.adts`). A genuine 22.05 kHz AAC-LC stream stays at its rate. Limits: the parser lists a PS
layer for every mono core with SBR, so mono HE-AAC v1 is taken as v2 (stereo out); and in synchronous mode a thread
already blocked in dequeueOutputBuffer gets the first PCM before the format change. Robolectric allocates a codec's 10 input buffers,
zero-filled, when it is created, so they start small and `sizeInputs` sizes them at configure from max-input-size
(else 8 MB: a bound from the picture size can be too small for I_PCM frames): a fixed 8 MB held 80 MB per video codec
(playing the test clip, whose player sets max-input-size: +100 → +16-33 MB).
The playback looper also needs Host to advance the clock between pictures. After #796 raised the idle
sleep limit to 250 ms, the test app could drop most of the clip even with zero decode errors. On Linux arm64,
two consecutive 3 s samples after reopening the clip drew 19 and 11 pictures, against 173 and 182 with the
old 40 ms limit. `ShadowSimMediaCodec` timestamps nonempty video input in `VideoSurfaces` so Host can cap
idle sleep during playback (host.md). This leaves the same `video-check.py` deadline and frame count in CI.
Opus (issue 958, `apksim.opus.decoder`): AudioToolbox on the Mac, `libopus0` on Linux (dlopened by `avaudio_linux.c`;
without it the type is not listed), one or two channels, always 48 kHz out. The header in csd-0 (or Android's `AOPUSHDR`
form of it) gives the channels and the lead-in to throw away, csd-1 and csd-2 (nanoseconds) that and what to throw away
after a flush (80 ms without one). AudioToolbox itself drops a new converter's first 120 samples, which `native/audio.m`
puts back as silence so the lead-in is counted once; a first packet of 2.5 ms is all in them, so it is silence and no error.
Both engines' MediaCodec refuse a header of several streams at `configure`. `AudioMediaParityTest` checks the short packet and
ART's refusal, on a Mac. A `BUFFER_FLAG_CODEC_CONFIG` input of an audio decoder is taken as
configuration and gives no output buffer; when the rate or channels it gives are others (HE-AAC), the app is told.
Encoders (issue 958, `SimEncoder`): `apksim.aac.encoder` (AAC-LC, 8-48 kHz, one or two channels, 16-bit or float PCM;
AudioToolbox, libavcodec's `aac` on Linux) and `apksim.avc.encoder` (H.264 from input buffers or an input Surface; `H264Encoder.openYuv`: an
ordinary VideoToolbox session, OpenH264 on Linux). Robolectric's bookkeeping gives each input one output of the same
number, which no encoder of sound can keep to, so `ShadowSimMediaCodec` sends every call on an encoder to `SimEncoder`,
which has 4 input and 8 output buffers of its own, encodes inside `queueInputBuffer`, and offers no input while 16 packets
wait. The app gets, as on a device, the format with `csd-*`, the same as a CODEC_CONFIG buffer, the packets, and an empty
end-of-stream buffer; both modes. The list says what works and configure refuses the rest (IllegalArgumentException): the
AAC rates and channels above, YUV420 flexible (NV12, `getInputImage`), semi-planar and planar, even sizes from 16 to 4096,
and the profiles the library makes (constrained baseline, baseline, main and high on the Mac; the baselines on Linux, or
high with x264). AAC profiles other than LC are refused. An H.264 profile the library lacks is not: the simplest it makes is
used instead, with a line on stderr, and the output format says which, as AOSP's encoder does (C2SoftAvcEnc's ProfileLevelSetter). Bit rates outside what the
converter takes for a rate are moved to the nearest it takes. Key frames come by
KEY_I_FRAME_INTERVAL and `request-sync`, `video-bitrate` changes the rate while it runs, and the parameter sets leave the
key frames for `csd-0` and `csd-1` unless KEY_PREPEND_HEADER_TO_SYNC_FRAMES asks, or an encoder made again for a bit rate
has others (OpenH264 is opened with CONSTANT_ID: by default every key frame's sets have new ids).
The stream names its colours only when the format does. `getCodecInfo` gives a codec's own entry
(it was the list's first, the H.264 decoder's, for every codec). Both are listed as software: libwebrtc and the like ask Surface input of a hardware encoder. The buffers
are the garbage collector's after release, as an app may still hold views of them.
An input Surface (`createInputSurface`, `createPersistentInputSurface` with `setInputSurface`, MediaRecorder's): `InputSurface`,
a SurfaceTexture's Surface with no view, of the encoder's size. Every producer ends in `VideoSurfaces.publish` already (EGL by
`EglWindow`'s readback at the swap, a Canvas, a decoder's `releaseOutputBuffer`, the simulated camera, native code's EGL and
`ANativeWindow_unlockAndPost`), and that hands a picture for one of these to its encoder, on the thread that drew it, with its time.
- *Times*: `eglPresentationTimeANDROID` (Java's by `ShadowSimEGL14.Extensions`, native code's in `nativegl.c`) holds for every
  swap after it, as AOSP keeps it (Surface.cpp's `mTimestamp`). A decoder's picture has the time given to `releaseOutputBuffer`, or
  its own. The camera's has the moment of its SENSOR_TIMESTAMP on `System.nanoTime`'s clock, as AOSP's Camera3OutputStream gives a video
  encoder's stream (`mTimestampOffset`), so it lines up with sound an app times by that clock; the two clocks are unrelated here. A picture without one (a Canvas has no way to give it) has the time it came, on
  `System.nanoTime`'s clock. One not later than the picture before is dropped (GraphicBufferSource's `calculateCodecTimestamp_l`).
- *Room*: with 16 packets waiting, a swap, `lockCanvas` or a post waits until the app takes some, as a producer does for a buffer
  on a device; stderr says so after 5 s. The camera drops its frame instead, and so does WebRTC's renderer, which draws on the thread that brings the frame. A decoder's `releaseOutputBuffer` into the Surface
  never waits: the packets of an app that shows pictures and takes none pile up.
- *Size*: a window's buffers are of the encoder's size. One made on a persistent Surface that no encoder has taken yet is 1x1,
  as a BufferQueue's default, and gets the size with its first swap after one takes it; what it showed until then is not encoded, where a device has that picture.
- *The end*: `signalEndOfInputStream` gives the empty end-of-stream buffer, with time 0 as AOSP's source has it. The calls throw where
  MediaCodec.cpp refuses them: a Surface outside the configured state, an input buffer beside a Surface, the end twice.
- *Colours*: the picture's RGB is made BT.709 limited range, and format and stream say so.
- *Where*: COLOR_FormatSurface is listed, and configure takes it, only where OpenGL draws (`Gl.on`: test runs with a GLES
  library, on the image Mesa's; a running instance with `--gles on`). Elsewhere what most apps draw would come to nothing: configure
  refuses it with a line that names the option.
- Not done: `eglSwapBuffers` still succeeds on the Surface of a released encoder, where a device gives EGL_BAD_SURFACE; `repeat-previous-frame-after`, `max-fps-to-encoder`, `capture-rate`, `time-offset-us`, a suspension from a given time
  (`drop-start-time-us`). An app that passes its source through OpenGL as an external texture (`SurfaceTexture.updateTexImage`: Media3's
  Transformer on a video, CameraX's effects) has those textures, in Java's GLES too (native.md "External textures"), but neither library was tried. CameraX's VideoCapture was not tried.

Not done: HE-AAC, multichannel AAC and Opus encoders, and encoders of other types. `MediaCodecsTest`: tones by pitch, level and
channel, pictures by colour after a muxer and a retriever, bit rates on noise, key frames, every listed setting opened, and an input
Surface, a codec's own and a persistent one, drawn into by OpenGL, a Canvas, a decoder and native code, and a decoder's rotation in a view. On
the image it checks libavcodec's, OpenH264's and libopus's halves, in `mac-native` the Mac's. Not compared with a device.
In async mode (Media3's default) Robolectric's start hands the app one input buffer and gives each back only when the
output it became is released, so a player had one picture in flight and ExoPlayer decoded ~40 a second: a 1080p60
clip showed ~9 pictures a second and dropped the rest as late. `handOutInputs` offers every buffer at start but the
4 kept for held pictures (below), as a device's codec offers several (`apksim://video`: 60 of 60 a second).
Its placeholders are told apart by identity, so
each must be its own object: one non-capturing lambda is a single shared instance. Video decoding happens in
`native_queueInputBuffer`, not Robolectric's per-buffer process call, so that pictures leave in presentation order
with their own timestamps: Robolectric pairs each input with one output that keeps the input's timestamp, and with
B-frames (decode order pts 0, 66, 33, ...) ExoPlayer dropped 58 of 90 frames as late. A few pictures are held back
(2, growing to 4 when one arrives older than one already out). An input whose picture is held keeps its buffer
(the codec owns it, as on a device); at end of stream those buffers carry the held pictures out in order, before the
end-of-stream buffer (`selftest clip.h264` checks every frame arrives). Other inputs that give no output are passed on
with API 34's BUFFER_FLAG_DECODE_ONLY, which Robolectric recycles without an output. Video output buffers carry a
reference to the decoded picture, drawn into the Surface's TextureView on releaseOutputBuffer(render=true), converted
by VideoToolbox at the view's size, up or down (3 pooled Bitmaps of that size per codec), so the raster thread blits it
1:1 (a new view size is taken once it has held for 10 pictures, so a window drag does not replace the pool on
every picture): a 640x360 clip in a 1600x900 view had Skia's upscale at ~40% of raster time (raster 9.4 → 5.9 ms on average,
`apksim://bitmaps?video=1` on `--device tablet`; `-Dapksim.videoAtViewSize=false` keeps the picture's size when
smaller; the format's rotation: "Rotation" below); audio ones
carry 16-bit PCM. `ShadowSimAudioTrack` plays AudioTrack PCM (16-bit, 8-bit, float) on the Mac's default output
through a CoreAudio AudioUnit (on Linux a `VirtualOut` clock, nothing played), and its playback head moves only as frames are played: Robolectric's counts everything
written as played at once, which would let ExoPlayer's audio clock race. Stream volume (issue 755): each track plays at its own gain
(`AudioTrack.setVolume`) times its stream's volume index / max, 0 while that stream is muted (`StreamGains`, set by
`SystemBroadcasts.ShadowSimAudioManager` at each change, read on the Mac's output and in `AudioTap`'s copy; the
stream is the track's `AudioAttributes.getVolumeControlStream()`, STREAM_MUSIC for media). Running instances keep one
volume state for every AudioManager (Robolectric kept one per context, so the Application's never saw an Activity's
change) and start every stream at its max, so sound is as loud as before until something lowers it (Robolectric
started music at 7 of 15); adjustStreamVolume steps its stream alone, down to 0, and toggles mute, and setStreamVolume unmutes at a non-zero
index and mutes at 0, as AudioService does (Robolectric set
every stream, stopped at 1 and ignored ADJUST_TOGGLE_MUTE); adjustVolume and adjustSuggestedStreamVolume adjust the
suggested stream (STREAM_MUSIC by default), and a muted stream's volume reads 0, as AudioService's does. Changes
run under one lock, so the gain heard stays in step with the index when threads race. Volume keys the app does not consume (`key volume_up|volume_down|volume_mute`)
reach PhoneWindow's default handling, which hands them to MediaSessionManager: `VolumeKeys` turns the press into
adjustSuggestedStreamVolume on the activity's volume control stream (STREAM_MUSIC when it set none), as a device's
media session service does for a phone playing media. Not done: volumes start at max on every launch (a device keeps them), the default stream is always
STREAM_MUSIC (a device picks by what is active), the scale is linear in the index (a device maps it through a dB curve), no
volume panel is drawn, and a remote session's VolumeProvider is not called. Test runs keep Robolectric's volumes and its silent keys. `scripts/audio-tap-check.py` checks it: peak level
at 15, 5 and 0 of 15, muted and unmuted. `--jvm -Dapksim.mute=true` keeps the timing
and plays silence; `--audio off` turns sound and the audio decoders off (`--audio mute`, `--jvm -Dapksim.mute=true` and
`-Dapksim.audio=false` still work). `--video blank|off` and `video on|blank`: see "Per-instance costs". Bitmaps here are BGRA in memory (Skia's macOS order),
not Android's RGBA: write pixels in `VtH264Decoder.BITMAP_BGRA` order.
The framework `MediaPlayer` (`ShadowSimMediaPlayer`, issue 488): a data source nobody registered
with Robolectric's addMediaInfo() (path, Uri, fd + offset + length, AssetFileDescriptor, MediaDataSource) gets the
duration its container gives (`MediaProbe`: WAV, MP3 by Xing/Info less the LAME delay and padding or by CBR, ADTS
frames, MP4/M4A mvhd, Ogg Vorbis/Opus, FLAC, WebM; else 1 s; a MediaDataSource is read while preparing, unless it does
not know its size) and plays, heard in a running instance ("Sound of MediaPlayer and SoundPool"), so onPrepared and onCompletion come on time; Robolectric threw "Don't know what to do
with dataSource" and the app died. A local file that cannot be opened throws FileNotFoundException, as on a device.
Sources this class registered are probed again at each call (Robolectric's keys are coarse), one registered by anyone
else is left alone. The probe reads the app's descriptor in place, never closes it, and clears an interrupt flag for
the read (an interrupted channel read would close the app's descriptor). A movie's `getVideoWidth`/`Height` come from
its container once prepared, turned as it says. No picture. A `VideoView` runs its own code over it (issue
898), so a video is prepared, reports its position and completes on time (`scripts/replaced-class-check.sh`).
In test runs a local source the probe can read (a file, a content Uri of MediaStore or the app's own provider) plays the same way; one it cannot (a
MediaDataSource, garbage) stays Robolectric's error, and `addMediaInfo`/`addException` still win.
`apksim://mediaplayer?src=NAME` (`ci-smoke.sh`), `scripts/check-media-probe.sh` (CI, `MediaProbeCheck`).

`getPlaybackParams` returned null and an app that read the speed crashed in `onPrepared` (issue 1633).
`ShadowSimMediaPlayer` now returns a copy and merges just the fields set by `setPlaybackParams`. It counts the position
at the requested speed and scales the wait for Robolectric's next playback event (`postEventDelayed`). Preparation
and seek callbacks keep their own timing. Pitch and the audio modes are stored only.

`MediaPlayerParamsTest` follows the Android documentation, CTS's `MediaPlayerTest` and AOSP's native code on
`main` (`mediaplayer.cpp`, `android_media_MediaPlayer.cpp`, `NuPlayer`, `NuPlayerDriver` and `NuPlayerRenderer`).
It has run on apksim only. Positions are compared with the clock, read beside them, and the end with a message that is
due on the main thread at the same time: a wait of 600 ms ended 319 ms late on a CI runner (issue 1870).
- Reading or writing params before `setDataSource` or after `reset` or `release` throws IllegalStateException.
  Setting a playback field while stopped also throws. A stop keeps the position. Preparing again rewinds and
  keeps the rate.
  A reset forgets the params. Speed and pitch default to 1 and the fallback mode to `AUDIO_FALLBACK_MODE_FAIL`
  (AOSP's `AUDIO_PLAYBACK_RATE_DEFAULT`).
- Before preparation the player stores the params. Once prepared, a nonzero speed starts playback, even when
  only pitch changed and the current speed is nonzero. Zero pauses. The speed reads 0 while paused or at the end.
  `start()` resumes at the previous speed.
  ART used to store the speed and start nothing, so an app that resumed this way got no `onCompletion` (issue 1749).
  Since #1683 it starts a prepared, paused or completed player as the default engine does.
- Nonzero speeds and pitches outside 0.01 to 20 throw IllegalArgumentException. A device's audio track can impose
  tighter limits (speed / pitch of 0.1 to 6 in the default fallback mode, and its buffer size). The simulator
  accepts 8 even when a device would refuse it.
- Not modelled: on a player never started, a device starts and pauses at once to seek a movie, to seek a sound to 0
  or to prepare again after a stop. The speed then reads 0 and sync settings are refused. Here the speed still reads
  1 and they are kept.
- `getSyncParams` also returned null. Before the first start the player keeps the sync fields (default tolerance
  0.044) and the last call's optional frame rate hint. From the first start it reports defaults and rejects
  changes with IllegalArgumentException for a non-default sync source and IllegalStateException otherwise.

### Sound of MediaPlayer and SoundPool

Both made no sound (issue 1665): Robolectric's MediaPlayer is a clock, and its SoundPool only notes what was played and never
says that a sound has loaded, so a game that waits for `OnLoadCompleteListener` played none. In a running instance they are now
heard, on the Mac's output and by a listener of `audiowatch` (a serve tab), as an AudioTrack is:

- `SoundReader` gives a file as PCM from any place in it: WAV (8 to 32 bit, float), MP3 and ADTS (`MediaProbe.frames`; LAME's
  delay and padding are cut, as what an MP4, Ogg Opus or a WebM's Opus (`DiscardPadding`, in the middle of a file too) holds after its own end is, and the lead-in an MP4's edit list leaves out), the AAC, MP3, Opus or FLAC of the MP4 family, Ogg Opus, a WebM's Opus, Ogg Vorbis, and FLAC. The codecs are `SimAudio`'s, as
  MediaCodec's are. More than two channels are mixed into two (Opus with more is silent).
- `Vorbis` is the codec in Java: AudioToolbox has none, and the Linux image's libavcodec is built without it. Compared with
  FFmpeg on six files (8 to 48 kHz, 1, 2 and 6 channels, quality -1 to 9, clicks for the short blocks): no sample differs by more
  than 1. 6 s of stereo take under 0.1 s, the first time. Floor type 0 (encoders before 1.0) is refused.
- `Flac` is the FLAC decoder (issue 1755), in Java for both engines and both hosts: it is lossless, so one small decoder that can be checked to the
  bit beats two libraries' (AudioToolbox, and one more codec in the Linux image). The same samples as FFmpeg's on 16 files (8 to 48 kHz; 16 and 24 bits; 1, 2 and 6 channels;
  frames of up to 65535 samples; each way to join two channels; predictors of up to 32 samples; one from a pipe, whose header has no length), and after 200 seeks in each.
  20 s of stereo take under 0.1 s, the first time. A seek halves the file until it finds a frame near the place, in a few ms, and reads no seek table. What is deeper than 16 bits is cut to
  them, as a WAV is. A damaged frame is silent, and what follows is in its place; a file cut out of a longer one begins at once, whatever its frames' numbers; and the search for
  a frame gives up on a file made of false ones, by the bytes they take and the samples they make. A header that claims more frames than the file has room for makes it no FLAC file; one that claims more than 16 to 1 is compared with where the last frame ends. ART's `ContainerReader` gives such a file as raw PCM (`Pcm`), as Android's extractor does, so its MediaExtractor,
  MediaPlayer and SoundPool have it; of one or two channels, as with its WAV.
  MediaCodec has it on both engines (`apksim.flac.decoder`, ART's `c2.apksim.flac.decoder`), for Media3, which reads the file itself and hands it over a frame at a time: the header comes
  as `csd-0` or in a buffer, 16-bit PCM goes out; to a player that asks for float the output format says 16 bits, as
  for the other sound decoders. ART's has one or two channels. A damaged frame gives an empty buffer on the default engine and an error on ART, as with their AAC. `Mp4` gives a FLAC track its header (`dfLa`), and the rate that the header says, as a sample entry has no room for one above 65535 Hz: for an app that takes an MP4 apart itself, and for MediaPlayer and SoundPool, which play it (`SoundReader`; `AudioMixer` on ART). It needs no library, so it is listed wherever sound is not off. `MediaCodecsTest`, `MediaCodecParityTest`.
- `MediaSound` is a player's sound. The player's clock leads; the sound begins at the place it is told and runs beside it, on a
  thread that lives while it plays. A loop runs through and is as long as the
  player's clock has it (a codec's padding is cut, a movie's shorter sound is followed by silence), a pause is heard within 60 ms, and at the end what is left is played out, for
  half a second at most, or until the same player starts another sound. A track that begins later than its file, or has a hole in it, is silent there. One thread at a time reads an app's
  MediaDataSource, and one more waits for it, however often the player starts while that reader is stuck. It keeps one track number for `audiowatch` until the player is released: a number released is never heard
  again by a listener of Opus (`OpusTap`).
- `ShadowSimSoundPool` decodes each sound once (the first megabyte, as a device) and mixes the pool's streams at 48 kHz into one
  output, on a thread that ends a second after the last stream. Its packets follow one another whatever their times, as in AOSP's
  `Sound.cpp`: loops, rates, volumes, priorities, `maxStreams`, autoPause.
- `SoundOut` is the output of both, CoreAudio's or `VirtualOut`'s clock, with the stream's volume (`StreamGains`) and `--audio mute`.

A pool decodes a sound when it is loaded. Otherwise nothing is decoded or mixed while nobody could hear it: on Linux without a
listener, or on a Mac under `--audio mute` without one, a player and a pool are clocks, and a listener that comes later hears them from where they then are. A test run and `--audio off` have no such
sound; a pool's listener is called there too, and `play` gives a stream.

The sound follows the speed the player keeps (above), and its pitch rises with it. `setNextMediaPlayer` starts the next
player at the end, and `MediaPlayer.create(context, R.raw.x)`, which comes as an `android.resource://` path, is opened with
the app's resolver.

Checked by `scripts/sound-check.py` (`ci-smoke.sh`): `testapks/sound-fixture` plays a tone of another pitch in each format,
and the pitch, length and level of what `audiowatch` gives are compared, for a loop, pause, seek, speed, volume, a next
player, a voice call's stream, a loop's exact length, a late track, one with a hole, one that ends early and a slow MediaDataSource too, and for a
SoundPool's sound, its rate, loop and the loop's exact length, autoPause, autoResume, stop, priorities, a place that is held until its sound has played (with a listener, without, and when it leaves), and a mix louder than 16 bits hold until its volume is applied (`setVolume` and the calls for one stream's pause, rate
and loop are not checked). `MediaProbeCheck` has FLAC's samples against the MD5 in the file, each way to join two channels, 24 bits, its seeks, a damaged, a shortened and a cut out file, one of false frames and one of no stated length (ART's: `AudioMediaParityTest`), Vorbis's transform and seek, an Ogg Vorbis that was cropped, an MP4 cut to begin 13 hours in, a loop at 20 times the speed, where a
codec's sound begins and ends and where a seek lands (MP3 of a low bit rate, AAC, Opus in an MP4 and laced in a WebM), an Opus header's gain, an Ogg Opus shorter than its first packet, 25 minutes of AAC
without a hole, a WebM's end and lead-in, and a hole after a late start, and that a WebM's
length is read without its samples (unless its header has none, as in a live recording).

Not done: FLAC in an Ogg; AMR, MIDI, MP1 and MP2, ADPCM, A-law and mu-law WAV, Opus of more than two channels or of several streams, and Vorbis in a WebM (silent, with a line in the log); a MediaDataSource of unknown
size (silent, 1 s long); a speed changes the pitch too, whatever
`PlaybackParams.setPitch` says, and one that leaves under 1000 samples a second plays faster than the clock; VolumeShaper, aux effects and equalizers.
Each start and seek of an MP3 or ADTS file walks its frames again from the beginning. A SoundPool resamples linearly, and a sound of a format not decoded plays silently, as loaded. A MediaPlayer's first sound in a process begins up to 0.2 s late, as its classes load.

Two Robolectric timing fixes matter here. Calling `start()` again while playing used to rewind to the last start.
Each turn of a loop scheduled the next end twice, so a 100 ms loop occupied the main thread after about twenty
turns. Each event is now queued once. Another one that is overdue stays queued (`anOverdueEventStillRuns`).

`AudioTrack.getPlaybackParams` had the same fault from another cause: Robolectric's shadow returned a field nothing
had set, which the census cannot see. `ShadowSimAudioTrack` returns the same defaults and merges the same way
(`PlaybackRates`). It keeps the values only: the sound still plays at normal speed, and no value or state throws.

The framework's own reading and writing of movies: `MediaExtractor` (`ShadowSimMediaExtractor`), `MediaMuxer`
(`ShadowSimMediaMuxer`) and `MediaMetadataRetriever` (`ShadowSimMediaMetadataRetriever`), in test runs and running
instances. Robolectric's are props: an extractor with no tracks but those a test adds, a muxer that writes the bare
samples one after another (no player opens the file), a retriever that knows what a test told it. An app that remuxes
what it downloaded (fragments into a plain MP4) saved a file nothing could play. Now `Mp4` reads the ISO family (MP4,
M4A, MOV, 3GP; whole and fragmented, `sidx`/`mehd` durations, edit lists, rotation, iTunes tags) and `Mp4Writer` writes
MP4 and 3GP (H.264, HEVC, MPEG-4 video, AAC; B-frames by `ctts` and an edit list, orientation hint, location; `moov`
at the end). Samples come out of the extractor with start codes and `csd-*` buffers, in decoding order, as from a
device. Frames of `getFrameAtTime`/`getScaledFrameAtTime`/`getFrameAtIndex` are decoded from the key frame before by
the decoder MediaCodec uses (`Frames`), so one the platform has no decoder for is null. Any source is opened again by
its descriptor's path (`MediaInput`, `Descriptors`): the app may close its own right after `setDataSource`, as on a
device. What a test registers (`ShadowMediaExtractor.addTrack`, `ShadowMediaMetadataRetriever.addMetadata`/`addFrame`)
answers for its source as before. An Ogg file's Opus is read too (`OggOpus`: a voice note; packets across pages, the times
from the granule positions less the lead-in; `scripts/check-media-probe.sh` has the odd files), and a WebM's Opus, VP8, VP9 and AV1 tracks (`WebM`: laced blocks and the unknown
lengths of a live recording too; formats as AOSP's MatroskaExtractor gives them, so a file without a duration says 0). VP8 and AV1 have
no decoder here. A WAV's and a `.flac` file's track is raw PCM of 16 bits, whatever the file has (8 to 32 bits, floats), as Android's own
extractors give it to an app: only mediaserver gets floats (`Pcm`, one class for both engines, issues 1899 and 1955). A piece is 32 KB of a WAV, or a FLAC's frame, and a seek goes
to the sample itself. A-law and mu-law come as they are, with a mime of their own and no decoder; a WAV of ADPCM has no track. Both engines list a decoder for
`audio/raw`, as a device does, which gives PCM back as it came: an app's usual loop of extractor and codec works on such a file. An MP3's and an ADTS file's track is its frames
(`MediaProbe.extracted`, for both engines too): an MP3's without the Xing or Info tag in front, which holds no sound, and ADTS's without their headers, whose facts are in `csd-0`. All
this follows AOSP's `WAVExtractor`, `FLACExtractor`, `MP3Extractor` and `AACExtractor`, read and not compared on a device. Not done there: an MP3's `encoder-delay`, `encoder-padding` and `bitrate`,
its ID3 tags, and MPEG layers I and II. Not done: other containers (an extractor finds no tracks in Ogg Vorbis and MPEG-TS; Matroska's H.264, HEVC, AAC and Vorbis
tracks are left out; MediaMetadataRetriever knows nothing of WebM),
a muxer keeps Robolectric's bare samples for WebM, Ogg and HEIF, and for AMR, H.263, AV1 and Opus tracks in an MP4;
stderr says so once), encrypted samples,
`getImageAtIndex`, embedded pictures. `MediaFilesTest` in the suite (tracks, samples, a round trip through the muxer, a
frame). MediaStore's columns and thumbnails use the same code (`MediaFacts`, storage-and-device.md).

`MediaMetadataRetriever.getFramesAtIndex` sorts the samples by presentation time once per call (ties keep decode
order). On a Mac, `Frames.Batch` feeds VideoToolbox from the preceding key frame through the first requested
sample, then continues from there. A different key frame starts a fresh decoder as for a single picture. With
B-frames a later picture can come out first. The batch keeps only pictures the caller asked for, by sample
number, and reports a missing one when its turn comes. A short read fails the picture that needed the read.
The call releases the decoder, input buffer and any unreturned pictures. Single pictures, Linux (libavcodec
can hold a picture until the decoder drains) and reads that still call the app's `MediaDataSource` (a repeat read
can fail) keep decoding each picture separately. `MediaFilesTest` checks the picture numbers, rotated RGB_565
pictures across a key frame against separate reads, a file cut short and a source that fails on a repeated read.

Measured on a Mac (2026-12-26, headless, medians of four interleaved pairs). Reading frames 0 to 119 in tens
from a synthetic 720p30 H.264 MP4 with B-frames took 1.88 s before and 0.32 s after with a key frame every 30,
5.46 s and 0.63 s with one key frame in the clip. Sixteen separate `getFrameAtIndex` calls took 252 and 253 ms.
Pixel hashes matched, including across a key frame, in a fragmented MP4 and with rotation and RGB_565. A cut
sample and a sample replaced with zeros failed at the same respective indices as before.

Recording and synchronisation (issue 940):
- `ShadowSimMediaRecorder` writes MP4 or 3GP through `Mp4Writer`. A path or an open file descriptor works.
  The recorder's input Surface, its own or a persistent one (`setInputSurface`), is an `InputSurface` ("Encoders" above): it takes
  what OpenGL and a Canvas draw, Camera2 frames from `FakeCamera`, and pictures a decoder
  releases to it. `H264Encoder` encodes them, timed from `start`: a picture's time counts on `System.nanoTime`'s clock or `SystemClock`'s,
  whichever it is nearer to, and one from before `start` is dropped with a line on stderr (MediaCodecSource's `skip-frames-before`). Pause time is taken out. The
  sound is what the simulated microphone hears (`MicTrack`, "Microphone" below). Without `--mic` the track is AAC-LC silence (mono or stereo), generated at stop from the
  elapsed recording time, and `KnownGaps` says so. No legacy Camera, file rollover or size
  and duration callbacks. `ShadowSimCamcorderProfile` gives both profile APIs the fake cameras' listed
  sizes up to 1080p, 30 fps, H.264 and AAC. No high-speed or time-lapse profiles.
- `ShadowSimMediaSync` leaves the audio queue, writes and callbacks to the framework. Its clock follows
  AudioTrack's playback head, or elapsed time from the first picture for video alone. A codec releases
  pictures to its input Surface with presentation timestamps in ns. Four pictures can wait for the output
  view, each copied before the decoder reuses its bitmap. Normal speed and pause only, no resampling.
  `createAudioThread` runs the framework's method with `mAudioLock` already held. The framework starts the audio
  thread, then takes the lock and waits with no condition, so on a busy machine the thread could notify before
  the wait and `setAudioTrack` never returned (a suite with `--shards 4` hung there). A debugger holding the caller between
  `start()` and the lock made `setAudioTrack` hang before the change; it returns after it. Android has the
  same framework code, so a device can hang there too.
  `MediaCaptureTest#theAudioThreadCannotNotifyBeforeItsCallerWaits` holds `mAudioLock` and checks that no audio
  thread starts until the caller gets it: 10 of 10 runs failed without the change.
- `MediaHttp` fetches finite HTTP(S) sources through `Net.openConnection` into an unlinked temporary file,
  so extractor, retriever and player see the same bytes as for local files. The download runs during
  `setDataSource` for the extractor and retriever, and during playback preparation for MediaPlayer
  (`prepareAsync` runs it on `apksim-media-download`, reset and release discard late results).
  The limit is 256 MiB, with a 30 s deadline checked between reads. No live streams, ranges, native shared memory or redirects with app headers
  or cookies. MediaPlayer still has no pictures.
- `MediaCaptureTest` reads recorded sound, decodes a Canvas recording, checks MediaSync's audio callback
  and clock, and serves a movie with a required header on loopback. `CameraTest` checks profiles and
  Camera2 recording with `--camera fake`. A separate Mac check sent one decoded H.264 picture through
  MediaSync to a TextureView. It stayed off screen while paused. With a timestamp 100 ms after the
  first audio sample, the picture arrived when the audio playback head was 107 ms into the track.

On Linux (issue 229) the video decoder is libavcodec (FFmpeg 7.1.5, only the decoders in the Dockerfile's
`VIDEO_DECODERS` and swscale: H.264 alone by default, so the published image lists no HEVC decoder and logs one line
saying so; `--build-arg VIDEO_DECODERS=h264,hevc` adds it, and `VideoToolbox.hevcAvailable()` finds it by opening one;
built in the Dockerfile's build stage and linked statically into `libvtdecoder.so` with private symbols:
`native/linux/avdecoder_linux.c`, the same JNI class). libavcodec returns pictures in presentation order, later than
the input that carried them, where VideoToolbox returns one per input and Java reorders; so behind
`VideoToolbox.REORDERS` (`!HostOs.MAC`) `Decoder` sends each input (`nativeSend`, with a sequence number in place of
its pts: two DECODE_ONLY inputs may share a pts), receives every finished picture (`nativeReceive`) into `held` with
depth 0, counts pictures still inside the decoder in `held()` so an input buffer is reserved for each, drains at end
of stream and resets on flush (`nativeReset`). Every such branch is behind that flag: the Mac path is as before. One
decoding thread (frame threads would add pictures of delay the 4 reserved buffers cannot carry); 1080p60 plays at 60
with no drops in both images (docs/linux-docker.md "Video" has the numbers). `selftest`'s order check there is that
every pts leaves once (it labels inputs in decode order). Linux has AAC/MP3 decoders (libavcodec, docs/linux-docker.md "Audio") but no audio output.
libwebrtc's H.264 on Linux is the same library: `VtH264Decoder` sends each access unit with its capture time as the pts
and delivers every finished picture under the time it came back with, as limited-range I420 (`nativePictureToI420`: a
copy, or swscale for the full range many cameras send). Without B-frames a picture comes out of the call that sent it;
with them libwebrtc drops those that arrive out of capture order (two B-frames: ~9 of 25 a second drawn, the picture
right). `SimEglRenderer` converts with `i420ToRgba`, which Linux also lacked, so no codec's frames could be drawn there.
`native/linux/avdecoder_linux.c` keeps up to 8 idle scalers, one taken per conversion, so streams of different sizes
neither wait for each other nor rebuild theirs. FFmpeg 7.1.5's swscale writes in blocks, so two kinds of picture are
converted between padded buffers and their own columns copied out. RGB at the picture's own size, when the width is no
multiple of 16: the x86 code wrote up to 60 bytes past the end (the heap was corrupt and the process crashed, seen in
CI with WebRTC frames of odd shapes) or left out the last 1 to 7 columns, the NEON code left out the last column of an
odd width. And anything less than 16 pixels wide, I420 included: up to 14 bytes past a plane's end. Scaled output of
16 or more needs none of it. A 1080x1920 picture takes 0.6 ms on arm64 (1.4 ms before) and 0.9 ms on x86_64 under
Rosetta (0.6 ms before). Checked by `scripts/webrtc-check.py` on `testapks/composeapp/webrtc` (test-app.md), in
ci-smoke's app leg. The build stage runs `native/linux/avdecoder_check.c` on `testapks/media-fixture/clip.h264`
(B-frames, pts, size, colours, the I420 conversions, a reset, and `check_widths`: every pixel, and the bytes after
them, at 70 widths and in five formats; `.h265`
too when HEVC is built, else it checks HEVC does not open).
Rotation (`MediaFormat.KEY_ROTATION`, which MediaExtractor and Media3 set from the container: a phone records upright video as a
landscape picture to be turned by 90). In AOSP (android16-release, read, not compared with a device) a decoder never turns pixels: it
gives the Surface's buffers a transform (SurfaceUtils.cpp's `setNativeWindowRotation`, Codec2's CCodecBufferChannel.cpp), and whoever
reads the buffers decides:
- *A view* shows them turned: SurfaceFlinger for a SurfaceView, HWUI for a TextureView (`getBitmap` and PixelCopy too). So does
  `Decoder.draw` when a view shows the Surface: the picture is converted at the view's size, with the sides swapped for 90 and 270, into
  one kept Bitmap (`unturned`), and that is drawn turned into the pooled one, which the view still blits 1:1. Turning as the
  view draws would need no copy, but the raster thread then samples every pixel. Media3 leaves the turn to the decoder (it only swaps the
  size it reports), so its views and a `TextureView` or `SurfaceView` of the app's own need nothing else. Flutter's video_player in a
  platform view gives ExoPlayer a SurfaceView's Surface, the same way, but was not run.
- *MediaSync* hands each buffer on with its transform (MediaSync.cpp's `renderOneBufferItem_l`): turned when its output is a view's.
- *An encoder's input Surface* takes the buffers as decoded: GraphicBufferSource.cpp never reads the transform. Here too, and the app
  says how to turn the new movie (`setOrientationHint`).
- *An ImageReader* gives the pixels as decoded (the transform is a hidden field of the Image), and *a SurfaceTexture an app reads itself* has them
  so in its texture, with the turn in `getTransformMatrix`. Here both get them unturned too, as no view shows them. Not done: the turn in the matrix, so an
  app that draws such a texture by its matrix shows the video on its side.

A value that is no multiple of 90 is no turn, and -90 is 270, as there. Cost, a 1080x1920 clip at 60 a second through ExoPlayer in an 822x1461 view on a
busy M-series Mac: 5.2 ms a picture on the player's thread with a rotation of 90 against 1.6 ms for the same clip coded upright, none dropped; no difference on the raster thread.
`MediaCodecsTest` checks these by pixels: a TextureView for each angle, MediaSync, an encoder's Surface and an ImageReader (not a SurfaceTexture an app reads itself); `TurnedVideoActivity` of
`replaced-class-fixture` has a SurfaceView, which has a surface only in a running instance. `VideoView`
has no picture to turn (MediaPlayer draws none).
WebRTC's renderer (`SimEglRenderer`, in place of `EglRenderer`) shows a frame as the original's matrices do (read in the bytecode of
stream-webrtc-android 1.3.10: `renderFrameOnRenderThread`, `VideoFrameDrawer.drawFrame`; not compared with a device), the same for every
target: turned clockwise by `VideoFrame.getRotation()`, cut around its middle to `setLayoutAspectRatio` (0: not cut), mirrored
(`setMirror`, `setMirrorVertically`) as it is then seen, and stretched to the target. A `FrameListener` gets all of the frame, turned
and mirrored, not cut. Targets are what `VideoSurfaces.textureOf` knows: a TextureView's SurfaceTexture, or a Surface of one, of a
SurfaceView (`createEglSurface(Surface)`, which `SurfaceEglRenderer` calls for libwebrtc's own `SurfaceViewRenderer`; that view was
empty before), of an encoder, which gets the frame's time when `init` asked for it, or of an ImageReader or a SurfaceTexture the app
reads itself (`SurfaceTarget`; Flutter's flutter_webrtc draws into such ones). Those last two get pictures of exactly their buffers'
size, as from an EGL surface, and `clearImage` sends them one of its colour. Overloads call each other only where the
original's do, as an app's subclass may override one to call another (`createEglSurface(SurfaceTexture)` with a Surface it makes). Cut and scaled down to the view by libyuv, with
the sides swapped for 90 and 270; a turn or a mirroring is one more draw through a kept Bitmap (`unturned`, as a decoder's), and a frame
that needs neither costs what it did.
An app that turns or mirrors its view itself has frames without the rotation, or would be turned twice on a device too; a stream
without a rotation in a view with no layout ratio is drawn as before. `scripts/webrtc-check.py` checks all of it by pixels on the
`webrtc` module's `webrtc://views`, that case and an ImageReader's image too, and that a SurfaceTexture the app reads itself gets each frame with its time, that `clearImage` and `releaseEglSurface`'s callback come after a frame
being drawn (as on the original's one render thread; without the wait it covered what the app drew next), and a stream sent with a rotation in a `SurfaceViewRenderer`.
Not done: flutter_webrtc itself was not run on this (its app needs a second peer); the local camera's frames, held in a GL texture (`TextureBuffer`): with
`--camera fake` a `Camera2Capturer` starts, but its `SurfaceTextureHelper` hears of no frame, and with `--gles on` `SurfaceTextureHelper.create`
gives null (`generateTexture: GLES20 error: 1280`, an invalid enum: probably the external texture; both tried once, by hand). Once such frames do arrive, their `toI420` needs a real EGL
(flutter_webrtc's camera was flat green without one, on another branch); an app's own `GlDrawer`; `setFpsReduction` and `pauseVideo`; `clearImage`'s colour on a view, and `clearImage` on an encoder's Surface (no picture, where a device's gets one). In a test
run (`--instrument`) a SurfaceView has no surface, so a `SurfaceViewRenderer` shows nothing there.
Control commands: `video` (decoded/drawn counts, surfaces, `codecsConfigured` (all video codecs so far), each view's own `pictures=N` and `no codec attached` until a codec (configured with it or moved to it) or a publisher reaches it; MediaCodec counters with decode/draw ms, the video decoders
MediaCodecList lists (`listed`), and each live
codec's output: a view size, or `untracked` when the player moved it to its own placeholder surface, i.e. it has no
view to draw to; once a video codec has been configured, a laid-out view still with neither after 3 s gets one stderr
line, once per view, from the daemon thread `apksim-video-watch`), `webrtclog [info|verbose]`,
`selftest [file]` (native scaler, colour order; with a `.h264`/`.h265` file MediaCodec onto a Surface, with an ADTS
`.aac` or `.mp3` file MediaCodec into AudioTrack, checking the sound took real time and that releasing a track while
another thread is blocked writing to it returns the write (`ShadowSimAudioTrack` frees the stream only once no native
call on it is in progress: before, the writer read the freed stream); `scripts/make-media.sh` writes 2 s
clips to `work/media`), `nodes` (accessibility tree: text, hints,
fields, clickables with bounds, of the windows accessibility reports, so not what a dialog covers; `nodes all`: every
window; `tap-text` looks there too), `logcat on|off` (app's android.util.Log to stderr; `APKSIM_LOGCAT=1` at launch).
ELF natives whose stack arguments differ between Apple's and AAPCS64's conventions (more than 8 integer or 8 FP
arguments) are bound through trampolines in `jnibridge.c`; without them they read garbage and crashed. Variadic libc
functions an APK imports need a `THUNK` in `bionic.c` (AAPCS va_list) or they fall through to libSystem, which reads
the arguments the Apple way (`syslog` then crashed in `strlen`). `scripts/so-imports.py APK` lists the imports;
check new variadic ones against `bionic.c`. Condition variables keep the clock `pthread_condattr_setclock` gave them
(`CondShell`): Apple's `pthread_cond_timedwait` reads deadlines as wall-clock time, so a monotonic deadline becomes a
relative wait. It used to return at once, and two of WebRTC's threads spun a core each for as long as an app with
libjingle ran. `jnibridge.c`'s `fill_args` parks a native thread that calls into Java once the VM is exiting (JVMTI
then gives no signature; reading it crashed short test runs' exits while WebRTC's threads were starting). `syscall()` (`s_syscall`) takes Linux arm64's numbers: gettid, getpid, getrandom,
futex WAIT/WAKE (on `os_sync_wait_on_address`), the PI locks (native.md "Futexes that know their owner") and the rest of `rawsyscalls.c`'s table; what that lacks is ENOSYS. libc++abi's guard for function-local
statics needs the first two: with gettid -1 on every thread, two threads meeting at one static aborted an app now
and then at WebRTC start ("__cxa_guard_acquire detected recursive initialization", which it logged via syslog).
libjnigraphics (`native/jnigraphics.c`, the same file in the Linux build; `NativeBitmaps` for the Java side):
`AndroidBitmap_getInfo`, `lockPixels`, `unlockPixels`, `getDataSpace`, `compress`, and `getHardwareBuffer` (always
BAD_PARAMETER: no hardware bitmaps). They were unresolved stubs, so Fresco's postprocessed images (`nativeCopyBitmap`
locks two bitmaps) never loaded. Robolectric gives no pixel address, so the first lock of a Bitmap copies its pixels
(`copyPixelsToBuffer`) into memory of ours, ARGB_8888 turned from the Mac's BGRA into Android's RGBA; locks nest and
are shared across threads (one copy per Bitmap); the last unlock turns it back and, if it changed, copies it in
(`copyPixelsFromBuffer`, which bumps the generation ID GpuBitmaps keys its copies by). Java writes made while native
code holds a lock are not seen by it. Checked by `NativeBitmapTest` in the suite with `testapks/bitmap-fixture` (an NDK
library, built by its `build.sh` into the test app's `jniLibs` for arm64-v8a and x86_64; the `.so` files are committed).
Recorded HLS clips (4K H.264 at 20-25 fps plus 8 kHz AAC, checked 2026-11-03) play at their frame rate, in step
with the audio clock, and seek. Drops with sound on (0-7%) came from the stream: its audio timestamps jump ~240 ms at
segment joins (logcat: "Unexpected audio track timestamp discontinuity") and Media3 moves its clock to match.
Apps that sign in on every cold start can be signed in by apksim itself (`Autofill.java`): it reads
`work/autofill/<package>.properties` (mode 600, written by the owner), finds fields by their label/placeholder in
the accessibility tree, fills them, checks they stuck, presses `submit`, and logs field names only. Field and submit
matching prefer on-screen nodes (direct text/hint/description, placeholder, or label above a field) and fall back to an
off-screen direct match when no on-screen match is present, so clipped duplicates ahead of the visible form are skipped
(`apksim://login?clipped=1`) while a form whose only field or submit button sits below the fold still signs in
(`apksim://login?belowFold=1`; both checked in `ui-inspect-check.py`). The `autofill` command answers
where it is (`waiting`, `filling`, `done: filled A, B; pressed X`, `gave up: ...`, `disarmed`, `idle: ...`, or none
saved / `--no-autofill`), `autofill off` stops it looking if nothing is typed yet, and `autofill on` has it look again
for 10 s (nothing else re-arms it: a `restart` alone does not). `crawl.py --autofill` sees each start's sign-in through
before reading a screen, disarms it, stops the walk (exit 2) when a filled form's password field stays, and refuses
anything that records the network, as recordings keep request bodies (docs/crawl.md "Signed-in walks"; the test app's
`apksim://login`, `tester` / `apksim-test`, `LoginActivity`, checked by `crawl-check.py`); without it the crawler passes
`--no-autofill`. `autofill fill FIELDS` hands it a sign-in instead of the file (`Autofill.given`; FIELDS URL-encoded as a
form is, `Label=value&...&submit=Button`, so a value keeps its spaces), looked for for 10 s as `autofill on` does, also
under `--no-autofill`, which keeps only the owner's file out: serve and beam tabs may send it (a dashboard's saved
accounts), and the instance logs its length, not its text (`serve-check.py` signs `apksim://login` in from a tab). Never read,
print or edit the owner's file, and never type the owner's password: if it is missing, ask the owner.

## Audio devices
ART's Sound lists the speaker first and an earpiece on phones and foldables. The output ports
have no fixed profiles. The mixer properties give the sample rate and frame count. The simulated
microphone describes mono PCM at 48 kHz. SoundTest and six AudioDevicesTest cases cover route
changes, posted device callbacks and minimum volumes. A seventh needs Robolectric shadow APIs.
Sound submits route changes in order outside its state lock. A listener that switches the
route inside a callback cannot overtake the earlier change for another listener.

`AudioDevices` and `SystemBroadcasts.ShadowSimAudioManager`, in test runs and running instances. `getDevices` lists a
built-in speaker and, on a phone or foldable, an earpiece; an input only with `--mic` ("Microphone" below; without it
`android.hardware.microphone` is false). Output is 48000 Hz, 512 frames at a time (CoreAudio's default I/O buffer): PROPERTY_OUTPUT_SAMPLE_RATE and
PROPERTY_OUTPUT_FRAMES_PER_BUFFER, which were null, and `AudioTrack.getNativeOutputSampleRate`, which was 0. A call goes
to the earpiece (the speaker without one) until the app chooses: `setCommunicationDevice(speaker)` and
`setSpeakerphoneOn(true)` are one choice, as in AudioDeviceBroker, and OnCommunicationDeviceChangedListener hears it; `setSpeakerphoneOn(false)` ends the speaker's
choice only, and a headset chosen stays (AudioDeviceBroker, read, not run on a device with one). The
choice is kept per AudioManager (per context), speakerphone for all. Alarm and voice-call volume stop at 1. Robolectric's
setters win, an empty list too. `AudioDevicesTest` (three of its tests pass on the emulator too). `registerAudioDeviceCallback` posts the devices there are
to its handler (the main thread's without one), as a device; Robolectric called back from inside it. Not done: the route does not change what is heard,
`AudioTrack.getRoutedDevice`, a wired headset coming and going. Bluetooth headphones do (`ClassicBluetooth`, docs/bluetooth.md):
their outputs are listed after the built-in ones, media goes to the A2DP one, every AudioManager's callbacks hear of
them on their handlers, and a call sent to a headset that goes falls back to the device's own choice. Devices a test
adds through Robolectric's shadow are still told from inside its call, not on the handler.

## Microphone
`--mic off|synthetic|live|FILE.wav` (`Microphone`, `ShadowSimAudioRecord`; -Dapksim.mic, warm launches too) declares
android.hardware.microphone and lists a built-in microphone in `getDevices`. AudioRecord then hears `synthetic`, a pattern
of whole numbers a test computes for itself, or a 16-bit PCM WAV file: its channels mixed into one, resampled by linear
interpolation to the recorder's rate, heard once and followed by silence. The Mac sandbox keeps the runtime from reading
`~/Desktop` and `~/Documents`, so a file there is refused. The host's microphone is never opened. `mic
[synthetic|file PATH|off]` switches it while the app runs; `off` is silence, as Android's microphone privacy toggle gives. A
serve or beam tab cannot send `mic`, and those servers do not take the option: both name a host file.

RECORD_AUDIO is needed (denied: `native_setup` fails and the recorder stays uninitialized), PCM is 16-bit or float. Reads
follow real time, counted from startRecording(), also in a test run, whose simulated clock does not move for them: a
blocking read lasts as long as its sound and `stop()` ends it (with 0 when the next startRecording() is there first), a
non-blocking one answers what there is, and a ByteBuffer that is not direct gets 0. Nothing is lost
when an app reads late, where a device's buffer runs over, so a slow machine hears the same samples. Each
startRecording() begins the input again, and a switch is heard from when it was made, however late the app reads. Robolectric's `ShadowAudioRecord` is final, so `ShadowSimAudioRecord` stands in its
place and asks it for its source: one set with `setSource` wins, and without `--mic` everything is as below.

Checked: `AudioRecordProbeTest#syntheticMicrophoneEndToEndAcceptance` and `MicrophoneTest` (`-e mic synthetic -- --mic
synthetic`; ci-tests.sh). Not done: AAudio or
OpenSL ES input, `SpeechRecognizer`, `getTimestamp`, marker and period callbacks, `getRoutedDevice`, `getMicrophones`, a
permission revoked while recording.

`micwatch` (`MicFeed`, both engines) makes a control connection the microphone's source, for a program with a sound of its
own: a test, or a page or window that has the person's microphone. apksim never opens that one itself, so asking the
person is the program's part. It is told `mic recording` and `mic idle` (the state now first), so it can ask only when an
app records, and sends `pcm RATE BASE64`: 16-bit little-endian PCM of one channel, at 8 to 192 kHz. From the first such line until `end`, or until it
hangs up, every recorder hears that instead of `--mic`'s input, which goes on under it; what was sent before the end is still heard. `--mic live` is silence until then. The
program that sent last wins, and what an earlier one had sent ahead is dropped. A wrong line is answered with `error: micwatch: ...`; right ones get no
answer. ART ends a connection whose line is longer than 64 KB, so send tenths of a second.

Pieces are heard one after the other from the moment the first came. A recorder that has caught up waits for a late piece,
half a second at most; then it gets silence for what is missing, and the next piece is heard from when it comes. Pieces that a stall
held back and that then come at once keep their own pace, so the sound stays that much later until `end`. Ten seconds are
kept for an app that reads late, and what comes more than ten seconds ahead is dropped. A recorder at a lower rate hears the mean of
the samples between two of its own, so a voice at 48 kHz aliases less at 16. ART's MediaRecorder leaves what a
late piece may still fill for its next turn, and takes what there is when it pauses or stops. It hears in real time: when a test run skips Android's clock ahead, what is missing at the end is silence, or goes on with `--mic`'s input when no program is heard. The `restart` command makes the activities again in the same process on both engines: the connection stays, and so does what it sent. An app that restarts itself (`Restarts`, ART's `AppRestarts`) gets a new process or guest, which ends the feed, as the app's end does: the program connects again. `apksim serve`
does not pass it on to a tab.

Checked: `scripts/mic-check.py` on each engine: testapks/mic-fixture's 16 kHz AudioRecord hears 700 Hz sent at 44.1 kHz, without a
gap where a piece came 0.3 s late; a second program takes over, also from one that sent seconds ahead; `end` and a lost connection give the
microphone back; refused without `--mic`. ART's MediaRecorder: also `AudioMediaParityTest`, on a Mac. Not done: an app's other processes (`android:process`), each of which has a
microphone of its own that no feed reaches; a call for it in the JVM client.

`AudioMediaParityTest` switches to a numbered WAV while a program feeds silence. The first sample after disconnect
shows how far the WAV advanced underneath the feed. The check reads through the disconnect plus 100 ms. A fixed
500 ms read missed the switch on a slow runner, reproduced on Linux by delaying the switch by 175 ms.
The reads of a program's sound and the check of two switches count from the clock in the same way (issue 1870).
`sourceWhileBehind` does the same for MediaRecorder (issue 1870). Its file was a tone of 200 ms, put in 50 ms before the
program hung up. A program's end that came 100 ms late left none of it in the recording, as what is awaited covers it: all 16
failures under load were recordings without the tone, and none was a late player. Its file now lasts 10 s and
gets louder by 3 a ms, so the decoded recording shows when the file began (between the clock's two bounds in 60 runs of 60
under load, with FFmpeg's AAC), and is played from there.

`MediaRecorder` hears the same input. On the default engine a thread reads it as it is heard (`video/MicTrack`) and encodes AAC-LC, at 64 kbit/s a
channel when the app sets no rate. What is heard during `pause()` is left out. `getMaxAmplitude` is the loudest sample since the last call and 0 for the first, on
both engines. A call's sound (VOICE_UPLINK, VOICE_DOWNLINK, VOICE_CALL) and REMOTE_SUBMIX stay silent. Without RECORD_AUDIO
`setAudioSource` throws on both engines, as on a device, but only with `--mic`. On a desktop each app needs its own, for an AudioRecord
too; one that is made on a thread of the app's own is checked against the first app's. At more than 48 kHz, with `--audio off`
and without an AAC encoder the track stays silence (the default engine says so on stderr). It hears in real time, as an AudioRecord does: in a test run whose
simulated clock jumps ahead, the rest of the track is silence. With `--mic`, a recorder that a test leaves running is stopped before the
next. `process-death` ends every one of the app's that records, whatever its source, on both engines, and on a desktop
leaves the other apps' alone: Android's would end with the process. So does the crash of a desktop's app. Their files are finished
before the app is made again, as it may record to the same ones. For the app such a recorder still records until its own `stop()`,
which then writes nothing: ART destroys the old activities later, a covered one only when it is uncovered, and on either engine a
service may hold one. A video recorder's Surface takes pictures until then too, which go nowhere. On the
default engine one that the app forgot ends once its finalizer runs. If it hears the microphone, the process ends it before that too, with its file closed but not finished; ART's own turns keep it. Checked: `scripts/mic-check.py`, a memo with a pause, which the app decodes itself (ART on a Mac only, as it has no AAC encoder
elsewhere). Not done: AMR, ADTS and Ogg files (`prepare` still throws), `setMaxDuration` and `setMaxFileSize`.

Without `--mic` (issue 1013): `AudioRecordProbeTest` in the test app records the no-input baseline
(`FEATURE_MICROPHONE` is false, `GET_DEVICES_INPUTS` is empty, `AudioRecord` falls through to Robolectric's
`ShadowAudioRecord` where `DEFAULT_SOURCE` returns the requested length without writing the buffer, and unshadowed
`native_setup`/`native_get_buffer_size_in_frames` leave `bufferSizeInFrames == 0` and do not check `RECORD_AUDIO`)
and holds the acceptance test above.

## Camera
On ART, `LegacyCamera` gives `android.hardware.Camera` the same devices as Camera2. `Camera` owns the
permission check, availability, source, 30 fps thread, counters and reset. `CameraParameters` copies
the string map on get and set, checking sizes against the launch options before allocating a buffer.
`CameraFrames` supplies sensor-oriented NV21 and JPEG (rotation in EXIF). Only the displayed preview
takes `setDisplayOrientation` and front mirroring. A texture's producer belongs to the camera, a
holder's Surface stays with the app. Preview posts at most one callback at a time to the opening
looper (main if absent). Changing callbacks, stopping or releasing invalidates queued frames.
A still replaces the next preview frame. The shutter callback precedes the JPEG, where the app can
restart preview. The focus callback reports success unless cancelled. No optical controls, RAW or
postview data, face detection or legacy recorder handoff. Both engines keep the camera busy when Camera2 takes
over from a legacy client. The old client gets an error and releasing its handle leaves the new owner
alone. The default engine uses `ShadowSimLegacyCamera` (control-commands.md, "camera"). `art/test`'s CameraTest checks permissions, availability, a black frame on
`camera off`, a holder, disconnect and reset. `scripts/art-check.py` runs the legacy-camera fixture
with two small sizes for buffered, one-shot and ordinary preview, texture delivery and JPEG decode.

`--camera fake` (`Cameras`, issue 219; `fake=IMAGE` for a still image, resolved like any path) declares
android.hardware.camera, camera.any and camera.front and lists two cameras in CameraManager, as an emulator: "0" back
(sensor 90) and "1" front (270), LIMITED, in YUV_420_888, JPEG and PRIVATE at 30 fps: 1920x1080, 1440x1080, 1280x720,
1024x768, 960x720, 640x480 and 320x240 (`FakeCamera.sizes`; the last for a small display, such as a 412x731 window:
CameraX takes no preview larger than the display, and found none; 16:9 alone made a CameraX bind that requires a 4:3 size with
FALLBACK_RULE_NONE throw before any openCamera, which an app may retry for ever: issue 414), or exactly the sizes
`--camera-sizes WxH[,WxH...]` names (`-Dapksim.cameraSizes`, warm launches too; the sensor array is their bounding box).
A preview Surface's pictures have its buffer size when the camera lists it (a TextureView's setDefaultBufferSize, kept by
`video.ShadowSimSurfaceTexture`; a SurfaceView's fixed or own size: CameraX's PreviewView lays it out at the resolution),
else 1280x720. `camera` lists the sizes. CameraX counts a size larger than the display (1440x1080 on the phone's
822x1782) as a RECORD stream, so two such use cases are no LIMITED combination, as on a device with that display. A front
camera alone with android.hardware.camera declared (it means a back camera) made CameraX refuse to start ("Expected
camera missing from device"). `ShadowSimCameraManager`: openCamera throws SecurityException without CAMERA (Robolectric
opened it anyway). A camera a test leaves open is free in the next one, and the availability callbacks still registered
hear so, as CameraX's one for the process waits for it (SimRunner's reset: Robolectric runs only its own shadows'
`@Resetter`s, `CameraLeftOpenTest`). Robolectric's CameraDevice opens and configures sessions but never produces a frame, so
`ShadowSimCameraCaptureSession` hands capture, burst and repeating requests (Handler or Executor), stopRepeating,
abortCaptures and close to `FakeCamera`, which runs them on its own thread (`apksim-camera`) at 30 fps, as a device
does: each frame takes the next single capture, else the repeating request; draws the `Scene` (colour bars, a white bar
sweeping across every 2 s, frame number and time, a black triangle at the top; or the still image; or black for
`camera off`) into each target Surface; and calls onCaptureStarted and onCaptureCompleted with a TotalCaptureResult
(SENSOR_TIMESTAMP, 3A converged, the request's modes echoed) on the callback's handler or executor, then
onCaptureSequenceCompleted/Aborted as sequences end. Timestamps are SystemClock.elapsedRealtimeNanos, kept strictly
increasing (the simulated clock may stand still in a test run): CameraX pairs Images with results by timestamp.
Targets: an ImageReader's Surface gets an Image from `ShadowSimImageReader` ("Video" above): YUV_420_888 as a device's NV21-backed planes (Y, then U and V views of one interleaved
buffer, pixel stride 2, direct ByteBuffers for native readers), JPEG, RGBA_8888, or PRIVATE without planes (its `getHardwareBuffer` has the pixels), under the
reader's maxImages (a frame with no free buffer is dropped, as the camera stalls on a device). A TextureView's or
SurfaceView's Surface gets a picture through `VideoSurfaces`, as video does, an encoder's (`InputSurface`) one of its own size, timed on `System.nanoTime`'s clock ("Encoders"; `OutputConfiguration.setTimestampBase` is not read), and a SurfaceTexture no view shows a copy for its `updateTexImage`. Orientation follows the device: an
ImageReader's buffer is the scene turned so that the rotation apps compute ((sensor + display) mod 360 front, (sensor -
display) back) makes it upright; a TextureView shows the buffer as the camera's transform turns it (mirrored for the
front camera) and CameraX's PreviewView corrects for the display with the view's transform, which `ShadowSimTextureView`
now applies; a SurfaceView's buffer is composited with the display's rotation, so it shows the scene upright.

Two framework gaps this needed: a Surface made from a SurfaceTexture had no native object, so `isValid()` was false and
CameraX's SurfaceRequest refused the preview ("invalid surface"): `video.ShadowSimSurface` gives it a negative handle that
no native code sees (every native Surface method answers for it), and answers for SurfaceNatives' JNI methods Robolectric's
runtime lacks (isValid, release threw UnsatisfiedLinkError for an ImageReader's Surface). And `ShadowSimSurfaceView`'s
holder honours setFixedSize in surfaceChanged (PreviewView waits there for the camera's resolution).
The holder's `getSurface()` is never null and is the same Surface for the view's life, as SurfaceView's `mSurface` is: invalid
until the surface comes up, valid while it is up, invalid again once the view left its window. It was null without a surface, and
Flutter's video_player in a platform view, which asks for it in onVisibilityChanged while the view is attached, ended the app
with a NullPointerException. A new surface's name and handle move into the kept object (`Surface.transferFrom`), so `tell` and
the rest go by the SurfaceTexture, which is a new one each time. In a test run Robolectric's holder has such a Surface too
(`TestHolder`), always invalid. On this engine a codec, a MediaSync or a camera that has the Surface from before the view left and came back
does not draw into the new surface, as a device's has lost its queue (no test covers it). On ART it still does: rendering.md, "Software ES 2 and 3".
When a SurfaceView's callbacks are told (running instances; issue 1079): from an OnPreDrawListener, as SurfaceView's own,
so in the traversal, after the layout, before the draw and before any message the frame posted. They were told in `draw()`
and by the message `addCallback` posts: once windows were recorded in their traversals, both told a callback added
before the view was attached, and an app whose surfaceCreated starts its thread crashed. `tell` keeps what each callback has
heard: surfaceCreated once for a surface, surfaceChanged once for a size, whether it was added before the view was
attached, later (then from a posted message, never inside `addCallback`; a device never tells it), inside another's
surfaceCreated, or twice. A view first laid out in the window's draw gets its surface in the next traversal. Hidden views get
none until they are shown. Not done: a device destroys the surface of a hidden view or a stopped activity's window, and here it stays until the
view leaves its window; a callback removed before that or while hidden, and added again, hears of it again, as it would there.
`replaced-class-check.sh` (SurfaceActivity; ReplacedClassesTest for the Surface in a test run). A TextureView's listener is told in `draw()`, as on a device.
`camera pattern|image PATH|off` and Features > Camera (Image File... opens the file panel) switch the source; `camera`
alone reports it. In test runs it is reachable through `executeShellCommand("apksim camera ...")` until the next setup.
serve accepts `--camera off|fake` as an app option and `camera pattern|off` from a tab.

`camerawatch` (`CameraFeed`, both engines) makes a control connection what the cameras see, for a program with pictures of its
own: a webcam's, a page's or a test's. As with the microphone (`micwatch`), apksim never opens the computer's own camera, so asking the
person is the program's part. It is told which cameras the app has open, `camera open back`, `camera open front`, `camera open back front` or
`camera idle` (the state now first), so it can film only then, and sends `frame BASE64`: an upright JPEG or PNG of at most
4096x4096 pixels and 16 MB, centre-cropped as `camera image`'s is. Each stays until the next one, `end`, or until the program hangs up; then the cameras see
`--camera`'s own source again, which goes on under it. The program that sent last wins. `camera off` is black whatever a program sends, and it is told
`camera idle` meanwhile, as the person asked for the camera to be off. A wrong line is answered with `error: camerawatch: ...`; right ones
get no answer. Each connection decodes on a thread of its own (`apksim-camerawatch`), and a picture that comes before the last is decoded replaces
one that waits, so a fast program is not seen later and later. Front previews are mirrored, as for any source. Nothing of this is loaded
without `--camera`. A program may connect as soon as the control port is there: it is told the first state, and its picture is decoded, once the
app's process is up. The connection outlives the `restart` command, but not an app that restarts itself.

`scripts/webcam.py [PORT]` is such a program: it films with the computer's camera through FFmpeg (AVFoundation on a Mac, v4l2 on Linux; `--device`,
`--list`), or plays a clip over and over (`--file`), only while the app has a camera open. It is a process of its own, because macOS gives
the Camera permission to the terminal it runs in, and apksim's sandbox starts no FFmpeg.

Checked: `scripts/camera-check.py` on each engine: testapks/camera-feed-fixture's Camera2 (both cameras), `android.hardware.Camera` and
ACTION_IMAGE_CAPTURE see the colour that was sent; wrong lines and a picture that is too large; a second program; `end` and a lost connection; `camera off`; a
restart; refused without `--camera`; webcam.py with a clip (where there is an `ffmpeg` command: not in the image, so not in CI). Not done: a tab's own camera in `apksim serve`, a program's pictures in an app's other
processes, and a webcam's picture in the stand-in camera app (ACTION_IMAGE_CAPTURE), which opens no camera, so webcam.py does not film for it.

Not done for the cameras in general: CameraX VideoCapture, reprocessing, the flight
recorder (no frames recorded). `CameraTest` (`-e camera fake|off` with `--camera fake|off`; CI runs both) covers
detection, the permission, Camera2 into an ImageReader (layout, changing frames, orientation, results), a recorder's and an encoder's Surface, and CameraX's
Preview and ImageAnalysis on `apksim://camera`.

## Per-instance costs (frame rate, video, audio, animations)
Launch options for what a journey may not need, each per instance and accepted by a warm launch (`Features.java`,
read again as a standby takes the launch, before the app's Application exists; else at first use). docs/parallel.md
has the measurements.
- `--max-fps N` (1-120) and `maxfps N` at run time: at most N frames a second, not 120 Hz or the display's vsync.
  The clock still follows real time and input and commands go out every 8 ms: the Choreographer's frame delay is the
  cap's interval (`Host.applyFrameDelay`; the first frame comes at once). Moving the clock only to an N Hz grid's
  lines put a tap's DOWN and UP a second apart at 1 fps, and ran a long-press timeout between them. Animations keep
  their speed in fewer frames. A video reaches the screen at most N times a second too (`apksim://video` at
  `--max-fps 10`: 10.1 screen frames a second), but every picture is still decoded and converted (59.9 a second for
  its 60 fps clip): `--video blank` saves that. The biggest lever for many headless instances: the test app's Shader
  tab, which never stops animating, costs ~0.7 of a core at 120 fps, ~0.4 at 60, ~0.2 at 30. The display's refresh
  rate the app sees is unchanged.
- `--video on|blank|off`: `blank` keeps the H.264/HEVC decoders listed and a player plays at its pace, but nothing is
  decoded or drawn (each input gives an empty output with its timestamp, in presentation order as before) and
  libwebrtc's frames are dropped before conversion (one an app asks for with addFrameListener is converted for it,
  not drawn); the TextureView stays empty. A MediaCodec takes the mode it is configured in, so `video blank`/`video on` at run time
  apply to the next codec (and libwebrtc's next frame). `off`: the decoders are not listed, as on a device without
  them (ExoPlayer then plays the clip's audio alone); launch only, since players cache the codec list. Test runs never
  list them anyway. On Linux the same switches apply to the libavcodec decoders.
- `--audio on|mute|off`: mute decodes and keeps the timing, silent; off lists no AAC/MP3 decoders and leaves
  AudioTrack to Robolectric (a launch with it cold never loads the CoreAudio library).
- `--anim-scale N`: the animator duration scale from the start (0: animations jump to their end), in running
  instances before the first activity and in test runs at each test's setup, since Robolectric resets it
  (`AnimScaleOptionTest`, CI runs it with `-e animScale 0`). Changes what a test sees: one that waits on an
  animation's middle fails, as on a device with animations off.
- `--gles on|off`: a real GLES (on in test runs by default; off falls back to Robolectric's stand-ins).
Not switchable, because unused features cost nothing: GLES loads at its first call, codecs and CoreAudio only when
the app opens one, WebRTC only in APKs that have it, network hooks one static read.

## Code notes
- `AudioFx`: `android.media.audiofx.Visualizer` (issue 514): Robolectric leaves its natives unshadowed, so `getCaptureSizeRange()` answered null and `getMaxCaptureRate()` 0, and an app sizing its capture from them died on the first play. They answer as AOSP's (128..1024, 20000 mHz, 44.1 kHz); a visualizer's setters return SUCCESS and only the capture size reads back (enabled and the modes read as defaults); it gets no data, and a size change while enabled is not refused. `VisualizerTest`.
- `video/VirtualOut`: see `AudioTap` below. In the Linux image MediaCodec's AAC and MP3 decoders and AAC encoder are libavcodec's and its Opus decoder libopus's (`native/linux/avaudio_linux.c` → `libsimaudio.so`, the codec half of `SimAudio`; `SimAudio.decodersAvailable()` vs `available()`, which is output and Mac only; `AUDIO_DECODERS` and `AUDIO_ENCODERS` build args; checked in the Dockerfile by `avaudio_check.c`: docs/linux-docker.md "Audio", issue 548).
- `video/AudioTap` (`audiowatch`, issue 532): the app's AudioTrack output as 16-bit PCM `u PRESENTED_US TRACK RATE
  CHANNELS BASE64` lines for a serve tab that asked (`/ws?audio=stream`, `Session.watchAudio`; docs/serve.md "Sound";
  `scripts/audio-tap-check.py`, `serve-audio-check.py`), or Opus packets, `o ...` lines, for a listener that sent
  `audiowatch opus` (`OpusTap`, `OpusEncoder`, `Resampler`: serve-and-beam.md "Opus"). A blocking write
  that has to wait for room goes to the output in pieces of 20 ms if someone listens when it starts: its samples are handed over once a write returns, which
  for one longer than the track's buffer was after they had been heard (`selftest long-write`, in ci-smoke's timing leg). On the Linux image the tracks run on `video/VirtualOut`, a clock with no sound device (issue 545): the head moves at the track's rate from `play()`, writes take what fits the buffer and a blocking one waits for room, so the tap and a player's pacing see the Mac's timing; running instances only (test runs and `--audio off` keep Robolectric's); `-Dapksim.virtualAudio=true` uses it on a Mac; `scripts/check-virtual-out.sh` (CI). The image's AAC/MP3 decoders are libavcodec's (issue 548), so a player's compressed audio reaches the tap too.
- `Cameras`, `camera/` (`FakeCamera`, `Scene`, `ShadowSimCameraCaptureSession`, `ShadowSimImageReader`,
  `ShadowSimCameraManager`): the simulated cameras (`--camera fake`, see "Camera").

When a backend is absent, FLAC and VP8 encoder handles can report their names.
They reject configuration and stay out of MediaCodecList. Unavailable VP8 decoders still fail at creation
so players can fall back. See `MediaCodecParityTest` and `FrameworkNativesTest`. The FLAC decoder needs no backend.
