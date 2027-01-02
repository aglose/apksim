// Lifecycle, files and HTTPS through dart:io, isolates, the window's metrics.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';

import 'main.dart';
import 'native.dart';

class LifecyclePage extends StatelessWidget {
  const LifecyclePage({super.key});

  static final history = ValueNotifier<List<String>>([]);

  static void heard(AppLifecycleState s) {
    say('lifecycle', 'state', s.name);
    history.value = [...history.value, s.name];
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder(valueListenable: history, builder: (_, states, _) => Text('states: ${states.join(' ')}'));
}

/// Steps that each say "ok" or what went wrong, shown as they come.
abstract class StepsState<T extends StatefulWidget> extends State<T> {
  String get route;
  final lines = <String>[];

  Future<void> run();

  @override
  void initState() {
    super.initState();
    run().whenComplete(() => note('done', true));
  }

  void note(String key, Object? value) {
    say(route, key, value);
    if (mounted) setState(() => lines.add('$key: $value'));
  }

  Future<void> step(String key, FutureOr<Object?> Function() what) async {
    try {
      note(key, await Future.sync(what).timeout(const Duration(seconds: 10)));
    } catch (e) {
      note(key, 'failed: $e'.replaceAll('\n', ' '));
    }
  }

  @override
  Widget build(BuildContext context) =>
      ListView(padding: const EdgeInsets.all(8), children: [for (final l in lines) Text(l)]);
}

class FilesPage extends StatefulWidget {
  const FilesPage({super.key});
  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends StepsState<FilesPage> {
  @override
  String get route => 'files';

  @override
  Future<void> run() async {
    // As path_provider does it: the folder comes from Android's Context, the rest is dart:io.
    late Directory dir;
    await step('dir', () async {
      dir = Directory('${await calls.invokeMethod<String>('filesDir')}/fixture');
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      return await dir.exists() ? 'ok' : 'not there after create';
    });
    final file = File('${dir.path}/note é.txt');
    await step('write', () async {
      await file.writeAsString('one\n', flush: true);
      await file.writeAsString('two\n', mode: FileMode.append);
      return jsonEncode(await file.readAsString());
    });
    await step('sync', () {
      File('${dir.path}/sync').writeAsBytesSync(List.filled(100000, 7));
      return File('${dir.path}/sync').lengthSync();
    });
    await step('random', () async {
      final f = await File('${dir.path}/sync').open(mode: FileMode.append);
      await f.setPosition(10);
      await f.writeByte(9);
      await f.setPosition(10);
      final b = await f.readByte();
      await f.truncate(20);
      final n = await f.length();
      await f.close();
      return '$b $n';
    });
    await step('stream', () async {
      final out = File('${dir.path}/stream').openWrite();
      for (var i = 0; i < 1000; i++) {
        out.writeln('line $i');
      }
      await out.close();
      return File('${dir.path}/stream').openRead().transform(utf8.decoder).transform(const LineSplitter()).length;
    });
    await step('stat', () async {
      final s = await file.stat();
      return '${s.type} ${s.size} ${DateTime.now().difference(s.modified).inMinutes.abs() < 2 ? 'now' : s.modified}';
    });
    await step('rename', () async {
      await file.rename('${dir.path}/moved.txt');
      return (await dir.list().map((e) => e.uri.pathSegments.last).toList()
            ..sort())
          .join(',');
    });
    await step('link', () async {
      final l = await Link('${dir.path}/link').create('${dir.path}/moved.txt');
      return '${(await l.target()).endsWith('moved.txt')} ${await File(l.path).length()}';
    });
    await step('delete', () async {
      await File('${dir.path}/moved.txt').delete();
      return !await File('${dir.path}/moved.txt').exists();
    });
    await step('missing', () async {
      try {
        await File('${dir.path}/none').readAsString();
        return 'read';
      } on PathNotFoundException catch (e) {
        return 'PathNotFoundException ${e.osError?.errorCode}';
      }
    });
    await step('temp', () async {
      final t = await Directory.systemTemp.createTemp('fixture');
      final there = await t.exists();
      await t.delete();
      return there;
    });
    await step(
      'platform',
      () => '${Platform.operatingSystem} cpus ${Platform.numberOfProcessors > 0} ${Platform.localeName}',
    );
    // inotify underneath.
    await step('watch', () async {
      final first = dir.watch().first;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await File('${dir.path}/watched').writeAsString('x');
      final e = await first.timeout(const Duration(seconds: 3));
      return '${e.runtimeType} ${e.path.split('/').last}';
    });
    // Each change on its own, the next one after its event: created and written, written to again, moved, deleted.
    await step('watch-each', () async {
      final heard = StreamIterator(dir.watch());
      final seen = <String>[];
      Future<void> until(Type kind, String name, Future<Object?> change) async {
        await change;
        while (await heard.moveNext().timeout(const Duration(seconds: 3))) {
          final e = heard.current;
          if (e.runtimeType == kind && e.path.endsWith('/$name')) {
            final to = e is FileSystemMoveEvent ? '>${e.destination?.split('/').last}' : '';
            return seen.add('${e.runtimeType} $name$to'.replaceAll('FileSystem', '').replaceAll('Event', ''));
          }
        }
      }

      final f = File('${dir.path}/each');
      final first = heard.moveNext(); // what starts the watch
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await f.writeAsString('x');
      await first.timeout(const Duration(seconds: 3));
      seen.add('${heard.current.runtimeType} ${heard.current.path.split('/').last}'.replaceAll('FileSystem', '').replaceAll('Event', ''));
      await until(FileSystemModifyEvent, 'each', Future.value());
      await until(FileSystemModifyEvent, 'each', f.writeAsString('y', mode: FileMode.append));
      await until(FileSystemMoveEvent, 'each', f.rename('${dir.path}/moved'));
      await until(FileSystemDeleteEvent, 'moved', File('${dir.path}/moved').delete());
      await heard.cancel();
      return seen.join(', ');
    });
  }
}

/// One request to [url] with dart:io's own TLS, whose trusted roots are the files of /system/etc/security/cacerts.
class HttpsPage extends StatefulWidget {
  const HttpsPage({super.key, required this.url});
  final String url;
  @override
  State<HttpsPage> createState() => _HttpsPageState();
}

class _HttpsPageState extends StepsState<HttpsPage> {
  @override
  String get route => 'https';

  @override
  Future<void> run() async {
    await step('roots', () async {
      final names = await Directory('/system/etc/security/cacerts').list().map((e) => e.uri.pathSegments.last).toList();
      final right = names.where(RegExp(r'^[0-9a-f]{8}\.[0-9]$').hasMatch).length;
      return right == names.length && right >= 50 ? 'ok' : '$right of ${names.length} named HASH.N';
    });
    if (widget.url.isEmpty) return;
    await step('get', () async {
      final client = HttpClient();
      try {
        final answer = await (await client.getUrl(Uri.parse(widget.url))).close();
        return '${answer.statusCode} ${await answer.transform(utf8.decoder).join()}';
      } finally {
        client.close(force: true);
      }
    });
  }
}

class IsolatePage extends StatefulWidget {
  const IsolatePage({super.key});
  @override
  State<IsolatePage> createState() => _IsolatePageState();
}

int primesBelow(int n) {
  var found = 0;
  for (var i = 2; i < n; i++) {
    var prime = true;
    for (var d = 2; d * d <= i && prime; d++) {
      prime = i % d != 0;
    }
    if (prime) found++;
  }
  return found;
}

void doubler(SendPort out) {
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  inbox.listen((m) => m == null ? inbox.close() : out.send((m as int) * 2));
}

class _IsolatePageState extends StepsState<IsolatePage> {
  @override
  String get route => 'isolate';

  @override
  Future<void> run() async {
    await step('primes', () => Isolate.run(() => primesBelow(300000)));
    // The main isolate goes on running its timers while another one works.
    await step('timers', () async {
      var beats = 0;
      final t = Timer.periodic(const Duration(milliseconds: 5), (_) => beats++);
      await Isolate.run(() => primesBelow(1000000));
      t.cancel();
      return beats >= 5 ? 'ok' : 'only $beats';
    });
    await step('ports', () async {
      final inbox = ReceivePort();
      final gone = ReceivePort();
      await Isolate.spawn(doubler, inbox.sendPort, onExit: gone.sendPort);
      final got = <int>[];
      SendPort? to;
      await for (final m in inbox) {
        if (m is SendPort) {
          to = m
            ..send(1)
            ..send(2)
            ..send(3);
        } else {
          got.add(m as int);
          if (got.length == 3) break;
        }
      }
      to!.send(null);
      await gone.first;
      return '${got.join(',')} exited';
    });
    await step('error', () async {
      try {
        await Isolate.run<void>(() {
          throw StateError('on purpose');
        });
        return 'none';
      } on StateError catch (e) {
        return e.message;
      }
    });
  }
}

class MetricsPage extends StatefulWidget {
  const MetricsPage({super.key});
  @override
  State<MetricsPage> createState() => _MetricsPageState();
}

/// Heard from the binding: the Scaffold around this page takes the padding and the keyboard out of its MediaQuery, so a
/// keyboard alone would not rebuild it.
class _MetricsPageState extends State<MetricsPage> with WidgetsBindingObserver {
  String last = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final view = MediaQueryData.fromView(View.of(context));
    MediaQuery.of(context); // rebuild on any change
    String edges(EdgeInsets e) => '${e.left.round()},${e.top.round()},${e.right.round()},${e.bottom.round()}';
    final now =
        'size=${view.size.width.round()}x${view.size.height.round()} padding=${edges(view.viewPadding)} '
        'keyboard=${view.viewInsets.bottom.round()} dpr=${view.devicePixelRatio} text=${view.textScaler.scale(10).toStringAsFixed(1)} '
        '${view.platformBrightness.name} ${Localizations.localeOf(context)} ${View.of(context).platformDispatcher.locale}';
    if (now != last) say('metrics', 'now', last = now);
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        Text(now.replaceAll(' ', '\n')),
        const Spot(
          'keyboard',
          child: TextField(decoration: InputDecoration(labelText: 'keyboard')),
        ),
      ],
    );
  }
}
