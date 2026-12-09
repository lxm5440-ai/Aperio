// ignore_for_file: file_names

import 'package:flutter/material.dart';
import 'package:operit_ui/operit_ui.dart';

import '../../../../l10n/generated/app_localizations.dart';
import '../../../main/MainLayoutController.dart';
import '../../../main/TopBarController.dart';
import '../../../main/navigation/AppNavigationModels.dart';
import '../../../main/screens/OperitScreens.dart';
import '../../../main/screens/ScreenRouteRegistry.dart';
import '../../../theme/OperitGlassSurface.dart';
import '../../../theme/OperitTheme.dart';
import '../components/SettingsCategoryList.dart';
import '../components/SettingsDetailView.dart';
import '../components/SettingsLayoutMetrics.dart';
import '../models/SettingsModels.dart';
import '../../workbench/FeatureCenter.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.initialCategory, this.initialAnchor});

  final SettingsCategory? initialCategory;

  /// Section inside [initialCategory] to scroll to on open, if any.
  final SettingsAnchor? initialAnchor;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const Duration _detailSwitchDuration = Duration(milliseconds: 220);
  static const double _detailSwitchOffset = 0.025;

  late SettingsCategory? _phoneSelectedCategory = widget.initialCategory;
  late SettingsCategory _wideSelectedCategory =
      widget.initialCategory ?? SettingsCategory.model;
  TopBarController? _topBarController;
  bool _isCurrentMainScreen = true;
  bool _useWideLayout = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _topBarController = TopBarScope.of(context);
    _isCurrentMainScreen = MainScreenActivityScope.isCurrentScreenOf(context);
    _syncTopBarTitle();
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialCategory != widget.initialCategory ||
        oldWidget.initialAnchor != widget.initialAnchor) {
      _phoneSelectedCategory = widget.initialCategory;
      _wideSelectedCategory = widget.initialCategory ?? _wideSelectedCategory;
      _syncTopBarTitle();
    }
  }

  @override
  void dispose() {
    _topBarController?.clearTitleContent(owner: this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Wallpaper is for the chat page; settings stay on a solid surface
    // so cards and text never fight a high-contrast background image.
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: LayoutBuilder(
      builder: (context, constraints) {
        // Navigation consumes part of the window width. Using MediaQuery here
        // can squeeze the detail pane (including offstage cached pages) to
        // almost zero width and repeatedly fail ExpansionTile layout.
        final useWideLayout = settingsUseWideLayout(constraints.maxWidth);
        if (_useWideLayout != useWideLayout) {
          _useWideLayout = useWideLayout;
          _syncTopBarTitle();
        }
        if (useWideLayout) {
          return _buildWideSettingsLayout(context);
        }

        final selectedCategory = _phoneSelectedCategory;
        if (selectedCategory == null) {
          // 工作台已取消：功能中心并入设置首页，一个板块一种类型。
          return ListView(
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Text('功能中心', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
              const FeatureCenter(),
              SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.9,
                child: SettingsCategoryList(
                  selectedCategory: null,
                  onCategorySelected: _openPhoneCategory,
                ),
              ),
            ],
          );
        }

        return SettingsDetailView(
          category: selectedCategory,
          anchor: selectedCategory == widget.initialCategory
              ? widget.initialAnchor
              : null,
          onOpenProfile: () => _openPhoneCategory(SettingsCategory.profile),
        );
      },
    ),
    );
  }

  /// Builds the settings panes while preserving the backdrop during motion.
  Widget _buildWideSettingsLayout(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final themeSnapshot = OperitTheme.of(context).themePreferenceSnapshot;
    final backgroundVisible =
        themeSnapshot.useBackgroundImage &&
        themeSnapshot.backgroundImageUri != null &&
        themeSnapshot.backgroundImageUri!.isNotEmpty;
    final transparentSurface =
        (themeSnapshot.surfaceStyleFor(ThemeSurfaceRegion.panel) !=
        ThemeSurfaceStyle.normal);
    final sidebarColor = backgroundVisible
        ? colorScheme.surface
        : transparentSurface
        ? colorScheme.surface.withValues(alpha: 0.04)
        : colorScheme.surface;
    return Row(
      children: <Widget>[
        SizedBox(
          width: 260,
          child: OperitGlassSurface(
            color: sidebarColor,
            layer: OperitGlassSurfaceLayer.panel,
            transparentAlpha: 0.035,
            borderRadius: BorderRadius.zero,
            border: Border(
              right: BorderSide(
                color: colorScheme.outlineVariant.withValues(
                  alpha: transparentSurface ? 0.18 : 0.45,
                ),
              ),
            ),
            child: SettingsCategoryList(
              selectedCategory: _wideSelectedCategory,
              onCategorySelected: _selectWideCategory,
              showOverviewCards: false,
            ),
          ),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: _detailSwitchDuration,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) {
              return Stack(
                fit: StackFit.expand,
                children: <Widget>[...previousChildren, ?currentChild],
              );
            },
            transitionBuilder: (child, animation) {
              // Opacity isolates backdrop filters in a transparent saveLayer.
              // Keep the real background available throughout the transition.
              return SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(_detailSwitchOffset, 0),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              );
            },
            child: SettingsDetailView(
              key: ValueKey<SettingsCategory>(_wideSelectedCategory),
              category: _wideSelectedCategory,
              anchor: _wideSelectedCategory == widget.initialCategory
                  ? widget.initialAnchor
                  : null,
              onOpenProfile: () =>
                  _selectWideCategory(SettingsCategory.profile),
            ),
          ),
        ),
      ],
    );
  }

  /// Switches panes and removes report actions before the old pane animates out.
  void _selectWideCategory(SettingsCategory category) {
    if (_wideSelectedCategory == category) {
      return;
    }
    if (_isCurrentMainScreen &&
        _wideSelectedCategory == SettingsCategory.usage) {
      _topBarController?.clearActions();
    }
    setState(() {
      _wideSelectedCategory = category;
    });
    _syncTopBarTitle();
  }

  void _openPhoneCategory(SettingsCategory category) {
    final entry = ScreenRouteRegistry.toEntry(
      screen: SettingsScreenRoute(category: category),
    );
    AppRouterGateway.navigate(
      routeId: entry.routeId,
      args: entry.args,
      source: entry.source,
    );
  }

  void _syncTopBarTitle() {
    final controller = _topBarController;
    if (controller == null) {
      return;
    }
    if (!_isCurrentMainScreen) {
      controller.clearTitleContent(owner: this);
      return;
    }
    final category = _useWideLayout
        ? _wideSelectedCategory
        : _phoneSelectedCategory;
    if (category == null) {
      controller.clearTitleContent(owner: this);
      return;
    }
    final spec = SettingsCategorySpec.of(
      category,
      AppLocalizations.of(context)!,
    );
    controller.setTitleContent(
      TopBarTitleContent(
        (context) => Text(
          spec.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurface,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      owner: this,
    );
  }
}
