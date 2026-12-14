// Why the last correction of a night did not take, by day. Written by the
// correction flow even when its screen has been closed, read by the Sleep page.
// Only the NEWEST correction of a day may write here, so a slow earlier one
// cannot leave a warning (or take one away) after a later one has landed.
import 'package:flutter/foundation.dart';

/// What the Sleep page says when a correction was saved but the night was not
/// worked out again.
const kSleepNotReworked =
    'Your change is saved, but the night was not worked out again.';

/// What it says when the write itself failed.
const kSleepNotSaved = 'That was not saved. Nothing was changed.';

const kSleepNotReadAfter =
    'The night could not be read after the correction. Try again.';

/// Whether re-analysing the night can help. When nothing was saved, or the
/// band recorded too little, it would "work" and hide the reason.
bool sleepCorrectionCanRetry(String why) =>
    why == kSleepNotReworked || why == kSleepNotReadAfter;

class SleepCorrectionFailures extends ValueNotifier<Map<String, String>> {
  SleepCorrectionFailures() : super(const {});

  final Map<String, int> _newest = {};

  /// A correction of [day] starts: it is now the newest, and the note of the
  /// one before it goes. Returns its ticket.
  int begin(String day, {bool clearNote = true}) {
    final t = (_newest[day] ?? 0) + 1;
    _newest[day] = t;
    if (clearNote) clear(day);
    return t;
  }

  bool isNewest(String day, int ticket) => _newest[day] == ticket;

  /// The newest correction of [day] failed.
  void fail(String day, int ticket, String message) {
    if (isNewest(day, ticket)) set(day, message);
  }

  /// The newest correction of [day] took.
  void took(String day, int ticket) {
    if (isNewest(day, ticket)) clear(day);
  }

  void set(String day, String message) => value = {...value, day: message};

  void clear(String day) {
    if (value.containsKey(day)) value = {...value}..remove(day);
  }

  /// A full re-analysis worked out every day: the notes it can answer go.
  void clearRetryable() {
    if (value.values.any(sleepCorrectionCanRetry)) {
      value = {
        for (final e in value.entries)
          if (!sleepCorrectionCanRetry(e.value)) e.key: e.value,
      };
    }
  }

  void clearAll() {
    _newest.clear();
    if (value.isNotEmpty) value = const {};
  }
}

final SleepCorrectionFailures sleepCorrectionFailures =
    SleepCorrectionFailures();
