import 'package:flutter/material.dart';

import '../models/plan.dart';
import '../theme/app_colors.dart';

/// The chevron for a set's status: up, a dash for keep, down.
IconData statusIcon(SetStatus status) => switch (status) {
  SetStatus.up => Icons.keyboard_arrow_up_rounded,
  SetStatus.keep => Icons.remove_rounded,
  SetStatus.down => Icons.keyboard_arrow_down_rounded,
};

/// Mint for up, coral for down, null (no color of its own) for keep.
Color? statusColor(SetStatus status) => switch (status) {
  SetStatus.up => AppColors.up,
  SetStatus.keep => null,
  SetStatus.down => AppColors.down,
};

/// A load with its status, the trend tinted: chevron + "110.6" in mint
/// (up) or coral (down) on a faint pill of the same color; keep stays
/// neutral, a plain dash in [color]. [pill] false drops the background, for
/// a container that tints itself (a logged set's chip).
class StatusLoad extends StatelessWidget {
  const StatusLoad({
    super.key,
    required this.load,
    required this.status,
    this.style,
    this.color,
    this.pill = true,
  });

  final String load;
  final SetStatus status;
  final TextStyle? style;

  /// The color for keep; defaults to [style]'s.
  final Color? color;
  final bool pill;

  /// The pill's (or a chip's) background for [status], null for keep.
  static Color? tint(SetStatus status, {double alpha = 0.16}) =>
      statusColor(status)?.withValues(alpha: alpha);

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;
    final fg = statusColor(status) ?? color ?? base.color;
    final size = (base.fontSize ?? 14) * 1.1;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(statusIcon(status), size: size, color: fg, semanticLabel: status.label),
        const SizedBox(width: 2),
        Text(load, style: base.copyWith(color: fg), maxLines: 1),
      ],
    );
    final background = pill ? tint(status) : null;
    if (background == null) return content;
    return DecoratedBox(
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(12)),
      child: Padding(padding: const EdgeInsets.fromLTRB(4, 2, 8, 2), child: content),
    );
  }
}
