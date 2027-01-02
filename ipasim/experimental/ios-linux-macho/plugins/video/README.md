# The plugin `video`: decoders for films and sounds

[FFmpeg](https://ffmpeg.org/) 7.1.5's decoders behind a small interface of our own, `runtime/media_decoder.h`. The runner has none, and says so where a
film would be; with the plugin, films show their pictures. How to add a plugin: [PLUGINS.md](../../PLUGINS.md).

    docker buildx build --platform linux/arm64 --load --target plugin-video -t apksim-ios-plugin-video -f experimental/ios-linux-macho/Dockerfile .

    FROM apksim-ios-linux
    COPY --from=apksim-ios-plugin-video / /opt/apksim-ios-linux/plugins/
    ENV APKSIM_IOS_PLUGINS=video

Two arguments say what is in it, with the same names and meaning as those of the Android image ([linux-docker.md](../../../../../docs/linux-docker.md)):

| Argument | Default | More |
|---|---|---|
| `VIDEO_DECODERS` | `h264` | `h264,hevc,vp9`, or some of them |
| `AUDIO_DECODERS` | `aac,mp3float` | either |

VP9 is for `VTDecompressionSession` and `AVAssetReader`: AVPlayer refuses such files, as phones do. An example: `--build-arg VIDEO_DECODERS=h264,hevc`. The library has 3.1 MB by default and 4.6 MB with all of them, and needs only libc and libm.
Without Docker, `python3 plugins/video/build.py [FOLDER]` makes the folder `video` (its first lines say what it needs), by default where
`--plugin video` finds it.

## Licences and patents

- Only FFmpeg's LGPL parts are used (2.1 or later): neither `--enable-gpl` nor `--enable-nonfree`, no external library. `build.py` checks that in what
  configure made. `LICENSES/FFmpeg.txt` in the plugin has the address and SHA-256 of the sources and the line for configure; whoever wants another FFmpeg in it
  changes `build.py` and runs it again. Whoever passes the plugin on passes on FFmpeg, with what the LGPL asks for.
- **Patents are another matter, and no licence for them comes with this.** H.264, HEVC and AAC have patent pools (Via LA for H.264 and AAC, Access Advance and
  Via LA for HEVC). That is why nothing of this is in the base image, and why HEVC is not in the plugin unless it is asked for. Ask somebody who knows before
  you publish an image with these decoders in it.

## What reads other people's content

A film is content from anywhere, and it is decoded in the runner's process, as the Android image does it. What stands against that:
only the decoders that were asked for are in it, and no container, network or file code of FFmpeg's; a picture has at most 4096 x 2304 points, a sample 32 MB, a
configuration 1 MB, and no more than 64 pictures wait; every size is checked before memory is taken for it. `tests/video.py` builds
it with AddressSanitizer and UndefinedBehaviorSanitizer and feeds it damaged films, and compares what the arm64 library makes of whole ones. The sanitizers do not see
FFmpeg's assembly; for that the arm64 library is built once more so that each plane which its scaler writes to ends at a page that nobody may touch. The runner's process should be in a container all the same when apps or
films are not trusted.
