import 'package:flutter/material.dart';

import '../ui2/theme.dart';
import 'caps_text.dart';
import 'collector.dart';
import 'daybook.dart';
import 'timeline.dart';
import 'today_section.dart';

class HsDaybookScreen extends StatefulWidget {
  const HsDaybookScreen({super.key, this.book, this.now = DateTime.now});

  /// Replaced in tests.
  final HsDaybook? book;
  final DateTime Function() now;

  @override
  State<HsDaybookScreen> createState() => _HsDaybookScreenState();
}

class _HsDaybookScreenState extends State<HsDaybookScreen>
    with WidgetsBindingObserver {
  /// Set after a failed save on the way out: the next back leaves anyway.
  bool _leaveAnyway = false;

  /// While leaving or switching days: a second tap must not pop twice, and
  /// nothing typed may be replaced.
  bool _moving = false;
  final _text = TextEditingController();
  HsDaybook? _book;
  late String _day = hsDay(widget.now());
  String? _status;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    WidgetsBinding.instance.removeObserver(this);
    _text.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Leaving may be the last chance; coming back, "Today" may be yesterday.
    if (state != AppLifecycleState.resumed) {
      _flush();
    } else if (mounted) {
      setState(() {});
    }
  }

  bool get _changed {
    final book = _book;
    return book != null && _text.text.trim() != (book.notes[_day] ?? '');
  }

  Future<bool> _save() async {
    var ok = true;
    try {
      await _book!.save(_day, _text.text);
    } catch (_) {
      ok = false;
    }
    if (ok) _leaveAnyway = false;
    if (mounted)
      setState(
        () => _status = ok
            ? 'Saved on this phone.'
            : 'Could not save. Try again.',
      );
    return ok;
  }

  /// Saves what was typed; true when nothing is left unsaved.
  Future<bool> _flush() async => !_changed || await _save();

  Future<void> _show(String day) async {
    if (_moving) return;
    setState(() => _moving = true);
    final ok = await _flush();
    if (!mounted) return;
    setState(() => _moving = false);
    if (!ok) return;
    setState(() {
      _day = day;
      _text.text = _book?.notes[day] ?? '';
      _status = null;
    });
  }

  Future<void> _back() async {
    if (_moving) return;
    final nav = Navigator.of(context);
    setState(() => _moving = true);
    if (_leaveAnyway || await _flush()) {
      // Stays set: this route is on its way out.
      if (mounted) nav.pop();
      return;
    }
    _moving = false;
    _leaveAnyway = true;
    if (mounted)
      setState(
        () => _status = 'Could not save. Go back again to leave without it.',
      );
  }

  /// For display only: the stored key and the sort stay `yyyy-MM-dd`. A note
  /// from another year says which.
  static String _dayName(String day, String today) {
    if (day == today) return 'Today';
    final date = DateTime.tryParse(day);
    if (date == null) return day;
    final year = day.substring(0, 4) == today.substring(0, 4)
        ? ''
        : ' ${date.year}';
    return '${hsShortDay(date)}$year';
  }

  @override
  Widget build(BuildContext c) {
    final t = hsOverlayTheme(c);
    final notes = _book?.notes ?? const <String, String>{};
    final today = hsDay(widget.now());
    // Today is always listed, so there is a way back to it.
    final days = {...notes.keys, today}.where((d) => d != _day).toList()
      ..sort((a, b) => b.compareTo(a));
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: Scaffold(
        appBar: AppBar(title: const CapsText('Daybook')),
        body: ListView(
          padding: const EdgeInsets.all(S.x4),
          children: [
            Text(_dayName(_day, today), style: t.title),
            const SizedBox(height: S.x3),
            TextField(
              controller: _text,
              enabled: _book != null && !_moving,
              onChanged: (_) => _leaveAnyway = false,
              minLines: 4,
              maxLines: 10,
              maxLength: 4000,
              textCapitalization: TextCapitalization.sentences,
              // Notes are private: the keyboard is asked not to learn them.
              enableIMEPersonalizedLearning: false,
              // The limit stays; the running count does not.
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'How was the day?',
                counterText: '',
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: t.accent,
                  foregroundColor: t.onAccent,
                ),
                onPressed: _book == null ? null : _save,
                child: const CapsText('Save'),
              ),
            ),
            const SizedBox(height: S.x2),
            Text(
              _status ??
                  'Stays on this phone. Not backed up, exported or sent.',
              style: t.label,
            ),
            for (final d in days) ...[
              const SizedBox(height: S.x3),
              InkWell(
                onTap: () => _show(d),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(S.x4),
                  decoration: BoxDecoration(
                    color: t.surface,
                    borderRadius: R.rLg,
                    boxShadow: P.of(context).cardEdge,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_dayName(d, today), style: t.label),
                      Text(
                        notes[d] ?? 'No note yet',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
