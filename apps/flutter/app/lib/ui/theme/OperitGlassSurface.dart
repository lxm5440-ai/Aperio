// ignore_for_file: file_names

import 'package:flutter/material.dart';
import 'package:operit_ui/operit_ui.dart';

import 'OperitTheme.dart';

typedef OperitGlassSurfaceLayer = ThemeGlassSurfaceLayer;

class OperitGlassSurface extends StatelessWidget {
  const OperitGlassSurface({
    super.key,
    required this.child,
    required this.color,
    this.borderRadius = BorderRadius.zero,
    this.border,
    this.shadows = const <BoxShadow>[],
    this.layer = OperitGlassSurfaceLayer.card,
    this.region,
    this.transparentAlpha,
    this.material = false,
    this.enableBackdropFilter,
    this.clip = true,
  });

  final Widget child;
  final Color color;
  final BorderRadius borderRadius;
  final BoxBorder? border;
  final List<BoxShadow> shadows;
  final OperitGlassSurfaceLayer layer;
  final ThemeSurfaceRegion? region;
  final double? transparentAlpha;
  final bool material;

  /// Keeps translucent styling without paying for a per-surface blur pass.
  /// Null (default) blurs only panel-layer surfaces: card/control surfaces
  /// are numerous and each BackdropFilter is a full blur pass, which is
  /// the main scroll-jank source on mid-range GPUs. Panels keep the
  /// frosted look; cards stay translucent without the blur cost.
  final bool? enableBackdropFilter;
  final bool clip;

  /// Resolves the independently configured material for this surface region.
  @override
  Widget build(BuildContext context) {
    final snapshot = OperitTheme.of(context).themePreferenceSnapshot;
    final surfaceRegion =
        region ??
        switch (layer) {
          OperitGlassSurfaceLayer.panel => ThemeSurfaceRegion.panel,
          OperitGlassSurfaceLayer.card => ThemeSurfaceRegion.card,
          OperitGlassSurfaceLayer.control => ThemeSurfaceRegion.control,
        };
    return ThemeGlassSurface(
      surfaceStyle: snapshot.surfaceStyleFor(surfaceRegion),
      color: color,
      borderRadius: borderRadius,
      border: border,
      shadows: shadows,
      layer: layer,
      transparentAlpha: transparentAlpha,
      material: material,
      enableBackdropFilter:
          enableBackdropFilter ?? layer == OperitGlassSurfaceLayer.panel,
      clip: clip,
      child: child,
    );
  }
}
