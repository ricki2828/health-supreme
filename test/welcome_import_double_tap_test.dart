// Two taps on "Bring my history first" must open one file picker.

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/ui2/onboarding/welcome.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Picker extends FilePicker {
  int calls = 0;
  final pending = Completer<FilePickerResult?>();

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) {
    calls++;
    return pending.future;
  }
}

void main() {
  testWidgets('a second tap while the picker is opening is ignored', (t) async {
    SharedPreferences.setMockInitialValues({});
    final picker = _Picker();
    FilePicker.platform = picker;
    final app = AppState()..initialized = true;
    addTearDown(app.dispose);
    t.view.physicalSize = const Size(390, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
            theme: buildTheme(Brightness.light), home: const WelcomeScreen())));
    await t.pump();
    final link = find.text('Bring my history first');
    await t.tap(link);
    await t.pump();
    await t.tap(link, warnIfMissed: false);
    await t.pump();
    expect(picker.calls, 1);
    // Cancelled picker: the link works again.
    picker.pending.complete(null);
    await t.pump();
    await t.tap(link);
    await t.pump();
    expect(picker.calls, 2);
  });
}
