// The coach cannot start an in-app live run: runs are recorded in Run Supreme
// (card b_1d1ebb8ecc80). Other sports still start. Synthetic only.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:openstrap_edge/coach/coach_config.dart';
import 'package:openstrap_edge/coach/coach_engine.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRepo extends LocalRepository {
  final started = <String>[];

  @override
  Future<Map<String, dynamic>> startWorkout(
    String type, {
    String? title,
  }) async {
    started.add(type);
    return {'workout_id': 'w1', 'type': type};
  }
}

/// Returns [replies] in order, then repeats the last one.
class _StubClient extends http.BaseClient {
  _StubClient(this.replies);
  final List<Map<String, dynamic>> replies;
  int calls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final reply = replies[calls < replies.length ? calls : replies.length - 1];
    calls++;
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(reply))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  @override
  void close() {}
}

/// Omits the `arguments` key entirely, the "missing" shape.
const Object _missingArguments = Object();

Map<String, dynamic> _toolReply(String tool, Object? arguments) => {
  'choices': [
    {
      'message': {
        'role': 'assistant',
        'content': null,
        'tool_calls': [
          {
            'id': 'call_1',
            'type': 'function',
            'function': {
              'name': tool,
              if (!identical(arguments, _missingArguments))
                'arguments': arguments,
            },
          },
        ],
      },
    },
  ],
};

Map<String, dynamic> get _finalReply => {
  'choices': [
    {
      'message': {'role': 'assistant', 'content': 'Nothing was written.'},
    },
  ],
};

Future<({_FakeRepo repo, CoachEngine engine, List<ActionRequest> confirmed})>
_run(String tool, Object? arguments) async {
  final repo = _FakeRepo();
  final config = CoachConfig();
  await config.save(
    api: CoachApi.chatCompletions,
    baseUrl: 'https://example.test/v1',
    model: 'test-model',
  );
  addTearDown(config.dispose);
  final engine = CoachEngine(
    config: config,
    api: repo,
    client: _StubClient([_toolReply(tool, arguments), _finalReply]),
  );
  addTearDown(engine.dispose);
  final confirmed = <ActionRequest>[];
  await engine.send(
    'Do that thing.',
    onItem: (_) {},
    onStatus: (_) {},
    confirm: (request) async {
      confirmed.add(request);
      return true;
    },
  );
  return (repo: repo, engine: engine, confirmed: confirmed);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // The tool's type is free text from the model: any case, spaces or a hyphen.
  for (final type in [
    'running',
    'trail_running',
    'cross_country',
    'Running',
    'trail running',
    ' Cross Country ',
    'Cross-country',
    'run',
    'Jog',
    'jogging',
    'running outside',
    'Trail run',
    'treadmill',
    'Treadmill',
    'treadmill run',
    'track intervals',
    'Track-intervals',
    'indoor run',
    'interval run',
    'run intervals',
    'treadmill intervals',
  ]) {
    test(
      'start_workout $type: nothing starts, the reply points to Run Supreme',
      () async {
        final r = await _run('start_workout', '{"type":"$type"}');
        expect(r.confirmed, isEmpty, reason: 'not even asked');
        expect(r.repo.started, isEmpty);
        final tool = r.engine.debugHistory.singleWhere(
          (m) => m['role'] == 'tool',
        );
        expect('${tool['content']}', contains('Run Supreme'));
        expect('${tool['content']}', startsWith('Nothing was started'));
      },
    );
  }

  // Run Supreme has no sprint session, and walking is not a run: both still
  // start in-app.
  for (final type in ['Sprinting', 'walking']) {
    test('start_workout $type still starts after the confirmation', () async {
      final r = await _run('start_workout', '{"type":"$type"}');
      expect(r.confirmed, hasLength(1));
      expect(r.repo.started, [type]);
    });
  }
}
