// Image decoding, fonts from the assets and from the system, a fragment shader.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'main.dart';

class ImagesPage extends StatefulWidget {
  const ImagesPage({super.key});
  @override
  State<ImagesPage> createState() => _ImagesPageState();
}

class _ImagesPageState extends State<ImagesPage> {
  @override
  void initState() {
    super.initState();
    decode();
  }

  /// Each file through the engine's codec, and one pixel of each quarter of what it gave.
  Future<void> decode() async {
    for (final name in ['quad.png', 'quad.jpg', 'quad.webp', 'blink.gif']) {
      try {
        final bytes = await rootBundle.load('assets/$name');
        final codec = await ui.instantiateImageCodec(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
        final image = (await codec.getNextFrame()).image;
        final px = (await image.toByteData())!;
        String at(int x, int y) => (px.getUint32((y * image.width + x) * 4) >> 8).toRadixString(16).padLeft(6, '0');
        final w = image.width, h = image.height;
        say(
          'images',
          name,
          '${w}x$h frames ${codec.frameCount} ${at(w ~/ 4, h ~/ 4)} ${at(w * 3 ~/ 4, h ~/ 4)} ${at(w ~/ 4, h * 3 ~/ 4)} ${at(w * 3 ~/ 4, h * 3 ~/ 4)}',
        );
      } catch (e) {
        say('images', name, 'failed: $e');
      }
    }
    say('images', 'done', true);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (final n in ['quad.png', 'quad.jpg', 'quad.webp'])
            Image.asset('assets/$n', width: 100, height: 100, fit: BoxFit.fill, filterQuality: FilterQuality.none),
        ],
      ),
      const SizedBox(height: 20),
      Image.asset('assets/blink.gif', width: 100, height: 100, fit: BoxFit.fill, filterQuality: FilterQuality.none),
      const SizedBox(height: 20),
      // Three full squares and one half: 35,000 px at density 2 (50 dp type).
      const Text(
        'AAAB',
        style: TextStyle(fontFamily: 'FixtureBlocks', fontSize: 50, height: 1, color: Color(0xFF004D40)),
      ),
    ],
  );
}

class GlyphsPage extends StatefulWidget {
  const GlyphsPage({super.key});
  @override
  State<GlyphsPage> createState() => _GlyphsPageState();
}

/// Text in the system's fonts, drawn to a picture and read back: a missing font shows as nothing, or as the same box
/// for every character.
class _GlyphsPageState extends State<GlyphsPage> {
  static const samples = {'latin': 'Wi', 'cjk': '漢字', 'arabic': 'سلام', 'emoji': '😀🍕', 'icon': '\ue047'};

  @override
  void initState() {
    super.initState();
    measure();
  }

  Future<Uint8List> raster(String text, {String? family}) async {
    final recorder = ui.PictureRecorder();
    TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(fontSize: 40, color: Colors.black, fontFamily: family),
        ),
        textDirection: TextDirection.ltr,
      )
      ..layout()
      ..paint(Canvas(recorder), Offset.zero);
    final image = await recorder.endRecording().toImage(64, 64);
    return (await image.toByteData())!.buffer.asUint8List();
  }

  Future<void> measure() async {
    try {
      for (final e in samples.entries) {
        final family = e.key == 'icon' ? 'MaterialIcons' : null;
        final seen = <String>[];
        for (final c in e.value.characters) {
          final px = await raster(c, family: family);
          var ink = 0, coloured = 0, sum = 0;
          for (var i = 0; i < px.length; i += 4) {
            if (px[i + 3] > 40) ink++;
            if ((px[i] - px[i + 2]).abs() > 40) coloured++;
            sum = (sum * 31 + px[i + 3]) & 0x3fffffff;
          }
          seen.add('ink $ink coloured $coloured hash $sum');
        }
        say('glyphs', e.key, seen.join(' / '));
      }
    } catch (e) {
      say('glyphs', 'failed', e);
    }
    say('glyphs', 'done', true);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final e in samples.entries)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(e.value, style: TextStyle(fontSize: 40, fontFamily: e.key == 'icon' ? 'MaterialIcons' : null)),
        ),
    ],
  );
}

class ShaderPage extends StatefulWidget {
  const ShaderPage({super.key});
  @override
  State<ShaderPage> createState() => _ShaderPageState();
}

class _ShaderPageState extends State<ShaderPage> {
  ui.FragmentShader? shader;

  @override
  void initState() {
    super.initState();
    ui.FragmentProgram.fromAsset('shaders/cells.frag').then((p) {
      say('shader', 'loaded', true);
      if (mounted) setState(() => shader = p.fragmentShader());
    }, onError: (Object e) => say('shader', 'loaded', 'failed: $e'));
  }

  @override
  void dispose() {
    shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: CustomPaint(size: const Size(200, 200), painter: shader == null ? null : _Cells(shader!)),
  );
}

class _Cells extends CustomPainter {
  _Cells(this.shader);
  final ui.FragmentShader shader;

  @override
  void paint(Canvas canvas, Size size) {
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, 200 / 255);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_Cells old) => old.shader != shader;
}
