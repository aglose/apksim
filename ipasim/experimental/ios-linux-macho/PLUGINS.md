# Plugins of the Linux iOS runner

What is large, has a licence question of its own or needs updates of its own is not in the base image. It is a plugin: a folder that the
user adds and switches on. The idea, the words and the descriptor follow Android's (`examples/service-plugin/` and issue 1051 of apksim);
a plugin there is a JAR, here a folder with a native library or a program.

    plugins/opengl/
      apksim-plugin.properties      api=1  id=opengl  platform=ios-linux  arch=arm64  provides=opengles  library=lib/libOSMesa.so.8
      LICENSES/                     of everything that is in it
      lib/  bin/                    what it brings, with every library that the base image lacks

Rules, the same as on Android:
1. **The base image gets nothing for it**: no library, no package. It says what is missing, and which plugin has it:
   `gap: OpenGL ES (the plugin "opengl" is not there: PLUGINS.md)`.
2. **Nothing is looked for in an ordinary launch.** No folder is scanned. A plugin is named: `--plugin opengl` (a folder of that name in `plugins/`
   beside the runner), `--plugin /a/folder` (what has a slash in it is a folder: `./web`), or `APKSIM_IOS_PLUGINS=opengl,web`, which the Dockerfile
   that adds one sets. The option can be repeated, and adds to the variable; the same plugin in both is one id twice. The command `restart` keeps them.
3. **Checked before the app starts**: a descriptor that is not there, another `api`, `platform` or `arch`, an id that is not
   `[a-z][a-z0-9.-]*`, one id or one capability twice, a capability that the runner does not know, a file that is not there, lies outside the folder
   (also by a link) or is for another processor, a descriptor that is damaged or larger than 16 KB, or a file that is cut short (what it brings besides is not looked at): one sentence and status 2.
4. **Opened at the first use**, by capability (`provides`). An app that does not use it pays nothing. The control command `plugins` says which
   there are and which are open: `id=opengl capability=opengles form=library api=1 open=no path=...`.
5. **It is trusted code.** `library=` is opened in the runner's process. `helper=` is a program of its own, for what reads other people's content
   (web pages): it talks over a socket, gets no more rights than it needs, and its end is not the app's end. `apksim serve`, beam and `mcp.py` do not
   take `--plugin` from a visitor or a model, and the runner refuses it in a beamed instance. What `APKSIM_IOS_PLUGINS` names was chosen by whoever
   runs the server, and applies to its visitors' apps too.
6. **`api`** is the version of what the runner calls: a number of its own per capability in the header `runtime/plugin.h`. A plugin made for
   another one is refused by name.

## Add one

Build its image from the ipasim directory and copy it. The image holds the folder and nothing else, for arm64 as the runner; an x86_64 machine builds
it too (four minutes with nothing cached, most of it packages that are unpacked under emulation).

    docker buildx build --platform linux/arm64 --load --target plugin-opengl -t apksim-ios-plugin-opengl -f experimental/ios-linux-macho/Dockerfile .

    FROM apksim-ios-linux
    COPY --from=apksim-ios-plugin-opengl / /opt/apksim-ios-linux/plugins/
    ENV APKSIM_IOS_PLUGINS=opengl

Or keep the runner's image as it is and mount the folder (`--output type=local,dest=plugins` in place of `--load -t ...` writes it to `plugins/opengl`):

    docker run --rm -v "$PWD/plugins:/opt/apksim-ios-linux/plugins:ro" -v "$PWD:/w" apksim-ios-linux --plugin opengl --shot /w/first.png --exit-after-first-frame /w/MyApp.ipa

| Plugin | Capability | Form | Holds |
|---|---|---|---|
| `opengl` | `opengles` | library | Mesa's software renderer with LLVM: 47 MB to fetch, 152 MB on disk ([more](frameworks/OpenGLES/README.md)) |
| `video` | `media-decoder` | library | FFmpeg's decoders for H.264, AAC and MP3, with HEVC and VP9 if `VIDEO_DECODERS` says so, as for the Android image: 3.1 MB ([more](plugins/video/README.md)) |
| `web` | `web-engine` | helper | WPE WebKit, unmodified, with its own C library: 174 MB to fetch, 460 MB on disk ([more](webengine/README.md)) |

All three are there. `web` is built with `--target plugin-web`, tag `apksim-ios-plugin-web`; without it a web view shows the text of its page.

The engine in `web` is for the processor of the machine that builds it, also when the runner is emulated there (arm64 on x86_64). For another one build with
`--build-arg WEB_ARCH=arm64` or `amd64`; both images are labelled `linux/arm64`, as they go into the runner's, so give them different tags.

## Write one

A plugin fills a capability that the runner calls; it cannot add one by itself.

1. **The capability** is in `runtime/plugin.h`, with its `APX_API_...` number and, in `capabilities` of `plugin.c`, its words for the gap, the plugin
   that it names and whether it is a library or a program. What is called there of a library, or said to a program, belongs beside the number. Change the
   number when a plugin made before would not do any more.
2. **The runner's side** asks at the first use: `apx_plugin_open(APX_CAP_..., APX_API_...)` gives the handle for `dlsym`, once for the whole process, or
   NULL after a gap that says why. For a program `apx_plugin_for` gives its path and folder; starting and watching it is the caller's work, who
   then calls `apx_plugin_opened`.
3. **The folder** `plugins/ID/` in the repository has the descriptor: one `KEY=VALUE` in a line, `#` for a comment, no key twice. A key that the runner does
   not know is left out.
4. **Its libraries** bring what the base image lacks, each with a `RUNPATH` of `$ORIGIN` (`patchelf --set-rpath '$ORIGIN'`): the runner sets no
   `LD_LIBRARY_PATH`, which would reach everything else in the process. Nobody else sees their symbols, and they see their own before the runner's.
   But a process has one library for one soname: a `libpng16.so.16` in the plugin is not opened when the runner has its own open. Do not bring
   what the base image has, and give a changed library another name.
5. **The image** is a stage `plugin-ID` of the Dockerfile, `FROM scratch`, with the licences of all that is packaged. `opengl` shows how: it takes from
   the packages what the runner's base stage lacks, and `ldd -r` in that base fails the build when a library or a function is not there.

`python3 tests/plugins.py build` and `./run-dev.sh --exec python3 tests/plugins.py run` check the rules above with plugins of their own.
**Not there:** a registry, downloads, signatures, saved settings, and an isolation of a library: it can do what the runner can.
