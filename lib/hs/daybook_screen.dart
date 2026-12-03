import 'package:flutter/material.dart';

import '../ui2/theme.dart';
import 'collector.dart';
import 'daybook.dart';
import 'today_section.dart';

class HsDaybookScreen extends StatefulWidget {
  const HsDaybookScreen({super.key, this.book, this.now = DateTime.now});

  /// Replaced in tests.
  final HsDaybook? book;
  final DateTime Function() now;

  @override
  State<HsDaybookScreen> createState() => _HsDaybookScreenState();
}

class _HsDaybookScreenState extends State<HsDaybookScreen> {
  final _text = TextEditingController();
  HsDaybook? _book;
  late String _day = hsDay(widget.now());
  String? _status;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final book = widget.book ?? HsDaybook(await hsDaybookDir());
      await book.load();
      if (!mounted) return;
      setState(() {
        _book = book;
        _text.text = book.notes[_day] ?? '';
      });
    } catch (_) {
      if (mounted) setState(() => _status = 'Could not open your notes.');
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    var status = 'Saved on this phone.';
    try {
      await _book!.save(_day, _text.text);
    } catch (_) {
      status = 'Could not save. Try again.';
    }
    if (mounted) setState(() => _status = status);
  }

  @override
  Widget build(BuildContext c) {
    final t = hsOverlayTheme(c);
    final notes = _book?.notes ?? const <String, String>{};
    final days = notes.keys.where((d) => d != _day).toList()..sort((a, b) => b.compareTo(a));
    return Scaffold(
      appBar: AppBar(title: const Text('Daybook')),
      body: ListView(
        padding: const EdgeInsets.all(S.x4),
        children: [
          Text(_day == hsDay(widget.now()) ? 'Today' : _day, style: t.title),
          const SizedBox(height: S.x3),
          TextField(
            controller: _text,
            enabled: _book != null,
            minLines: 4,
            maxLines: 10,
            maxLength: 4000,
            textCapitalization: TextCapitalization.sentences,
            // Notes are private: the keyboard is asked not to learn them.
            enableIMEPersonalizedLearning: false,
            decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'How was the day?'),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: t.accent, foregroundColor: t.onAccent),
              onPressed: _book == null ? null : _save,
              child: const Text('Save'),
            ),
          ),
          const SizedBox(height: S.x2),
          Text(_status ?? 'Stays on this phone. Not backed up, exported or sent.', style: t.label),
          for (final d in days) ...[
            const SizedBox(height: S.x3),
            InkWell(
              onTap: () => setState(() {
                _day = d;
                _text.text = notes[d]!;
                _status = null;
              }),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(S.x4),
                decoration: BoxDecoration(color: t.surface, borderRadius: R.rLg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(d, style: t.label),
                    Text(notes[d]!, maxLines: 3, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
