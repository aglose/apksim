# Third-party notices

apksim itself is Apache License 2.0 (see [LICENSE](LICENSE) and [NOTICE](NOTICE)). It builds on, downloads, or (in
release tarballs and the Linux image) redistributes the components below, each under its own license. Versions are
those `scripts/setup.sh` fetches at the time of writing. Not every jar carries its own license text (Robolectric's do
not), so notices whose license requires them to travel with copies are reproduced below the table. This list is a
good-faith summary, not legal advice.

| Component | Used for | License |
|---|---|---|
| [Robolectric](https://github.com/robolectric/robolectric) (`robolectric`, `shadows-framework`, `sandbox`, `nativeruntime`, `annotations`, ...) | Android framework runtime on the JVM | MIT (some files copied from Android: Apache 2.0); notice below |
| Android framework (`android-all-instrumented`, Robolectric's build of AOSP) and `libandroid_runtime`, fonts in `work/runtime` | The framework apps run on | Apache 2.0 (fonts: see the font files' own licenses, SIL OFL / Apache 2.0) |
| [ASM](https://asm.ow2.io/) | Class inspection and rewriting | BSD 3-Clause |
| [Bouncy Castle](https://www.bouncycastle.org/) (`bcprov`) | `BKS` keystore and crypto providers | MIT (Bouncy Castle License) |
| [Conscrypt](https://github.com/google/conscrypt) | TLS provider apps expect | Apache 2.0 |
| [ICU4J](https://github.com/unicode-org/icu) and ICU's data (`work/runtime/icu/icudt.dat`) | `android.icu`, the framework's ICU | Unicode License |
| [Guava](https://github.com/google/guava), `failureaccess`, `listenablefuture`, `j2objc-annotations`, `error_prone_annotations` | Robolectric dependencies | Apache 2.0 |
| [JUnit 4](https://junit.org/junit4/), [Hamcrest 1.3](https://github.com/hamcrest/JavaHamcrest) | Test runner | EPL 1.0 / BSD 3-Clause |
| [AndroidX Test](https://developer.android.com/jetpack/androidx/releases/test) (`monitor`, `espresso-idling-resource`) | Instrumentation tests | Apache 2.0 |
| [SnakeYAML](https://bitbucket.org/snakeyaml/snakeyaml), `sqlite4java`, `javax.inject`, `javax.annotation-api`, `jspecify`, `auto-value-annotations`, `test-parameter-injector` | Robolectric dependencies | Apache 2.0 (`javax.annotation-api`: CDDL 1.1 + GPLv2 with Classpath Exception) |
| [Eclipse Temurin](https://adoptium.net/) JDK 24 (jlinked into release tarballs as `work/jre`) | Java runtime | GPLv2 with Classpath Exception |
| [ANGLE](https://chromium.googlesource.com/angle/angle) (not shipped: fetched from Google by `apksim gles install`, once its user has accepted the licences, or taken from the Android SDK's emulator) | OpenGL ES on a Mac: Flutter apps, native code, test runs | BSD 3-Clause |
| [OpenH264](https://github.com/cisco/openh264) (Linux image, loaded at run time from the distribution's package) | H.264 encoding for `apksim serve` and MediaCodec's encoder | BSD 2-Clause (Cisco's binary distribution has its own terms) |
| [libvpx](https://chromium.googlesource.com/webm/libvpx/) (Linux image, loaded at run time from the distribution's package) | VP9 encoding for `apksim serve` | BSD 3-Clause |
| [Opus](https://opus-codec.org/) `libopus` (Linux image, loaded at run time from the distribution's package; macOS uses AudioToolbox's own) | Opus encoding of the app's sound for `apksim serve` tabs that ask for it, and MediaCodec's Opus decoder | BSD 3-Clause |
| [x264](https://www.videolan.org/developers/x264.html) (Linux image built with `--build-arg ENABLE_X264=1` only; not in the published image; loaded at run time) | Optional High Profile H.264 encoding for `apksim serve` | GPL-2.0 or later |
| [FFmpeg](https://ffmpeg.org/) 7.1.5 (Linux image: libavcodec's H.264, AAC and MP3 decoders and AAC encoder, libswscale and libavutil only; the HEVC decoder too in an image built with `VIDEO_DECODERS=h264,hevc`; built from the release tarball at https://ffmpeg.org/releases/ and linked statically into `libvtdecoder.so` and `libsimaudio.so`) | H.264, AAC and MP3 decoding and AAC encoding for MediaCodec, and H.264 for libwebrtc, on Linux | LGPL 2.1 or later (no GPL parts, no external libraries; its source is the tarball named in `docker/Dockerfile`, and the object files can be relinked with a modified FFmpeg by rebuilding the image) |
| [Expat](https://libexpat.github.io/) (Linux image, `libexpat1` from the distribution's package, linked dynamically by `libexpatparser.so`; macOS uses the system's own) | `android.util.Xml.parse` with a SAX handler | MIT; notice below |
| [WebKitGTK](https://webkitgtk.org/) 4.1, [GTK](https://www.gtk.org/) 3 and [Xvfb](https://www.x.org/) (Linux image, loaded at run time from Ubuntu packages; omitted with `--build-arg ENABLE_WEBVIEW=0`) | `android.webkit.WebView` rendering on Linux | LGPL 2.1+ / BSD 2-Clause (WebKitGTK), LGPL 2.0+ (GTK), MIT (X.Org / Xvfb) |
| Mesa (Linux image) | Software GLES/EGL | MIT and others |
| [Atkinson Hyperlegible Next](https://github.com/googlefonts/atkinson-hyperlegible-next) and [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono) (`website/assets/fonts`: the documentation site; `scripts/appmap.woff2`, Atkinson Hyperlegible Next's Latin part, also in releases, the image and every app map `apksim map` writes) | The site's text and code fonts, and the app map's text | SIL Open Font License 1.1 (the license files are beside the fonts: `website/assets/fonts`, `scripts/appmap-font-OFL.txt`; a map names it in its source) |

The Compose test app in `testapks/composeapp` depends on AndroidX, Compose, Kotlin, ExoPlayer/Media3, OkHttp and
other libraries (Apache 2.0) that Gradle resolves when it is built; its `webrtc` module on
`io.getstream:stream-webrtc-android` (Apache 2.0, with libwebrtc, BSD 3-Clause). Neither ships in a release or the image.

Running an APK does not change the APK's own license, and apksim's license does not apply to it.

`native/expatparser.c` (`libexpatparser`) is a C port of Android's `org_apache_harmony_xml_ExpatParser.cpp` (Copyright 2008
The Android Open Source Project, Apache 2.0, the same text as [LICENSE](LICENSE)). Its header says what was changed.

`native/bionic_fts.c` (part of `libelfloader`) is adapted from Android's `libc/bionic/fts.c` and `fts.h`, which are OpenBSD's
(Copyright 1989, 1990, 1993, 1994 The Regents of the University of California, BSD 3-Clause). Its header has the license, and
says what was changed; the notice is below for copies without the source.

## Expat

```
Copyright (c) 1998-2000 Thai Open Source Software Center Ltd and Clark Cooper
Copyright (c) 2001-2025 Expat maintainers

Permission is hereby granted, free of charge, to any person obtaining
a copy of this software and associated documentation files (the
"Software"), to deal in the Software without restriction, including
without limitation the rights to use, copy, modify, merge, publish,
distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so, subject to
the following conditions:

The above copyright notice and this permission notice shall be included
in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

## fts (OpenBSD, through Android's C library)

```
Copyright (c) 1989, 1990, 1993, 1994
	The Regents of the University of California.  All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:
1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.
3. Neither the name of the University nor the names of its contributors
   may be used to endorse or promote products derived from this software
   without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE REGENTS AND CONTRIBUTORS ``AS IS'' AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL THE REGENTS OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
SUCH DAMAGE.
```

## Robolectric

```
The MIT License

Copyright (c) 2010 Xtreme Labs, Pivotal Labs and Google Inc.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

A subset of Robolectric's files, mostly copied from Android's sources, are under the Apache License 2.0 instead (the
same text as [LICENSE](LICENSE)) and say so in their headers.

`apksim.jar` carries modified copies of Robolectric 4.18.1 files, placed ahead of Robolectric's on the class path
(`runtime/src/main/java/org/robolectric/`): `InvokeDynamicSupport`, `ShadowInvalidator` and
`ShadowContextWrapper` (MIT, as above), and
`CppApkAssets` and `ResourceString` (transliterated from Android's sources; Apache 2.0). Each says in its header what
was changed.
