# The Linux iOS runner. Build from the ipasim directory:
#   docker buildx build --platform linux/arm64 --load -t apksim-ios-linux -f experimental/ios-linux-macho/Dockerfile .
# Stages worth naming with --target: `test` adds the test apps and their driver, `dev` is what run-dev.sh runs in, `plugin-opengl`,
# `plugin-video` and `plugin-web` are plugins.
# The Mach-O half (frameworks and test apps) is cross-compiled on the build machine's own CPU; only the small ELF host is
# compiled for arm64, so an x86_64 machine emulates little.
FROM --platform=$BUILDPLATFORM ubuntu:24.04 AS tools
RUN apt-get update && apt-get install -y --no-install-recommends clang-18 lld-18 llvm-18 python3 && rm -rf /var/lib/apt/lists/*
WORKDIR /src/experimental/ios-linux-macho

# LLVM's libc++ for the apps that link it. The sources (155 MB, checked by SHA-256) are a layer that only fetch.py changes;
# the library is compiled again when these files do.
FROM tools AS cxx
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
COPY experimental/ios-linux-macho/cxx/fetch.py cxx/
RUN python3 cxx/fetch.py build/cxx-src
COPY experimental/ios-linux-macho/build.py ./
COPY experimental/ios-linux-macho/cxx/ cxx/
COPY experimental/ios-linux-macho/sdk/include/*.h sdk/include/
COPY experimental/ios-linux-macho/sdk/include/sys/ sdk/include/sys/
COPY experimental/ios-linux-macho/sdk/include/mach/ sdk/include/mach/
COPY experimental/ios-linux-macho/sdk/include/mach-o/ sdk/include/mach-o/
RUN python3 build.py cxx

# Swift's libraries for the apps written in it, with Swift's sides of the frameworks (overlays/), and its compiler for the test apps.
# The toolchain, the sources of the same release and what is still used of older ones (3.6 GB, checked by SHA-256) are a layer that only
# the two fetch.py change; compiling takes 12 to 19 minutes on CI's machines.
FROM tools AS swift
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libuuid1 zlib1g libstdc++6 && rm -rf /var/lib/apt/lists/*
COPY experimental/ios-linux-macho/swift/fetch.py swift/
COPY experimental/ios-linux-macho/overlays/fetch.py overlays/
RUN python3 swift/fetch.py build/swift/from && python3 overlays/fetch.py build/swift/from/overlays
COPY --from=cxx /src/experimental/ios-linux-macho/build/cxx-src/ build/cxx-src/
COPY --from=cxx /src/experimental/ios-linux-macho/build/libc++.1.dylib build/
COPY experimental/ios-linux-macho/build.py ./
COPY experimental/ios-linux-macho/cxx/ cxx/
COPY experimental/ios-linux-macho/sdk/ sdk/
COPY experimental/ios-linux-macho/swift/ swift/
COPY experimental/ios-linux-macho/overlays/ overlays/
RUN python3 swift/build.py && python3 swift/check_abi.py

# QuickJS-ng for JavaScriptCore (1 MB, checked by SHA-256).
FROM tools AS quickjs
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
COPY experimental/ios-linux-macho/javascriptcore/fetch.py javascriptcore/
RUN python3 javascriptcore/fetch.py build/quickjs-src

# The frameworks. They need nothing of Swift's, so they are compiled beside it: Swift's libraries keep little more than one core busy.
FROM tools AS kit
COPY --from=quickjs /src/experimental/ios-linux-macho/build/quickjs-src/ build/quickjs-src/
COPY experimental/ios-linux-macho/build.py ./
COPY experimental/ios-linux-macho/sdk/ sdk/
COPY experimental/ios-linux-macho/runtime/ runtime/
COPY experimental/ios-linux-macho/webengine/ webengine/
COPY experimental/ios-linux-macho/javascriptcore/ javascriptcore/
COPY experimental/ios-linux-macho/frameworks/ frameworks/
RUN python3 build.py frameworks javascriptcore

# `frameworks`, `javascriptcore` and `swift` again: what the stages before have is linked anew or left as it is, and compiled only if a file
# differs here. Now that both are there, it is an error if one of Swift's libraries needs what the frameworks lack.
FROM swift AS macho
COPY --from=kit /src/experimental/ios-linux-macho/build/ build/
COPY experimental/ios-linux-macho/ ./
RUN APPS_AT_ONCE=$(nproc) python3 build.py frameworks javascriptcore swift apps && python3 tests/headers.py && python3 tests/host.py build && python3 tests/plugins.py build

# Apps that use open-source libraries, whose sources (checked by SHA-256) are a layer that only fetch.py changes.
FROM --platform=$BUILDPLATFORM ubuntu:24.04 AS libraries
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates python3 && rm -rf /var/lib/apt/lists/*
WORKDIR /src/experimental/ios-linux-macho
COPY experimental/ios-linux-macho/thirdparty/fetch.py thirdparty/
RUN python3 thirdparty/fetch.py build/thirdparty/src

# They are Objective-C and C++, so they do not wait for Swift either. build.py leaves out one with Swift code of its own, and tests/all.py --check
# then fails, as the image lacks it: that one needs `FROM macho`.
FROM kit AS thirdparty
COPY --from=cxx /src/experimental/ios-linux-macho/build/cxx-src/ build/cxx-src/
COPY --from=cxx /src/experimental/ios-linux-macho/build/libc++.1.dylib build/
COPY experimental/ios-linux-macho/ ./
COPY --from=libraries /src/experimental/ios-linux-macho/build/thirdparty/src/ build/thirdparty/src/
RUN python3 build.py thirdparty

# Keep just the regular faces used for shaping. Loading the whole Noto collection
# would make even a simple font fallback search open hundreds of unrelated files.
FROM ubuntu:24.04 AS scripts-fonts
RUN apt-get update && apt-get install -y --no-install-recommends fonts-noto-core \
    && mkdir /faces && cd /usr/share/fonts/truetype/noto \
    && for face in Bengali Devanagari Gujarati Gurmukhi Kannada Khmer Lao Malayalam Myanmar Oriya Sinhala Tamil Telugu Thai; do \
         cp "NotoSans$face-Regular.ttf" /faces/ || exit 1; done && cp NotoSerifTibetan-Regular.ttf /faces/

FROM ubuntu:24.04 AS runtime
COPY --from=scripts-fonts /faces/ /usr/share/fonts/truetype/noto/
COPY --from=scripts-fonts /usr/share/doc/fonts-noto-core/copyright /usr/share/doc/fonts-noto-core/copyright
RUN apt-get update && apt-get install -y --no-install-recommends \
    libcairo2 libharfbuzz0b libasound2t64 libfreetype6 libcurl4t64 libjpeg-turbo8 libopenjp2-7 libpng16-16t64 libpcre2-16-0 libsqlite3-0 libwebp7 libbrotli1 liblz4-1 liblzma5 ca-certificates tzdata fonts-inter fonts-dejavu-core fonts-droid-fallback \
    fonts-noto-color-emoji \
    && rm -rf /var/lib/apt/lists/*

FROM runtime AS dev
RUN apt-get update && apt-get install -y --no-install-recommends \
    python3 openssl gcc libssl-dev libbrotli-dev liblz4-dev liblzma-dev libc6-dev zlib1g-dev libcairo2-dev libharfbuzz-dev libasound2-dev libfreetype-dev libcurl4-openssl-dev libjpeg-dev libopenjp2-7-dev libpng-dev libpcre2-dev \
    && rm -rf /var/lib/apt/lists/*

FROM dev AS host
WORKDIR /src
COPY native/ios/common/ native/ios/common/
COPY experimental/ios-linux-macho/ experimental/ios-linux-macho/
RUN python3 experimental/ios-linux-macho/build.py host
RUN cd experimental/ios-linux-macho && cc -g -O1 -D_GNU_SOURCE -pthread -I runtime -o /results_race tests/results_race.c runtime/results.c

# Plugins (PLUGINS.md): images that hold a folder and nothing else, made only when they are asked for by --target, from the same base as the
# runner, so that they bring just what it lacks.
#   docker buildx build --platform linux/arm64 --load --target plugin-opengl -t apksim-ios-plugin-opengl -f experimental/ios-linux-macho/Dockerfile .
FROM runtime AS opengl-packages
RUN find /usr/lib/aarch64-linux-gnu | sort > /had \
    && apt-get update && apt-get install -y --no-install-recommends libosmesa6 && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /plugin/lib /plugin/LICENSES \
    && for f in /usr/lib/aarch64-linux-gnu/libOSMesa.so.8 $(ldd /usr/lib/aarch64-linux-gnu/libOSMesa.so.8 | sed -n 's#.*=> /lib/\(.*\) (.*#/usr/lib/\1#p' | sort -u); do \
         case $f in */libxml2.* | */libicu* | */libedit.* | */libbsd.* | */libmd.* | */libdrm.*) continue ;; esac; \
         grep -qx "$f" /had && continue; \
         p=$(dpkg -S "$(readlink -f "$f")" | sed 's/:.*//') && cp -L "$f" /plugin/lib/ && cp -L "/usr/share/doc/$p/copyright" "/plugin/LICENSES/$p.txt" || exit 1; \
       done \
    && for l in $(grep -ohE '/usr/share/common-licenses/[A-Za-z0-9.+-]*[A-Za-z0-9]' /plugin/LICENSES/*.txt | sort -u); do cp -L "$l" /plugin/LICENSES/ || exit 1; done

FROM tools AS opengl-files
RUN apt-get update && apt-get install -y --no-install-recommends patchelf && rm -rf /var/lib/apt/lists/*
COPY --from=opengl-packages /plugin/ /plugins/opengl/
COPY LICENSE /plugins/opengl/LICENSES/apksim.txt
COPY experimental/ios-linux-macho/plugins/opengl/ plugins/opengl/
RUN cp plugins/opengl/apksim-plugin.properties /plugins/opengl/ && cd /plugins/opengl/lib \
    && clang-18 --target=aarch64-linux-gnu -shared -fPIC -nostdlib -fuse-ld=lld-18 -Wl,--version-script=/src/experimental/ios-linux-macho/plugins/opengl/unused.map \
         -Wl,-soname,libapx-unused.so -o libapx-unused.so /src/experimental/ios-linux-macho/plugins/opengl/unused.c \
    && for f in libOSMesa.so.8 libLLVM*; do \
         patchelf --set-rpath '$ORIGIN' --replace-needed libxml2.so.2 libapx-unused.so --replace-needed libedit.so.2 libapx-unused.so \
           --replace-needed libdrm.so.2 libapx-unused.so "$f" || exit 1; \
       done && chmod 644 * && cd .. && chmod 644 LICENSES/* && du -a -B1 .

# In the base image every library and every function is there.
FROM runtime AS opengl-checked
COPY --from=opengl-files /plugins/ /plugins/
RUN ldd -r /plugins/opengl/lib/libOSMesa.so.8 > /tmp/ldd 2>&1 && cat /tmp/ldd && ! grep -E 'not found|undefined|no version' /tmp/ldd

FROM scratch AS plugin-opengl
COPY --from=opengl-checked /plugins/ /

# FFmpeg's decoders, cross-compiled with the libraries of `dev`. The sources (11 MB, checked by SHA-256) are a layer that only build.py changes.
# Which decoders: --build-arg VIDEO_DECODERS=h264,hevc,vp9 --build-arg AUDIO_DECODERS=aac,mp3float, as in docker/Dockerfile.
FROM tools AS video-files
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates gcc libc6-dev make xz-utils && rm -rf /var/lib/apt/lists/*
COPY experimental/ios-linux-macho/plugins/video/build.py plugins/video/
RUN python3 plugins/video/build.py --fetch
COPY --from=dev /usr/include/ /arm64/usr/include/
COPY --from=dev /usr/lib/aarch64-linux-gnu/ /arm64/usr/lib/aarch64-linux-gnu/
COPY --from=dev /usr/lib/gcc/ /arm64/usr/lib/gcc/
COPY --from=dev /usr/lib/ld-linux-aarch64.so.1 /arm64/usr/lib/
COPY LICENSE /src/
COPY experimental/ios-linux-macho/runtime/media_decoder.h runtime/
COPY experimental/ios-linux-macho/plugins/video/ plugins/video/
ARG VIDEO_DECODERS=h264
ARG AUDIO_DECODERS=aac,mp3float
RUN ln -s usr/lib /arm64/lib && APKSIM_ARM64_SYSROOT=/arm64 VIDEO_DECODERS="$VIDEO_DECODERS" AUDIO_DECODERS="$AUDIO_DECODERS" python3 plugins/video/build.py /plugins

FROM runtime AS video-checked
COPY --from=video-files /plugins/ /plugins/
RUN ldd -r /plugins/video/lib/libapxvideo.so > /tmp/ldd 2>&1 && cat /tmp/ldd && ! grep -E 'not found|undefined|no version|libav|libsw' /tmp/ldd

FROM scratch AS plugin-video
COPY --from=video-checked /plugins/ /

# WPE WebKit in a process of its own, with its own C library: webengine/README.md. The engine is for the processor of the machine that builds it, also when
# the runner is emulated there, as it would be too slow otherwise: --build-arg WEB_ARCH=arm64 or amd64 is for another one. The packages (150 MB, their
# versions and SHA-256 in packages.lock) are a layer that only the lock changes.
#   docker buildx build --platform linux/arm64 --load --target plugin-web -t apksim-ios-plugin-web -f experimental/ios-linux-macho/Dockerfile .
FROM tools AS web-packages
ARG BUILDARCH
ARG WEB_ARCH=$BUILDARCH
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
COPY experimental/ios-linux-macho/webengine/packages.py experimental/ios-linux-macho/webengine/packages.lock webengine/
RUN python3 webengine/packages.py fetch "$WEB_ARCH" /debs

FROM web-packages AS web-files
ARG BUILDARCH
ARG WEB_ARCH=$BUILDARCH
COPY experimental/ios-linux-macho/webengine/ webengine/
COPY experimental/ios-linux-macho/plugins/web/ plugins/web/
RUN python3 webengine/bundle.py sysroot "$WEB_ARCH" /debs /tmp/sysroot && sh webengine/build.sh "$WEB_ARCH" /tmp/sysroot /tmp/built \
    && python3 webengine/bundle.py plugin "$WEB_ARCH" /debs /tmp/built /plugins/web && mv /tmp/built/probe /probe && rm -rf /tmp/sysroot /tmp/built
COPY LICENSE /plugins/web/LICENSES/apksim.txt

# It draws a page here, beside a system whose C library is older than its own: all it needs is in its folder, but for the fonts, which are the runner's.
FROM tools AS web-checked
RUN apt-get update && apt-get install -y --no-install-recommends fonts-inter fonts-dejavu-core fonts-droid-fallback fonts-noto-color-emoji && rm -rf /var/lib/apt/lists/*
ARG BUILDARCH
ARG WEB_ARCH=$BUILDARCH
COPY --from=web-files /plugins/ /plugins/
COPY experimental/ios-linux-macho/webengine/ webengine/
RUN if [ "$WEB_ARCH" = "$BUILDARCH" ]; then APKSIM_WEB_PLUGIN=/plugins/web python3 webengine/tests/protocol.py page values messages requests; \
    else echo "for $WEB_ARCH: not run here"; fi

# All of its tests, for CI: docker buildx build --target web-tests ...
FROM web-checked AS web-tests
RUN apt-get update && apt-get install -y --no-install-recommends libclang-rt-18-dev libc6-dev && rm -rf /var/lib/apt/lists/*
COPY --from=web-files /probe /probe
RUN cd webengine && export APKSIM_WEB_PLUGIN=/plugins/web APXWEB_PROBE=/probe APXWEB_CLIENT=/client_test SAN="-std=gnu11 -Wall -Wextra -Werror -g -O1" \
    && clang-18 $SAN -fsanitize=address,undefined -fno-sanitize-recover=all -o /client_test tests/client_test.c client.c \
    && clang-18 $SAN -fsanitize=fuzzer,address,undefined -fno-sanitize-recover=all -o /fuzz tests/fuzz.c \
    && python3 tests/protocol.py && python3 tests/sandbox.py && python3 tests/hostile.py client 40 && python3 tests/hostile.py helper 10 && /fuzz -max_total_time=30 -max_len=600 -verbosity=0

FROM scratch AS plugin-web
COPY --from=web-checked /plugins/ /

FROM runtime AS runner
COPY LICENSE NOTICE THIRD-PARTY-NOTICES.md /opt/apksim-ios-linux/
COPY --from=host /src/experimental/ios-linux-macho/build/apksim-ios-linux /opt/apksim-ios-linux/
COPY --from=macho /src/experimental/ios-linux-macho/build/ApksimKit*.dylib /opt/apksim-ios-linux/
COPY --from=cxx /src/experimental/ios-linux-macho/build/libc++.1.dylib /opt/apksim-ios-linux/
COPY --from=macho /src/experimental/ios-linux-macho/build/JavaScriptCore.dylib /src/experimental/ios-linux-macho/build/Metal.dylib /opt/apksim-ios-linux/
COPY --from=quickjs /src/experimental/ios-linux-macho/build/quickjs-src/LICENSE /opt/apksim-ios-linux/LICENSE.quickjs-ng.txt
COPY --from=cxx /src/experimental/ios-linux-macho/build/cxx-src/libcxx/LICENSE.TXT /opt/apksim-ios-linux/LICENSE.libc++.txt
COPY --from=swift /src/experimental/ios-linux-macho/build/swift/lib/ /opt/apksim-ios-linux/swift/lib/
COPY --from=swift /src/experimental/ios-linux-macho/build/swift/from/swift-src/LICENSE.txt /opt/apksim-ios-linux/LICENSE.swift.txt
COPY --from=swift /src/experimental/ios-linux-macho/build/swift/from/swift-foundation/LICENSE.md /opt/apksim-ios-linux/LICENSE.swift-foundation.md
COPY --from=swift /src/experimental/ios-linux-macho/build/swift/from/swift-foundation/NOTICE.txt /opt/apksim-ios-linux/NOTICE.swift-foundation.txt
COPY --from=swift /src/experimental/ios-linux-macho/build/swift/from/foundation-icu/LICENSE.md /opt/apksim-ios-linux/LICENSE.icu.md
COPY --from=swift /src/experimental/ios-linux-macho/build/swift/from/swift-collections/LICENSE.txt /opt/apksim-ios-linux/LICENSE.swift-collections.txt
RUN ln -s /opt/apksim-ios-linux/apksim-ios-linux /usr/local/bin/apksim-ios-linux
EXPOSE 7600
ENTRYPOINT ["/usr/local/bin/apksim-ios-linux"]

FROM runner AS test
RUN apt-get update && apt-get install -y --no-install-recommends python3 openssl procps && rm -rf /var/lib/apt/lists/*
COPY experimental/ios-linux-macho/fixtures/ /opt/apksim-ios-linux/fixtures/
COPY experimental/ios-linux-macho/tests/ /opt/apksim-ios-linux/tests/
COPY --from=host /results_race /opt/apksim-ios-linux/tests/
COPY experimental/ios-linux-macho/apps/ /opt/apksim-ios-linux/apps/
COPY experimental/ios-linux-macho/thirdparty/ /opt/apksim-ios-linux/thirdparty/
COPY experimental/ios-linux-macho/swift/fixtures/ /opt/apksim-ios-linux/swift/fixtures/
COPY --from=macho /src/experimental/ios-linux-macho/build/apps/ /opt/apksim-ios-linux/apps/
COPY --from=thirdparty /src/experimental/ios-linux-macho/build/apps/ /opt/apksim-ios-linux/apps/
COPY --from=macho /src/experimental/ios-linux-macho/build/host-check/ /opt/apksim-ios-linux/host-check/
COPY --from=macho /src/experimental/ios-linux-macho/build/plugin-check/ /opt/apksim-ios-linux/plugin-check/
ENV APKSIM_IOS_BUILD=/opt/apksim-ios-linux
WORKDIR /opt/apksim-ios-linux
ENTRYPOINT []
CMD ["python3", "tests/all.py", "--junit", "/tmp/ios-tests.xml"]

FROM runner
