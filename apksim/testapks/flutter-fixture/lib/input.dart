// Text fields, the semantics tree and the clipboard.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'main.dart';
import 'native.dart';

class TextPage extends StatefulWidget {
  const TextPage({super.key});
  @override
  State<TextPage> createState() => _TextPageState();
}

class _TextPageState extends State<TextPage> {
  static const names = ['plain', 'password', 'lines', 'number'];
  final fields = {for (final n in names) n: TextEditingController()};
  final last = <String, String>{};

  @override
  void initState() {
    super.initState();
    fields.forEach(
      (name, c) => c.addListener(() {
        if (last[name] == c.text) return; // the listener also hears the selection
        last[name] = c.text;
        // JSON, so a line break stays on the line. Only made-up text is ever typed here.
        say('text', name, jsonEncode(c.text));
        setState(() {});
      }),
    );
  }

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Widget field(String name, {bool hide = false, int lines = 1, TextInputType? type, List<TextInputFormatter>? only}) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Focus(
          onFocusChange: (on) {
            say('text', on ? 'focus' : 'blur', name);
            // InputMethodManager.isAcceptingText: the engine gives a key to the field only when it is true.
            if (on) {
              Timer(const Duration(milliseconds: 300), () async {
                say('text', 'accepting', '$name ${await calls.invokeMethod<bool>('acceptingText')}');
              });
            }
          },
          child: Spot(
            name,
            child: TextField(
              controller: fields[name],
              obscureText: hide,
              minLines: lines,
              maxLines: lines,
              keyboardType: type,
              inputFormatters: only,
              onSubmitted: (v) => say('text', 'submitted', name),
              decoration: InputDecoration(labelText: name, border: const OutlineInputBorder()),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      field('plain'),
      field('password', hide: true),
      field('lines', lines: 3, type: TextInputType.multiline),
      field('number', type: TextInputType.number, only: [FilteringTextInputFormatter.digitsOnly]),
      for (final n in names)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('$n holds: ${jsonEncode(fields[n]!.text)}'),
        ),
    ],
  );
}

class SemanticsPage extends StatefulWidget {
  const SemanticsPage({super.key});
  @override
  State<SemanticsPage> createState() => _SemanticsPageState();
}

class _SemanticsPageState extends State<SemanticsPage> {
  bool checked = false;
  double level = 0.5;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Semantics(header: true, child: const Text('A heading')),
      Semantics(
        label: 'A picture of nothing',
        image: true,
        child: Container(width: 60, height: 60, color: Colors.grey),
      ),
      const ExcludeSemantics(child: Text('Hidden from readers')),
      Spot(
        'press',
        child: ElevatedButton(onPressed: () => say('semantics', 'pressed', 'Press me'), child: const Text('Press me')),
      ),
      CheckboxListTile(
        title: const Text('A checkbox'),
        value: checked,
        onChanged: (v) => setState(() => say('semantics', 'checked', checked = v!)),
      ),
      Slider(
        value: level,
        divisions: 10,
        semanticFormatterCallback: (v) => '${(v * 100).round()} percent',
        onChanged: (v) => setState(() => say('semantics', 'level', (level = v).toStringAsFixed(1))),
      ),
    ],
  );
}

class ClipboardPage extends StatefulWidget {
  const ClipboardPage({super.key});
  @override
  State<ClipboardPage> createState() => _ClipboardPageState();
}

class _ClipboardPageState extends State<ClipboardPage> {
  String pasted = '';

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Spot(
        'copy',
        child: FilledButton(
          onPressed: () async {
            await Clipboard.setData(const ClipboardData(text: 'copied by Flutter: é 漢'));
            say('clipboard', 'copied', true);
          },
          child: const Text('Copy'),
        ),
      ),
      const SizedBox(height: 16),
      Spot(
        'paste',
        child: FilledButton(
          onPressed: () async {
            final has = await Clipboard.hasStrings();
            final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
            say('clipboard', 'pasted', '$has ${jsonEncode(text)}');
            setState(() => pasted = text ?? '(none)');
          },
          child: const Text('Paste'),
        ),
      ),
      Text('pasted: $pasted'),
    ],
  );
}
