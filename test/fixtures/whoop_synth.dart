// Synthetic WHOOP "My Data" export generator. Every number is invented from a
// seeded RNG or typed into a test; nothing is, or is derived from, a real
// export. Writes the three CSV shapes the importer reads, in WHOOP's official
// header names, so a test can build a fixture of any size without a file.
import 'dart:math';

/// The 26 `physiological_cycles.csv` headers in WHOOP's order.
const kSynthCycleHeaders = <String>[
  'Cycle start time',
  'Cycle end time',
  'Cycle timezone',
  'Recovery score %',
  'Resting heart rate (bpm)',
  'Heart rate variability (ms)',
  'Skin temp (celsius)',
  'Blood oxygen %',
  'Day Strain',
  'Energy burned (cal)',
  'Max HR (bpm)',
  'Average HR (bpm)',
  'Sleep onset',
  'Wake onset',
  'Sleep performance %',
  'Respiratory rate (rpm)',
  'Asleep duration (min)',
  'In bed duration (min)',
  'Light sleep duration (min)',
  'Deep (SWS) duration (min)',
  'REM duration (min)',
  'Awake duration (min)',
  'Sleep need (min)',
  'Sleep debt (min)',
  'Sleep efficiency %',
  'Sleep consistency %',
];

/// Columns an export from before the extras did not have.
const kSynthNewCycleHeaders = <String>{
  'Skin temp (celsius)',
  'Max HR (bpm)',
  'Average HR (bpm)',
  'Sleep performance %',
  'Sleep need (min)',
  'Sleep debt (min)',
  'Sleep consistency %',
};

const kSynthSleepHeaders = <String>[
  'Cycle start time',
  'Cycle end time',
  'Cycle timezone',
  'Sleep onset',
  'Wake onset',
  'Asleep duration (min)',
  'In bed duration (min)',
  'Nap',
];

const kSynthWorkoutHeaders = <String>[
  'Cycle start time',
  'Cycle end time',
  'Cycle timezone',
  'Workout start time',
  'Workout end time',
  'Duration (min)',
  'Activity name',
  'Activity Strain',
  'Energy burned (cal)',
  'Max HR (bpm)',
  'Average HR (bpm)',
  'HR Zone 1 %',
  'HR Zone 2 %',
  'HR Zone 3 %',
  'HR Zone 4 %',
  'HR Zone 5 %',
];

const kSynthOldWorkoutHeaders = <String>[
  'Cycle start time',
  'Cycle end time',
  'Cycle timezone',
  'Workout start time',
  'Workout end time',
  'Activity name',
  'Activity Strain',
  'Max HR (bpm)',
];

String _two(int v) => v.toString().padLeft(2, '0');
String _date(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${_two(d.month)}-${_two(d.day)}';

/// One night + its cycle. [wakeDate] is the local date the night ends on.
/// [cells] overrides any cell by its exact header name; '' is a blank cell.
class SynthNight {
  final String wakeDate;
  final String zone;
  final String onsetClock; // local clock the night starts the day before
  final String wakeClock; // local clock it ends on [wakeDate]
  final Map<String, String> cells;
  const SynthNight(
    this.wakeDate, {
    this.zone = 'UTC+00:00',
    this.onsetClock = '23:00:00',
    this.wakeClock = '07:00:00',
    this.cells = const {},
  });

  String get _prevDate => _date(
    DateTime.parse('${wakeDate}T00:00:00Z').subtract(const Duration(days: 1)),
  );

  Map<String, String> get defaults => {
    'Cycle start time': '$_prevDate $onsetClock',
    'Cycle end time': '$wakeDate 23:00:00',
    'Cycle timezone': zone,
    'Recovery score %': '64',
    'Resting heart rate (bpm)': '52',
    'Heart rate variability (ms)': '70',
    'Skin temp (celsius)': '33.4',
    'Blood oxygen %': '96',
    'Day Strain': '10.2',
    'Energy burned (cal)': '2300',
    'Max HR (bpm)': '151',
    'Average HR (bpm)': '66',
    'Sleep onset': '$_prevDate $onsetClock',
    'Wake onset': '$wakeDate $wakeClock',
    'Sleep performance %': '88',
    'Respiratory rate (rpm)': '15.1',
    'Asleep duration (min)': '420',
    'In bed duration (min)': '470',
    'Light sleep duration (min)': '220',
    'Deep (SWS) duration (min)': '90',
    'REM duration (min)': '110',
    'Awake duration (min)': '50',
    'Sleep need (min)': '480',
    'Sleep debt (min)': '35',
    'Sleep efficiency %': '89',
    'Sleep consistency %': '71',
    'Nap': 'false',
  };

  String cell(String header) => cells[header] ?? defaults[header] ?? '';
}

/// A `physiological_cycles.csv` body. [oldShape] drops the columns an export
/// from before the extras did not have.
String synthCyclesCsv(List<SynthNight> nights, {bool oldShape = false}) {
  final headers = [
    for (final h in kSynthCycleHeaders)
      if (!oldShape || !kSynthNewCycleHeaders.contains(h)) h,
  ];
  return '${headers.join(',')}\n'
      '${[for (final n in nights) headers.map(n.cell).join(',')].join('\n')}\n';
}

/// A `sleeps.csv` body: the same nights, sleep columns only, no extras.
String synthSleepsCsv(List<SynthNight> nights) =>
    '${kSynthSleepHeaders.join(',')}\n'
    '${[for (final n in nights) kSynthSleepHeaders.map(n.cell).join(',')].join('\n')}\n';

/// One workout. Times are local wall clock in [zone]. [cells] overrides by header.
class SynthWorkout {
  final String start; // 'yyyy-MM-dd HH:mm:ss'
  final String end;
  final String zone;
  final Map<String, String> cells;
  const SynthWorkout(
    this.start,
    this.end, {
    this.zone = 'UTC+00:00',
    this.cells = const {},
  });

  String cell(String header) =>
      cells[header] ??
      {
        'Cycle start time': start,
        'Cycle end time': end,
        'Cycle timezone': zone,
        'Workout start time': start,
        'Workout end time': end,
        'Duration (min)': '60',
        'Activity name': 'Running',
        'Activity Strain': '11.2',
        'Energy burned (cal)': '600',
        'Max HR (bpm)': '171',
        'Average HR (bpm)': '142',
        'HR Zone 1 %': '10',
        'HR Zone 2 %': '20',
        'HR Zone 3 %': '30',
        'HR Zone 4 %': '25',
        'HR Zone 5 %': '15',
      }[header] ??
      '';
}

String synthWorkoutsCsv(List<SynthWorkout> ws, {bool oldShape = false}) {
  final headers = oldShape ? kSynthOldWorkoutHeaders : kSynthWorkoutHeaders;
  return '${headers.join(',')}\n'
      '${[for (final w in ws) headers.map(w.cell).join(',')].join('\n')}\n';
}

/// [n] consecutive nights from [firstWake] with invented values drawn from
/// plausible ranges. Same [seed], same export, byte for byte.
List<SynthNight> synthNights(String firstWake, int n, {int seed = 1}) {
  final r = Random(seed);
  final first = DateTime.parse('${firstWake}T00:00:00Z');
  String f(double lo, double hi, [int dp = 0]) =>
      (lo + r.nextDouble() * (hi - lo)).toStringAsFixed(dp);
  return [
    for (var i = 0; i < n; i++)
      SynthNight(
        _date(first.add(Duration(days: i))),
        cells: {
          'Recovery score %': f(20, 95),
          'Resting heart rate (bpm)': f(45, 62),
          'Heart rate variability (ms)': f(40, 110),
          'Skin temp (celsius)': f(32.5, 34.5, 1),
          'Average HR (bpm)': f(58, 76),
          'Max HR (bpm)': f(120, 185),
          'Sleep need (min)': f(440, 540),
          'Sleep debt (min)': f(0, 90),
          'Sleep performance %': f(60, 100),
          'Sleep consistency %': f(40, 95),
        },
      ),
  ];
}
