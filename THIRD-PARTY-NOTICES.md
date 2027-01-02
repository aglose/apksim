# Third-party notices

apksim itself is Apache License 2.0 (see [LICENSE](LICENSE) and [NOTICE](NOTICE)). Its releases for the Mac and its
Linux image also redistribute the components below, each under its own license. The full texts are in
[`licenses/`](licenses), which every package carries beside this file. This is a good-faith inventory, not legal advice.

**If you redistribute apksim**, inside another product or an image of your own, keep `LICENSE`, `NOTICE`,
`THIRD-PARTY-NOTICES.md` and `licenses/` with it, and the Java runtime's `legal` folder. From the Linux image, keep
`/usr/share/doc/*/copyright` for the Ubuntu packages you take. The components under the GPL, LGPL, MPL, EPL and
CDDL (the Java runtime, FFmpeg, WebKitGTK, GTK, some Ubuntu packages, five hyphenation files, the Public Suffix List,
JUnit, `javax.annotation-api`) also ask you to make their source available or to say where it is: the tables and
`licenses/` do.

The tables are written from [`licenses/components.tsv`](licenses/components.tsv) by `scripts/notices.py --write`, and a
check in CI compares that list with the jars, native libraries, fonts and hyphenation files that ship.

<!-- notices.py: begin -->

### apksim's runtime

| Component | Where | License | Text |
|---|---|---|---|
| [Robolectric 4.18.1](https://github.com/robolectric/robolectric) | Its jars, and the copies of a few of its files in `apksim.jar`: the Android framework on the JVM | MIT; files from Android: Apache-2.0 | [robolectric.txt](licenses/robolectric.txt), [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [Android 17 framework (AOSP)](https://source.android.com/) | `android-all-instrumented`, `android-all-flat.jar`, `libandroid_runtime`, `librobolectric-nativeruntime`, Minikin, `hyphen-data` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt), [android-NOTICE.txt](licenses/android-NOTICE.txt) |
| [Android framework resources (AOSP)](https://android.googlesource.com/platform/frameworks/base/) | `framework.zip` in the ART engine's jar: compiled layouts, drawables, styles, strings and bitmaps from the Android 17 SDK's `android.jar`, made by `scripts/art-framework-table.py` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt), [android-NOTICE.txt](licenses/android-NOTICE.txt) |
| [Android apksig 9.1.1](https://android.googlesource.com/platform/tools/apksig/) | `apksig.jar` in the ART engine checks APK signatures | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [ASM 9](https://asm.ow2.io/) | Class inspection and rewriting | BSD-3-Clause | [asm.txt](licenses/asm.txt) |
| [Bouncy Castle](https://www.bouncycastle.org/) | `bcprov`: the `BKS` keystore and crypto providers | MIT | [bouncycastle.txt](licenses/bouncycastle.txt) |
| [Conscrypt](https://github.com/google/conscrypt) | The TLS provider apps expect; the framework jar has a copy | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt), [conscrypt-NOTICE.txt](licenses/conscrypt-NOTICE.txt) |
| [BoringSSL](https://boringssl.googlesource.com/boringssl/) | In Conscrypt's native library | Apache-2.0; parts MIT and BSD | [boringssl.txt](licenses/boringssl.txt) |
| [ICU4J](https://github.com/unicode-org/icu) | ICU for the runtime | Unicode-3.0 and others | [icu.txt](licenses/icu.txt) |
| [Guava, `failureaccess`, `listenablefuture`](https://github.com/google/guava) | Robolectric dependencies; `android.media.internal` in the framework jar has a copy | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [Public Suffix List](https://publicsuffix.org/list/) | Guava's `PublicSuffixPatterns`, in both copies, is generated from this list. Source: https://publicsuffix.org/list/public_suffix_list.dat | MPL-2.0 | [MPL-2.0.txt](licenses/MPL-2.0.txt) |
| [Error Prone annotations](https://github.com/google/error-prone) | Annotations; also in the framework jar | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [J2ObjC annotations, AutoValue annotations, TestParameterInjector](https://github.com/google) | Robolectric dependencies | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [JSpecify](https://jspecify.dev/) | Annotations | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [javax.inject](https://github.com/javax-inject/javax-inject) | Robolectric dependency | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [javax.annotation-api](https://github.com/javaee/javax.annotation) | Robolectric dependency. Source: https://github.com/javaee/javax.annotation | CDDL-1.1 (the jar's own copy of it is 1.0) or GPL-2.0 with Classpath Exception | [javax-annotation.txt](licenses/javax-annotation.txt) |
| [JUnit 4](https://junit.org/junit4/) | Test runner. `apksim.jar` has a `FailOnTimeout` of apksim's own under JUnit's name. Source: https://github.com/junit-team/junit4 | EPL-1.0 | [junit4.txt](licenses/junit4.txt) |
| [Hamcrest 1.3](https://github.com/hamcrest/JavaHamcrest) | Test runner | BSD-3-Clause | [hamcrest.txt](licenses/hamcrest.txt) |
| [AndroidX Test](https://developer.android.com/jetpack/androidx/releases/test) | `monitor`, `espresso-idling-resource`: instrumentation tests. `apksim.jar` has apksim's own versions of three of `monitor`'s classes under their names | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [SnakeYAML](https://bitbucket.org/snakeyaml/snakeyaml) | Robolectric dependency, with a few classes of the Google Data client | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [sqlite4java](https://bitbucket.org/almworks/sqlite4java) | The jar, and its natives in `shadows-framework` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [Javolution](http://javolution.org/) | `javolution.util.stripped` in the sqlite4java jar | Permissive, notice kept | [javolution.txt](licenses/javolution.txt) |
| [Eclipse Temurin JDK 24](https://adoptium.net/) | The Java runtime: `work/jre` in a release's tarball, `/opt/java/openjdk` in the image. Its own notices are in its `legal` folder; its source is at https://github.com/adoptium/jdk24u | GPL-2.0 with Classpath Exception | [GPL-2.0-classpath.txt](licenses/GPL-2.0-classpath.txt) |
| [OpenBSD `fts`](https://android.googlesource.com/platform/bionic/) | `native/bionic_fts.c`, part of `libelfloader`: changed from Android's copy | BSD-3-Clause | [openbsd-fts.txt](licenses/openbsd-fts.txt) |
| [Android's ExpatParser](https://android.googlesource.com/platform/libcore/) | `native/expatparser.c` (`libexpatparser`): a C port of `org_apache_harmony_xml_ExpatParser.cpp`, Copyright 2008 The Android Open Source Project | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [Chromium's translations of one title](https://chromium.googlesource.com/chromium/src/+/main/components/strings/) | `webview-error-titles.tsv` in `apksim.jar`: what WebView's page for a failed load is called | BSD-3-Clause | [chromium.txt](licenses/chromium.txt) |
| [Atkinson Hyperlegible Next](https://github.com/googlefonts/atkinson-hyperlegible-next) | `scripts/appmap.woff2` (its Latin part) and every map `apksim map` writes; the documentation site | OFL-1.1 | [appmap-font-OFL.txt](scripts/appmap-font-OFL.txt) |
| [Material Icons](https://github.com/google/material-design-icons) | In `apksim.jar`: the paths of the battery, calendar, clock, bell and heart icons of a watch's own complications (`WearSystemComplications`) | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |

### Inside the native libraries of Android's framework

| Component | Where | License | Text |
|---|---|---|---|
| [Skia](https://android.googlesource.com/platform/external/skia/) | `libandroid_runtime`, `librobolectric-nativeruntime` | BSD-3-Clause | [skia.txt](licenses/skia.txt) |
| [skcms](https://android.googlesource.com/platform/external/skia/+/refs/heads/main/modules/skcms/) | `libandroid_runtime`, `librobolectric-nativeruntime` | BSD-3-Clause | [skia.txt](licenses/skia.txt) |
| [FreeType](https://android.googlesource.com/platform/external/freetype/) | `libandroid_runtime`, `librobolectric-nativeruntime`. Portions of this software are copyright © The FreeType Project (https://freetype.org). All rights reserved. | FTL (chosen over GPL-2.0) | [freetype.txt](licenses/freetype.txt) |
| [HarfBuzz](https://android.googlesource.com/platform/external/harfbuzz_ng/) | `libandroid_runtime`, `librobolectric-nativeruntime` | MIT (old style) | [harfbuzz.txt](licenses/harfbuzz.txt) |
| [ICU 78, ICU 68 and their data](https://android.googlesource.com/platform/external/icu/) | `libandroid_runtime`, `librobolectric-nativeruntime`, `work/runtime/icu`; `android.icu` in the framework jar | Unicode-3.0, ICU and others | [icu.txt](licenses/icu.txt), [icu-68.txt](licenses/icu-68.txt) |
| [SQLite](https://android.googlesource.com/platform/external/sqlite/) | `libandroid_runtime`, `librobolectric-nativeruntime`, sqlite4java | Public domain | [sqlite.txt](licenses/sqlite.txt) |
| [libpng](https://android.googlesource.com/platform/external/libpng/) | `libandroid_runtime`, `librobolectric-nativeruntime` | libpng-2.0 | [libpng.txt](licenses/libpng.txt) |
| [libjpeg-turbo](https://android.googlesource.com/platform/external/libjpeg-turbo/) | `libandroid_runtime`, `librobolectric-nativeruntime`. This software is based in part on the work of the Independent JPEG Group. | IJG and BSD-3-Clause | [libjpeg-turbo.txt](licenses/libjpeg-turbo.txt) |
| [libwebp](https://android.googlesource.com/platform/external/webp/) | `libandroid_runtime`, `librobolectric-nativeruntime` | BSD-3-Clause | [libwebp.txt](licenses/libwebp.txt) |
| [zlib](https://android.googlesource.com/platform/external/zlib/) | `libandroid_runtime`, `librobolectric-nativeruntime` | Zlib; its SIMD parts BSD-3-Clause | [zlib.txt](licenses/zlib.txt), [chromium.txt](licenses/chromium.txt) |
| [Expat](https://android.googlesource.com/platform/external/expat/) | `libandroid_runtime`. The image's `libexpat1` (for `libexpatparser.so`) is Ubuntu's | MIT | [expat.txt](licenses/expat.txt) |
| [Adobe DNG SDK](https://android.googlesource.com/platform/external/dng_sdk/) | `libandroid_runtime`, `librobolectric-nativeruntime`. This product includes DNG technology under license by Adobe Systems Incorporated. Its MD5 is derived from the RSA Data Security, Inc. MD5 Message-Digest Algorithm. | Adobe DNG SDK License | [dng-sdk.txt](licenses/dng-sdk.txt), [rsa-md5.txt](licenses/rsa-md5.txt) |
| [Adobe XMP Toolkit SDK](https://android.googlesource.com/platform/external/XMP-Toolkit-SDK/) | `libandroid_runtime`. It has the RSA Data Security, Inc. MD5 Message-Digest Algorithm | BSD-3-Clause | [xmp-toolkit.txt](licenses/xmp-toolkit.txt), [rsa-md5.txt](licenses/rsa-md5.txt) |
| [PIEX](https://android.googlesource.com/platform/external/piex/) | `libandroid_runtime`, `librobolectric-nativeruntime` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [libultrahdr, image_io](https://android.googlesource.com/platform/external/libultrahdr/) | `libandroid_runtime`. This product includes Gain Map technology under license by Adobe. | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt), [libultrahdr-NOTICE.txt](licenses/libultrahdr-NOTICE.txt) |
| [libjxl](https://android.googlesource.com/platform/external/libjxl/) | `libandroid_runtime` | BSD-3-Clause | [libjxl.txt](licenses/libjxl.txt) |
| [Highway](https://android.googlesource.com/platform/external/google-highway/) | `libandroid_runtime` | BSD-3-Clause (or Apache-2.0) | [highway.txt](licenses/highway.txt) |
| [Brotli](https://android.googlesource.com/platform/external/brotli/) | `libandroid_runtime`; `org.brotli` in the framework jar | MIT | [brotli.txt](licenses/brotli.txt) |
| [Wuffs](https://android.googlesource.com/platform/external/wuffs-mirror-release-c/) | `libandroid_runtime` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [{fmt}](https://android.googlesource.com/platform/external/fmtlib/) | `libandroid_runtime` | MIT | [fmt.txt](licenses/fmt.txt) |
| [TinyXML-2](https://android.googlesource.com/platform/external/tinyxml2/) | `libandroid_runtime` for Linux | Zlib | [tinyxml2.txt](licenses/tinyxml2.txt) |
| [TensorFlow Lite](https://android.googlesource.com/platform/external/tensorflow/) | `libandroid_runtime` for Linux | Apache-2.0 | [tensorflow.txt](licenses/tensorflow.txt) |
| [ruy, gemmlowp](https://android.googlesource.com/platform/external/ruy/) | `libandroid_runtime` for Linux | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [Fontations: `skrifa`, `read-fonts`, `font-types`](https://android.googlesource.com/platform/external/rust/android-crates-io/) | `libandroid_runtime` | Apache-2.0 (or MIT) | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [Rust crates: `cxx`, `env_logger`, `log`, `libc`; on Linux also `ryu`, `serde`, `serde_core`, `serde_json`](https://android.googlesource.com/platform/external/rust/android-crates-io/) | `libandroid_runtime` | Apache-2.0 (or MIT; `ryu`: or BSL-1.0) | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [Rust crate `memchr`](https://android.googlesource.com/platform/external/rust/android-crates-io/) | `libandroid_runtime` for Linux | MIT (or Unlicense) | [memchr.txt](licenses/memchr.txt) |
| [Rust's standard library, with `gimli`, `addr2line`, `object`, `rustc-demangle`, `hashbrown`, `miniz_oxide`, `compiler_builtins`](https://github.com/rust-lang/rust) | `libandroid_runtime` | Apache-2.0 (or MIT); `compiler_builtins`: MIT and Apache-2.0 with LLVM exception | [rust-std.txt](licenses/rust-std.txt), [Apache-2.0.txt](licenses/Apache-2.0.txt), [rust-compiler-builtins.txt](licenses/rust-compiler-builtins.txt) |
| [LLVM: libc++, libc++abi, libunwind, compiler-rt](https://llvm.org/) | `libandroid_runtime`, `librobolectric-nativeruntime` (on Linux with GCC's unwinder) | Apache-2.0 with LLVM exception; older parts NCSA or MIT | [llvm.txt](licenses/llvm.txt) |
| [GCC runtime: libgcc, libstdc++](https://gcc.gnu.org/) | Linux only: libgcc in `librobolectric-nativeruntime`, libgcc and libstdc++ in Conscrypt's native library. The exception lets a program built with GCC keep its own terms | GPL-3.0 with GCC Runtime Library Exception 3.1 | [GCC-exception-3.1.txt](licenses/GCC-exception-3.1.txt), [GPL-3.0.txt](licenses/GPL-3.0.txt) |

### Inside the framework jar

| Component | Where | License | Text |
|---|---|---|---|
| [Bouncy Castle](https://android.googlesource.com/platform/external/bouncycastle/) | `com.android.internal.org.bouncycastle` | MIT | [bouncycastle-android.txt](licenses/bouncycastle-android.txt) |
| [OkHttp 2, Okio](https://android.googlesource.com/platform/external/okhttp/) | `com.android.okhttp` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [AndroidX Media3](https://github.com/androidx/media) | `android.media.internal` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [Cronet, JNI Zero (Chromium)](https://chromium.googlesource.com/chromium/src/+/main/components/cronet/) | `android.net.http.internal` | BSD-3-Clause | [chromium.txt](licenses/chromium.txt) |
| [Protocol Buffers](https://android.googlesource.com/platform/external/protobuf/) | Several repackaged copies | BSD-3-Clause | [protobuf.txt](licenses/protobuf.txt) |
| [RAPPOR](https://android.googlesource.com/platform/external/rappor/) | `com.google.android.rappor` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [FlatBuffers](https://github.com/google/flatbuffers) | `com.android.org.conscrypt.internal.flatbuffers` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [Kotlin standard library](https://github.com/JetBrains/kotlin) | `com.android.server.permission.jarjar.kotlin` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [Apache Commons Math](https://android.googlesource.com/platform/external/apache-commons-math/) | `org.apache.commons.math` | Apache-2.0; parts BSD | [Apache-2.0.txt](licenses/Apache-2.0.txt), [commons-math-NOTICE.txt](licenses/commons-math-NOTICE.txt) |
| [Apache Commons Compress](https://android.googlesource.com/platform/external/apache-commons-compress/) | `org.apache.commons.compress` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt), [commons-compress-NOTICE.txt](licenses/commons-compress-NOTICE.txt) |
| [XZ for Java](https://android.googlesource.com/platform/external/xz-java/) | `org.tukaani.xz` | Public domain | [xz-java.txt](licenses/xz-java.txt) |
| [zstd-jni](https://github.com/luben/zstd-jni) | `com.github.luben.zstd` | BSD-2-Clause | [zstd-jni.txt](licenses/zstd-jni.txt) |
| [libphonenumber](https://android.googlesource.com/platform/external/libphonenumber/) | `com.android.i18n.phonenumbers` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [cbor-java](https://android.googlesource.com/platform/external/cbor-java/) | `co.nstant.in.cbor` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt), [cbor-java-NOTICE.txt](licenses/cbor-java-NOTICE.txt) |
| [Checker Framework annotations](https://checkerframework.org/) | `org.checkerframework` | MIT | [checker-qual.txt](licenses/checker-qual.txt) |
| [JSR 305 annotations](https://android.googlesource.com/platform/external/jsr305/) | `javax.annotation`, and repackaged copies | BSD-3-Clause | [jsr305.txt](licenses/jsr305.txt) |
| [TagSoup](https://android.googlesource.com/platform/external/tagsoup/) | `org.ccil.cowan.tagsoup` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [kXML, XmlPull](https://github.com/kobjects/kxml2) | `com.android.org.kxml2`, `org.xmlpull` | MIT; XmlPull: public domain | [android-NOTICE.txt](licenses/android-NOTICE.txt) |
| [W3C DOM, SAX](https://www.w3.org/DOM/) | `org.w3c.dom`, `org.xml.sax` | W3C; SAX: public domain | [w3c.txt](licenses/w3c.txt), [android-NOTICE.txt](licenses/android-NOTICE.txt) |
| [OpenJDK (libcore)](https://android.googlesource.com/platform/libcore/) | A few `java.*` classes | GPL-2.0 with Classpath Exception | [GPL-2.0-classpath.txt](licenses/GPL-2.0-classpath.txt) |
| [Material Color Utilities](https://github.com/material-foundation/material-color-utilities) | `com.google.ux.material` | Apache-2.0 | [Apache-2.0.txt](licenses/Apache-2.0.txt) |

### Fonts and hyphenation

| Component | Where | License | Text |
|---|---|---|---|
| [Android's fonts: Noto, Roboto, Droid Sans and others](https://android.googlesource.com/platform/external/noto-fonts/) | `work/runtime/fonts` and `dev/apksim/art/fonts` in `art.jar`; each font names its copyright and licence, listed in `licenses/fonts.txt` | OFL-1.1, Apache-2.0 | [fonts.txt](licenses/fonts.txt), [OFL-1.1.txt](licenses/OFL-1.1.txt), [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [Hyphenation patterns, 53 files](https://android.googlesource.com/platform/external/hyphenation-patterns/) | `work/runtime/hyphen-data`; each language is listed in `licenses/hyphenation.txt` | MIT, BSD, Unicode and others; Armenian, Latvian and Russian LGPL-2.1, Hungarian LGPL-2.1 (or MPL-1.1), Swedish MPL-2.0 | [hyphenation.txt](licenses/hyphenation.txt), [LGPL-2.1.txt](licenses/LGPL-2.1.txt), [MPL-2.0.txt](licenses/MPL-2.0.txt) |

### Only in the Linux image

| Component | Where | License | Text |
|---|---|---|---|
| [FFmpeg 7.1.5](https://ffmpeg.org/) | libavcodec's H.264, AAC and MP3 decoders and AAC encoder, libswscale and libavutil, linked statically into `libvtdecoder.so` and `libsimaudio.so`. Built without GPL parts or external libraries from the release tarball at https://ffmpeg.org/releases/ that `docker/Dockerfile` names, with its hash; rebuilding the image relinks both libraries with a changed FFmpeg | LGPL-2.1 or later | [ffmpeg.txt](licenses/ffmpeg.txt), [LGPL-2.1.txt](licenses/LGPL-2.1.txt) |
| [Ubuntu 24.04 and its packages](https://ubuntu.com/) | The image's base; each package's terms are its `/usr/share/doc/PACKAGE/copyright`, and `apt-get source` has its source | GPL, LGPL, MIT, BSD and others | in the package |
| [OpenH264](https://github.com/cisco/openh264) | H.264 encoding, loaded at run time from the package | BSD-2-Clause | in the package |
| [libvpx](https://chromium.googlesource.com/webm/libvpx/) | VP9 encoding, loaded at run time from the package | BSD-3-Clause | in the package |
| [Opus](https://opus-codec.org/) | Opus encoding and decoding, loaded at run time from the package | BSD-3-Clause | in the package |
| [WebKitGTK 4.1, GTK 3, Xvfb](https://webkitgtk.org/) | `android.webkit.WebView`, loaded at run time from the packages; not with `--build-arg ENABLE_WEBVIEW=0` | LGPL-2.1 or later and BSD-2-Clause; GTK: LGPL-2.0 or later; Xvfb: MIT | in the package |
| [Mesa](https://mesa3d.org/) | Software GLES and EGL | MIT and others | in the package |

### Used, but in no package

| Component | Where | License | Text |
|---|---|---|---|
| [ANGLE](https://chromium.googlesource.com/angle/angle) | OpenGL ES on a Mac: fetched from Google by `apksim gles install`, once its user has accepted the licences, or taken from the Android SDK's emulator | BSD-3-Clause |  |
| [x264](https://www.videolan.org/developers/x264.html) | Only in an image you build with `--build-arg ENABLE_X264=1`, which then holds a GPL library | GPL-2.0 or later |  |
| [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono) | `website/assets/fonts`, with its licence: the documentation site | OFL-1.1 |  |

<!-- notices.py: end -->

## Notes

`apksim.jar` carries modified copies of Robolectric 4.18.1 files, placed ahead of Robolectric's on the class path
(`runtime/src/main/java/org/robolectric/`): `ActivityController`, `InvokeDynamicSupport`, `Reflector`,
`ShadowContextWrapper`, `ShadowInvalidator` and `ShadowWrangler` (MIT), and `CppApkAssets`, `CppAssetManager2`, `FileMap`,
`ResourceString`, `ZipArchiveHandle` and `ZipFileRO` (transliterated from Android's sources; Apache 2.0). Each says in its
header what was changed.

`ScreenReaderTree` follows the rules, and the method names, of [TalkBack](https://github.com/google/talkback)'s
`AccessibilityNodeInfoUtils` (Apache 2.0), as its header says.

`native/expatparser.c` and `native/bionic_fts.c` say in their headers what was changed from Android's files.

The Compose test app in `testapks/composeapp` depends on AndroidX, Compose, Material Components, Kotlin, Media3, OkHttp,
gRPC, Joda-Time and other libraries that Gradle resolves when it is built (Apache 2.0; among them a repackaged Protocol
Buffers, BSD 3-Clause, and OkHttp's copy of the Public Suffix List, MPL 2.0). It is a file of its own beside each
release (`apksim-testapp-VERSION.apk`), in no package. Its `webrtc` module depends on `io.getstream:stream-webrtc-android`
(Apache 2.0, with libwebrtc, BSD 3-Clause), and ships nowhere.

Running an APK does not change the APK's own license, and apksim's license does not apply to it.

The experimental iOS contributor preview under `ipasim/` has its own third-party notices in
[ipasim/THIRD-PARTY-NOTICES.md](ipasim/THIRD-PARTY-NOTICES.md).
