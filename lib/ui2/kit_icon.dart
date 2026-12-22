import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIcon, LaneIconData, LaneIcons;

/// [Icon] for a glyph that comes as a value (a row's icon, a sensor's, an
/// activity's), or that the kit may get later: the Lanes drawing when there
/// is one in [laneIcons], the glyph itself when there is not.
class KitIcon extends StatelessWidget {
  const KitIcon(this.icon, {super.key, this.size, this.color, this.semanticLabel});

  final IconData? icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final lane = laneIcons[icon];
    if (lane == null) {
      return Icon(icon, size: size, color: color, semanticLabel: semanticLabel);
    }
    return Semantics(
      label: semanticLabel,
      child: LaneIcon(lane, size: size, color: color),
    );
  }
}

/// The kit's drawing for each glyph it replaces. A new drawing added here
/// shows everywhere at once.
final Map<IconData, LaneIconData> laneIcons = {
  LucideIcons.activity: LaneIcons.recovery,
  LucideIcons.heartPulse: LaneIcons.recovery,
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
  LucideIcons.databaseZap: LaneIcons.database,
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
  LucideIcons.trendingUp: LaneIcons.trendUp,
  LucideIcons.trendingDown: LaneIcons.trendDown,
  LucideIcons.arrowDownRight: LaneIcons.trendDown,
  LucideIcons.arrowUp: LaneIcons.up,
  LucideIcons.arrowDown: LaneIcons.down,
  LucideIcons.arrowLeft: LaneIcons.back,
  LucideIcons.arrowRight: LaneIcons.forward,
  LucideIcons.arrowLeftRight: LaneIcons.swap,
  LucideIcons.arrowUpDown: LaneIcons.reorder,
  LucideIcons.play: LaneIcons.play,
  LucideIcons.pause: LaneIcons.pause,
  LucideIcons.square: LaneIcons.stop,
  LucideIcons.skipForward: LaneIcons.skip,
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
  Icons.chevron_right: LaneIcons.chevronRight,
  Icons.expand_more: LaneIcons.chevronDown,
  Icons.expand_less: LaneIcons.chevronUp,
  Icons.close: LaneIcons.close,
  Icons.close_rounded: LaneIcons.close,
};
