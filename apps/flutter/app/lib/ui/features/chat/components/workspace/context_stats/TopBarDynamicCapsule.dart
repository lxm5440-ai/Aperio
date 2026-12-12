// ignore_for_file: file_names

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../../../l10n/generated/app_localizations.dart';
import '../../../../settings/assistant_identity/AssistantIdentityStore.dart';
import '../../VirtualAvatarOverlay.dart';

import 'TopBarCapsuleModels.dart';

/// Shows live chat status in a stable slot beside the chat title: the
/// assistant avatar and the node/status label （本机 while local) in one
/// capsule, with a progress ring around the avatar — task progress when
/// running, context usage when idle, ring color following the tone.
class TopBarDynamicCapsule extends StatelessWidget {
  /// Creates the status button and its menu entry point.
  const TopBarDynamicCapsule({
    super.key,
    required this.presentation,
    required this.isOpen,
    required this.onPressed,
    this.syncing = false,
  });

  final TopBarCapsulePresentation presentation;
  final bool isOpen;
  final VoidCallback onPressed;
  final bool syncing;

  /// Keeps status updates inside the same bounds for the current viewport.
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      color: colors.onSurfaceVariant,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
    final screenWidth = MediaQuery.sizeOf(context).width;
    final capsuleWidth = (screenWidth * 0.34).clamp(132.0, 168.0);
    final capsuleHeight = math.max(
      34.0,
      MediaQuery.textScalerOf(context).scale(12) + 14,
    );
    final accent = _iconColor(presentation.tone, colors);
    final hasStatusTint = presentation.tone != TopBarCapsuleTone.idle;
    final label = screenWidth < 600 ? presentation.compactLabel : null;
    final containerColor = hasStatusTint
        ? Color.alphaBlend(
            accent.withValues(alpha: 0.09),
            colors.surfaceContainerLow,
          )
        : colors.surfaceContainerLow;

    return Tooltip(
      message: syncing
          ? '${presentation.tooltip} · ${AppLocalizations.of(context)!.runtimeActivitySyncing}'
          : presentation.tooltip,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        width: capsuleWidth,
        height: capsuleHeight,
        decoration: ShapeDecoration(
          color: containerColor,
          shape: StadiumBorder(
            side: BorderSide(
              color: accent.withValues(alpha: isOpen ? 0.40 : 0.22),
            ),
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onPressed,
            customBorder: const StadiumBorder(),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                if (presentation.progressFraction case final fraction?)
                  PositionedDirectional(
                    start: 12,
                    end: 12,
                    bottom: 3,
                    height: 1,
                    child: AnimatedFractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      duration: const Duration(milliseconds: 360),
                      curve: Curves.easeOutCubic,
                      widthFactor: fraction.clamp(0.0, 1.0),
                      child: ColoredBox(
                        color: colors.onSurfaceVariant.withValues(alpha: 0.35),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  child: Row(
                    children: <Widget>[
                      _CapsuleAvatarRing(
                        accent: accent,
                        trackColor: colors.onSurface.withValues(alpha: 0.16),
                        fraction:
                            presentation.progressFraction ??
                            (presentation.contextPercentage == null
                                ? null
                                : presentation.contextPercentage! / 100),
                        active: presentation.tone == TopBarCapsuleTone.active,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          label ?? presentation.label,
                          maxLines: 1,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: labelStyle,
                        ),
                      ),
                      if (syncing)
                        Icon(
                          Icons.sync_rounded,
                          size: 13,
                          color: colors.tertiary,
                        ),
                      const SizedBox(width: 2),
                      AnimatedRotation(
                        turns: isOpen ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          Icons.expand_more_rounded,
                          size: 14,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Selects the accent for the icon and the capsule's light tint.
  Color _iconColor(TopBarCapsuleTone tone, ColorScheme colors) =>
      switch (tone) {
        TopBarCapsuleTone.idle => colors.onSurfaceVariant,
        TopBarCapsuleTone.active => colors.primary,
        TopBarCapsuleTone.success =>
          colors.brightness == Brightness.dark
              ? Colors.green.shade400
              : Colors.green.shade700,
        TopBarCapsuleTone.warning =>
          colors.brightness == Brightness.dark
              ? Colors.amber.shade300
              : Colors.orange.shade800,
        TopBarCapsuleTone.error => colors.error,
      };
}

/// Assistant avatar with an outer progress ring. Determinate fraction
/// (task progress or context usage) draws an arc; an active task with
/// no fraction spins a short arc so running state is visible at a glance.
class _CapsuleAvatarRing extends StatelessWidget {
  const _CapsuleAvatarRing({
    required this.accent,
    required this.trackColor,
    required this.fraction,
    required this.active,
  });

  final Color accent;
  final Color trackColor;
  final double? fraction;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AssistantIdentity>(
      valueListenable: AssistantIdentityStore.current,
      builder: (context, identity, _) {
        final name = identity.assistantName.trim();
        // Virtual avatar in the top capsule: custom image when set,
        // otherwise the painted virtual face in the chosen preset.
        // Rebuilds from AssistantIdentityStore.current, so a name /
        // avatar change (Settings or set_assistant_identity tool)
        // refreshes here in place; the progress ring stays outside.
        final avatar = SizedBox.square(
          dimension: 22,
          child: identity.aiAvatarImagePath.isNotEmpty
              ? ClipOval(
                  child: Image.file(
                    File(identity.aiAvatarImagePath),
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) =>
                        _initial(name),
                  ),
                )
              : VirtualAvatarFace(styleIndex: identity.aiAvatarStyle),
        );
        final ring = fraction == null && active
            ? CircularProgressIndicator(
                strokeWidth: 2.2,
                color: accent,
                backgroundColor: trackColor,
              )
            : TweenAnimationBuilder<double>(
                tween: Tween<double>(
                  end: (fraction ?? 0).clamp(0.0, 1.0).toDouble(),
                ),
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                builder: (context, value, _) => CustomPaint(
                  painter: _UsageRingIconPainter(
                    fraction: fraction == null ? null : value,
                    accent: accent,
                    trackColor: trackColor,
                  ),
                ),
              );
        return SizedBox.square(
          dimension: 28,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              SizedBox.square(dimension: 28, child: ring),
              avatar,
            ],
          ),
        );
      },
    );
  }

  Widget _initial(String name) {
    return Container(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[Color(0xFF5E9CC4), Color(0xFFB9D9EE)],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        name.isEmpty ? '欧' : name.characters.first,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Paints a shared routing pulse that fully leaves the fiber before restarting.
void paintRoutingFiberPulse(
  Canvas canvas,
  Path path, {
  required double phase,
  required Color color,
  double trailFraction = 0.32,
  double? strokeWidth,
  double? photonRadius,
}) {
  final metric = path.computeMetrics().first;
  final head = phase * (1 + trailFraction);
  final tail = (head - trailFraction).clamp(0.0, 1.0);
  final end = head.clamp(0.0, 1.0);
  const fadeDistance = 0.12;

  if (strokeWidth != null && tail < end) {
    final opacity = math
        .min(head / fadeDistance, (1 + trailFraction - head) / fadeDistance)
        .clamp(0.0, 1.0);
    canvas.drawPath(
      metric.extractPath(metric.length * tail, metric.length * end),
      Paint()
        ..color = color.withValues(
          alpha: color.a * Curves.easeInOut.transform(opacity),
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round,
    );
  }

  if (photonRadius == null || head <= 0 || head >= 1) return;
  final opacity = Curves.easeInOut.transform(
    math.min(head, 1 - head).clamp(0.0, fadeDistance) / fadeDistance,
  );
  final position = metric.getTangentForOffset(metric.length * head)!.position;
  canvas.drawCircle(
    position,
    photonRadius * 1.8,
    Paint()..color = color.withValues(alpha: color.a * opacity * 0.28),
  );
  canvas.drawCircle(
    position,
    photonRadius,
    Paint()..color = color.withValues(alpha: color.a * opacity),
  );
}

class _UsageRingIconPainter extends CustomPainter {
  const _UsageRingIconPainter({
    required this.fraction,
    required this.accent,
    required this.trackColor,
  });

  final double? fraction;
  final Color accent;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 1.6;
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, trackPaint);
    final activeFraction = fraction;
    if (activeFraction == null || activeFraction <= 0) return;
    final arcPaint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      math.pi * 2 * activeFraction.clamp(0.04, 1.0),
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _UsageRingIconPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.accent != accent ||
      oldDelegate.trackColor != trackColor;
}
