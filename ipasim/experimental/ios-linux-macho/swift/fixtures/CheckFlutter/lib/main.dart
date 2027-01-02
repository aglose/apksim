// A small app with a bit of everything that Flutter apps are made of. check.py taps it by its texts; what it says of itself for VoiceOver is
// what the runner sees. Nothing here moves by itself, so that `settle` comes to an end.
import 'package:flutter/material.dart';

void main() => runApp(const CheckApp());

class CheckApp extends StatelessWidget {
  const CheckApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'CheckFlutter',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff0060c0))),
        routes: {'/': (_) => const HomePage(), '/rows': (_) => const RowsPage()},
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int count = 0;
  double level = 50;
  String name = '', answer = 'nothing yet', bar = 'small';
  bool wide = false;

  Future<void> ask() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Really?'),
        content: const Text('A dialog above the page.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('No')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yes')),
        ],
      ),
    );
    if (mounted) setState(() => answer = yes == null ? 'none' : (yes ? 'yes' : 'no'));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('CheckFlutter')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(children: [
              Expanded(child: Text('Count $count')),
              ElevatedButton(onPressed: () => setState(() => count++), child: const Text('Add one')),
            ]),
            const SizedBox(height: 8),
            TextField(
              decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder()),
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (text) => setState(() => name = text),
            ),
            const SizedBox(height: 8),
            Text(name.isEmpty ? 'Nobody' : 'Hello, $name'),
            Slider(
              value: level,
              max: 100,
              divisions: 10,
              semanticFormatterCallback: (value) => '${value.round()} of 100',
              onChanged: (value) => setState(() => level = value),
            ),
            Text('Level ${level.round()}'),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text('Answer: $answer')),
              ElevatedButton(onPressed: ask, child: const Text('Ask')),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text('The bar is $bar')),
              ElevatedButton(
                onPressed: () => setState(() {
                  wide = !wide;
                  bar = 'moving';
                }),
                child: const Text('Move the bar'),
              ),
            ]),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 400),
                width: wide ? 240 : 40,
                height: 20,
                color: wide ? const Color(0xff00ff00) : const Color(0xffff0000),
                onEnd: () => setState(() => bar = wide ? 'wide' : 'small'),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Image.asset('assets/squares.png',
                  width: 80, height: 80, filterQuality: FilterQuality.none, semanticLabel: 'Four squares'),
            ),
            const SizedBox(height: 8),
            // "Peace, 12 apples" in Hebrew: letters from the right, the number from the left.
            const Text('שלום, 12 תפוחים', textDirection: TextDirection.rtl),
            const SizedBox(height: 8),
            ElevatedButton(onPressed: () => Navigator.pushNamed(context, '/rows'), child: const Text('Show the rows')),
          ],
        ),
      );
}

class RowsPage extends StatefulWidget {
  const RowsPage({super.key});
  @override
  State<RowsPage> createState() => _RowsPageState();
}

class _RowsPageState extends State<RowsPage> {
  String chosen = 'none';
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Chosen: $chosen')),
        body: ListView.builder(
          itemCount: 200,
          itemExtent: 56,
          itemBuilder: (context, i) => ListTile(title: Text('Row $i'), onTap: () => setState(() => chosen = '$i')),
        ),
      );
}
