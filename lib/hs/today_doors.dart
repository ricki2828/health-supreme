// Today's list of doors (one card under the tiles) plus the two doors that
// only exist when they apply: Health Age (when its number shows today) and
// the wearable's readings (when a wearable is active). Everything else is
// handed in by Home.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../compute/inputs/canonical.dart' show activeWearable;
import '../ui2/revision.dart';
import '../ui2/profile/wearable_numbers.dart'
    show WearableCells, kHomeWearableRows, wearableName;
import '../ui2/theme.dart';
import 'caps_text.dart';
import 'health_age_tile.dart';
import 'overlay_host.dart';
import 'simple_parts.dart';

class HsTodayDoors extends StatefulWidget {
  const HsTodayDoors({
    super.key,
    required this.doors,
    this.host,
    this.wearable = true,
    this.healthAge = true,
    this.day,
    this.wearableProbe,
  });

  /// The past day on screen (a day label), or null for today: the wearable's
  /// readings are that day's.
  final String? day;

  /// False on a past day: the Health Age held is the current one.
  final bool healthAge;

  /// The doors Home always has, in order.
  final List<HsDoor> doors;
  final HsOverlayHost? host;

  /// False when Home is handed its data (goldens): no wearable is read.
  final bool wearable;

  /// For tests: stands in for the active-wearable read (the device's name).
  final Future<String?> Function()? wearableProbe;

  @override
  State<HsTodayDoors> createState() => _HsTodayDoorsState();
}

class _HsTodayDoorsState extends State<HsTodayDoors>
    with WidgetsBindingObserver, RevisionReload {
  String? _wearable;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.wearable) unawaited(_probe());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // A wearable linked or removed while the app was away, or new data landing,
  // changes whether the door exists.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) reload();
  }

  @override
  void reload() {
    if (widget.wearable) unawaited(_probe());
  }

  Future<void> _probe() async {
    final token = beginRead(#wearable);
    String? name;
    try {
      final probe = widget.wearableProbe;
      if (probe != null) {
        name = await probe();
      } else {
        final w = await activeWearable();
        name = w == null ? null : wearableName(w.$2);
      }
    } catch (_) {
      // A read that fails says nothing about the wearable: keep the door.
      return;
    }
    // An older answer landing late must not undo a newer one.
    if (stillNewest(#wearable, token) && name != _wearable) {
      setState(() => _wearable = name);
    }
  }

  void _page(String title, Widget body) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (c) => Scaffold(
        appBar: AppBar(title: CapsText(title, style: F.title)),
        body: ListView(padding: const EdgeInsets.all(S.x4), children: [body]),
      ),
    ),
  );

  @override
  Widget build(BuildContext c) => ValueListenableBuilder(
    valueListenable: HsOverlayHost.instance,
    builder: (c, instance, _) {
      final h = widget.host ?? instance;
      if (h == null) return _list(null);
      return ListenableBuilder(
        listenable: Listenable.merge([h, h.controller]),
        builder: (c, _) => _list(
          widget.healthAge && h.loaded && h.controller.visible ? h : null,
        ),
      );
    },
  );

  Widget _list(HsOverlayHost? ageHost) {
    final doors = [...widget.doors];
    if (ageHost != null) {
      final age = ageHost.controller.snapshot?.healthAge;
      final value = age?.value ?? age?.offsetY;
      doors.add(
        HsDoor(
          key: const ValueKey('hs-door-health-age'),
          title: 'Health Age',
          sub: age == null || !age.hasNumber
              ? 'Not enough yet'
              : value?.toStringAsFixed(1),
          onTap: () => _page(
            'Health Age',
            HsHealthAgeTile(
              controller: ageHost.controller,
              sources: ageHost.factorSources,
            ),
          ),
        ),
      );
    }
    if (_wearable != null) {
      doors.add(
        HsDoor(
          key: const ValueKey('hs-door-wearable'),
          title: 'Wearable readings',
          sub: _wearable,
          onTap: () => _page(
            'Wearable readings',
            WearableCells(kHomeWearableRows, date: widget.day),
          ),
        ),
      );
    }
    return HsDoorList(doors: doors);
  }
}
