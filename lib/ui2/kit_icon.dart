import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIconData, LaneIcons;

/// [Icon] for a glyph that comes as a value (a row's icon, a sensor's, an
/// activity's), or that the kit may get later: the Lanes drawing when there
/// is one in [laneIcons], the glyph itself when there is not.
class KitIcon extends StatelessWidget {
  const KitIcon(this.icon,
      {super.key, this.size, this.color, this.stroke, this.semanticLabel});

  final IconData? icon;
  final double? size;
  final Color? color;

  /// The drawing's line weight, as [LaneIcon.stroke]; a glyph has only its own.
  final double? stroke;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final lane = laneIcons[icon];
    if (lane == null) {
      return Icon(icon, size: size, color: color, semanticLabel: semanticLabel);
    }
    return Semantics(
      label: semanticLabel,
      child: LaneGlyph(lane, size: size, color: color, stroke: stroke),
    );
  }
}

/// A Lanes drawing at the size the glyph it replaced looked. Lucide fills 22
/// of its 24 units and most of the kit's drawings 20, some less, so in the
/// same box they read smaller. Only the paint grows: the box, and so the
/// layout, stays [size].
class LaneGlyph extends StatelessWidget {
  const LaneGlyph(this.icon, {super.key, this.size, this.color, this.stroke});

  final LaneIconData icon;
  final double? size;
  final Color? color;
  final double? stroke;

  @override
  Widget build(BuildContext context) => Transform.scale(
    scale: _optical[icon] ?? 1,
    child: LaneIcon(icon,
        size: size, color: color, stroke: stroke ?? ((size ?? 24) <= 24 ? _weight[icon] : null)),
  );
}

/// A line for a drawing too flat to hold its own in a row, at row sizes.
final Map<LaneIconData, double> _weight = {LaneIcons.recovery: 2};

/// How much each drawing grows: the glyph's painted size over the drawing's,
/// never past the box. One that is as large already (arrows, chevrons, plus)
/// is not here and stays as drawn. A solid sign needs less: it is heavier.
final Map<LaneIconData, double> _optical = {
  LaneIcons.addCircle: 1.10,
  LaneIcons.alarm: 1.12,
  LaneIcons.alertCircle: 1.10,
  LaneIcons.bag: 1.11,
  LaneIcons.ball: 1.10,
  LaneIcons.barcode: 1.04,
  LaneIcons.battery: 1.13,
  LaneIcons.bed: 1.11,
  LaneIcons.bell: 1.13,
  LaneIcons.bike: 1.16,
  LaneIcons.block: 1.10,
  LaneIcons.blocks: 1.10,
  LaneIcons.boat: 1.08,
  LaneIcons.brain: 1.20,
  LaneIcons.breath: 1.09,
  LaneIcons.calendar: 1.05,
  LaneIcons.calendarPlus: 1.07,
  LaneIcons.charge: 1.10,
  LaneIcons.checkCircle: 1.10,
  LaneIcons.circleDot: 1.10,
  LaneIcons.clock: 1.10,
  LaneIcons.cloud: 1.10,
  LaneIcons.cold: 1.16,
  LaneIcons.database: 1.11,
  LaneIcons.delete: 1.12,
  LaneIcons.edit: 1.22,
  LaneIcons.fallingLine: 1.12,
  LaneIcons.fileWarning: 1.10,
  LaneIcons.finish: 1.10,
  LaneIcons.flask: 1.15,
  LaneIcons.food: 1.09,
  LaneIcons.ghost: 1.09,
  LaneIcons.hammer: 1.22,
  LaneIcons.hand: 1.18,
  LaneIcons.heart: 1.10,
  LaneIcons.heartOff: 1.14,
  LaneIcons.heartRate: 1.10,
  LaneIcons.help: 1.10,
  LaneIcons.home: 1.04,
  LaneIcons.horseshoe: 1.17,
  LaneIcons.info: 1.10,
  LaneIcons.lap: 1.10,
  LaneIcons.leaf: 1.10,
  LaneIcons.link: 1.05,
  LaneIcons.location: 1.12,
  LaneIcons.locationOff: 1.20,
  LaneIcons.lock: 1.10,
  LaneIcons.more: 1.13,
  LaneIcons.mountain: 1.24,
  LaneIcons.music: 1.06,
  LaneIcons.note: 1.11,
  LaneIcons.pace: 1.10,
  LaneIcons.pauseSolid: 1.15,
  LaneIcons.paw: 1.08,
  LaneIcons.people: 1.09,
  LaneIcons.phone: 1.12,
  LaneIcons.pill: 1.20,
  LaneIcons.playSolid: 1.15,
  LaneIcons.pr: 1.15,
  LaneIcons.recovery: 1.2,
  LaneIcons.rest: 1.10,
  LaneIcons.ring: 1.10,
  LaneIcons.ringDashed: 1.10,
  LaneIcons.risingLine: 1.12,
  LaneIcons.scale: 1.19,
  LaneIcons.share: 1.11,
  LaneIcons.skip: 1.13,
  LaneIcons.skipSolid: 1.15,
  LaneIcons.sleep: 1.06,
  LaneIcons.sparkle: 1.14,
  LaneIcons.steps: 1.13,
  LaneIcons.stethoscope: 1.16,
  LaneIcons.stop: 1.28,
  LaneIcons.stopSolid: 1.15,
  LaneIcons.streak: 1.10,
  LaneIcons.strength: 1.20,
  LaneIcons.stroller: 1.09,
  LaneIcons.sync: 1.06,
  LaneIcons.target: 1.10,
  LaneIcons.thermometer: 1.10,
  LaneIcons.timer: 1.11,
  LaneIcons.trees: 1.05,
  LaneIcons.trophy: 1.16,
  LaneIcons.upload: 1.04,
  LaneIcons.warning: 1.22,
  LaneIcons.watch: 1.10,
  LaneIcons.waves: 1.19,
  LaneIcons.weight: 1.12,
  LaneIcons.wireless: 1.28,
  LaneIcons.wirelessOff: 1.15,
  LaneIcons.zap: 1.18,
};

/// The kit's drawing for each glyph it replaces. A new drawing added here
/// shows everywhere at once.
final Map<IconData, LaneIconData> laneIcons = {
  LucideIcons.activity: LaneIcons.recovery,
  LucideIcons.heartPulse: LaneIcons.heartRate,
  LucideIcons.check: LaneIcons.check,
  LucideIcons.triangleAlert: LaneIcons.warning,
  LucideIcons.watch: LaneIcons.watch,
  LucideIcons.moon: LaneIcons.sleep,
  LucideIcons.moonStar: LaneIcons.sleep,
  LucideIcons.footprints: LaneIcons.steps,
  LucideIcons.chevronRight: LaneIcons.chevronRight,
  LucideIcons.chevronLeft: LaneIcons.chevronLeft,
  LucideIcons.chevronDown: LaneIcons.chevronDown,
  LucideIcons.chevronUp: LaneIcons.chevronUp,
  LucideIcons.plus: LaneIcons.plus,
  LucideIcons.minus: LaneIcons.minus,
  LucideIcons.trash2: LaneIcons.delete,
  LucideIcons.wind: LaneIcons.breath,
  LucideIcons.flame: LaneIcons.streak,
  LucideIcons.dumbbell: LaneIcons.strength,
  LucideIcons.database: LaneIcons.database,
  LucideIcons.databaseZap: LaneIcons.warning,
  LucideIcons.databaseBackup: LaneIcons.database,
  LucideIcons.x: LaneIcons.close,
  LucideIcons.sparkles: LaneIcons.sparkle,
  LucideIcons.wandSparkles: LaneIcons.sparkle,
  LucideIcons.personStanding: LaneIcons.body,
  LucideIcons.lock: LaneIcons.lock,
  LucideIcons.refreshCw: LaneIcons.sync,
  LucideIcons.refreshCcw: LaneIcons.sync,
  LucideIcons.rotateCw: LaneIcons.sync,
  LucideIcons.heart: LaneIcons.heart,
  LucideIcons.heartOff: LaneIcons.heartOff,
  LucideIcons.sun: LaneIcons.sun,
  LucideIcons.clock: LaneIcons.clock,
  LucideIcons.circleDot: LaneIcons.circleDot,
  LucideIcons.circleCheck: LaneIcons.checkCircle,
  LucideIcons.circleCheckBig: LaneIcons.checkCircle,
  LucideIcons.circleSlash: LaneIcons.block,
  LucideIcons.circleOff: LaneIcons.block,
  LucideIcons.arrowUpRight: LaneIcons.trendUp,
  LucideIcons.moveUpRight: LaneIcons.trendUp,
  LucideIcons.trendingUp: LaneIcons.risingLine,
  LucideIcons.trendingDown: LaneIcons.fallingLine,
  LucideIcons.arrowDownRight: LaneIcons.trendDown,
  LucideIcons.arrowUp: LaneIcons.up,
  LucideIcons.arrowDown: LaneIcons.down,
  LucideIcons.arrowLeft: LaneIcons.back,
  LucideIcons.arrowRight: LaneIcons.forward,
  LucideIcons.arrowLeftRight: LaneIcons.swap,
  LucideIcons.arrowUpDown: LaneIcons.reorder,
  LucideIcons.play: LaneIcons.playSolid,
  LucideIcons.pause: LaneIcons.pauseSolid,
  LucideIcons.squareStop: LaneIcons.stopSolid,
  LucideIcons.square: LaneIcons.stop,
  LucideIcons.skipForward: LaneIcons.skip,
  LucideIcons.stepForward: LaneIcons.skipSolid, // Skip as a main control.
  LucideIcons.externalLink: LaneIcons.link,
  LucideIcons.timer: LaneIcons.timer,
  LucideIcons.hourglass: LaneIcons.rest,
  LucideIcons.thermometer: LaneIcons.thermometer,
  LucideIcons.pencil: LaneIcons.edit,
  LucideIcons.mapPin: LaneIcons.location,
  LucideIcons.map: LaneIcons.map,
  LucideIcons.info: LaneIcons.info,
  LucideIcons.search: LaneIcons.search,
  LucideIcons.pill: LaneIcons.pill,
  LucideIcons.mountain: LaneIcons.mountain,
  LucideIcons.mountainSnow: LaneIcons.mountain,
  LucideIcons.zap: LaneIcons.zap,
  LucideIcons.utensils: LaneIcons.food,
  LucideIcons.trophy: LaneIcons.trophy,
  LucideIcons.medal: LaneIcons.pr,
  LucideIcons.flag: LaneIcons.finish,
  LucideIcons.target: LaneIcons.target,
  LucideIcons.ruler: LaneIcons.scale,
  LucideIcons.gauge: LaneIcons.pace,
  LucideIcons.ghost: LaneIcons.ghost,
  LucideIcons.calendar: LaneIcons.calendar,
  LucideIcons.calendarDays: LaneIcons.calendar,
  LucideIcons.calendarPlus: LaneIcons.calendarPlus,
  LucideIcons.battery: LaneIcons.battery,
  LucideIcons.batteryFull: LaneIcons.battery,
  LucideIcons.batteryMedium: LaneIcons.battery,
  LucideIcons.batteryCharging: LaneIcons.charge,
  LucideIcons.smartphone: LaneIcons.phone,
  LucideIcons.share2: LaneIcons.share,
  LucideIcons.house: LaneIcons.home,
  LucideIcons.bike: LaneIcons.bike,
  LucideIcons.upload: LaneIcons.upload,
  LucideIcons.download: LaneIcons.download,
  LucideIcons.snowflake: LaneIcons.cold,
  LucideIcons.settings: LaneIcons.settings,
  LucideIcons.sliders: LaneIcons.settings,
  LucideIcons.ellipsis: LaneIcons.more,
  LucideIcons.bell: LaneIcons.bell,
  LucideIcons.bellRing: LaneIcons.bell,
  LucideIcons.cloud: LaneIcons.cloud,
  LucideIcons.undo2: LaneIcons.undo,
  LucideIcons.repeat: LaneIcons.lap,
  LucideIcons.chartColumn: LaneIcons.progress,
  LucideIcons.chartNoAxesColumn: LaneIcons.progress,
  LucideIcons.circle: LaneIcons.ring,
  LucideIcons.circleDashed: LaneIcons.ringDashed,
  LucideIcons.circlePlus: LaneIcons.addCircle,
  LucideIcons.circleAlert: LaneIcons.alertCircle,
  LucideIcons.circleHelp: LaneIcons.help,
  LucideIcons.volleyball: LaneIcons.ball,
  LucideIcons.alarmClock: LaneIcons.alarm,
  LucideIcons.chartLine: LaneIcons.chart,
  LucideIcons.flaskConical: LaneIcons.flask,
  LucideIcons.waves: LaneIcons.waves,
  LucideIcons.bluetooth: LaneIcons.wireless,
  LucideIcons.bluetoothSearching: LaneIcons.wireless,
  LucideIcons.radio: LaneIcons.wireless,
  LucideIcons.bluetoothOff: LaneIcons.wirelessOff,
  LucideIcons.fileWarning: LaneIcons.fileWarning,
  LucideIcons.scale: LaneIcons.weight,
  LucideIcons.scanBarcode: LaneIcons.barcode,
  LucideIcons.bedDouble: LaneIcons.bed,
  LucideIcons.hand: LaneIcons.hand,
  LucideIcons.notebookPen: LaneIcons.note,
  LucideIcons.searchX: LaneIcons.searchNone,
  LucideIcons.brain: LaneIcons.brain,
  LucideIcons.mapPinOff: LaneIcons.locationOff,
  LucideIcons.repeat2: LaneIcons.sync, // Again; a lap is repeat.
  LucideIcons.moveUp: LaneIcons.up,
  LucideIcons.sailboat: LaneIcons.boat,
  LucideIcons.boxes: LaneIcons.blocks,
  LucideIcons.users: LaneIcons.people,
  LucideIcons.trees: LaneIcons.trees,
  LucideIcons.rabbit: LaneIcons.horseshoe,
  LucideIcons.leaf: LaneIcons.leaf,
  LucideIcons.sprout: LaneIcons.sprout,
  LucideIcons.dog: LaneIcons.paw,
  LucideIcons.baby: LaneIcons.stroller,
  LucideIcons.hammer: LaneIcons.hammer,
  LucideIcons.shoppingBag: LaneIcons.bag,
  LucideIcons.music: LaneIcons.music,
  LucideIcons.stethoscope: LaneIcons.stethoscope,
  Icons.chevron_right: LaneIcons.chevronRight,
  Icons.expand_more: LaneIcons.chevronDown,
  Icons.expand_less: LaneIcons.chevronUp,
  Icons.close: LaneIcons.close,
  Icons.close_rounded: LaneIcons.close,
};
