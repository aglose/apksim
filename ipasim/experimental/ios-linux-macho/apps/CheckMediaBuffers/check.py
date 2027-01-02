EXITS = 0
GAPS = {
    "AudioToolbox: encoding sound (AudioConverter, AVAudioConverter and AVAudioFile make only PCM)",
    "AudioToolbox: audio units",
    'decoders for video and sound (the plugin "video" is not there: PLUGINS.md)',
    "VideoToolbox: no video encoder",
}


def check(app):
    app.expect(app.gaps() == GAPS, app.tail())
    app.expect(any("Media buffers OK" in line for line in app.log), app.tail())
