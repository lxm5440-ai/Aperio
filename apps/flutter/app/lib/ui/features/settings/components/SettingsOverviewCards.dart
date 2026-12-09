// ignore_for_file: file_names

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/bridge/ProxyCoreRuntimeBridge.dart';
import '../../../../core/proxy/generated/CoreProxyClients.g.dart';
import '../../../../core/proxy/generated/CoreProxyModels.g.dart'
    as core_proxy;
import '../../../common/ModelDisplayName.dart';
import '../../../theme/OperitGlassSurface.dart';
import '../data/UsageFormatters.dart';
import '../models/SettingsModels.dart';

/// Top overview cards on the (phone) settings home: the current chat model
/// and today's token usage. Both values load asynchronously and show '—'
/// until they arrive (or if loading fails); tapping a card opens the
/// matching settings category.
class SettingsOverviewCards extends StatefulWidget {
  const SettingsOverviewCards({
    super.key,
    required this.onCategorySelected,
    GeneratedCoreProxyClients? clients,
  }) : clients =
           clients ?? const GeneratedCoreProxyClients(ProxyCoreRuntimeBridge());

  final ValueChanged<SettingsCategory> onCategorySelected;
  final GeneratedCoreProxyClients clients;

  @override
  State<SettingsOverviewCards> createState() => _SettingsOverviewCardsState();
}

class _SettingsOverviewCardsState extends State<SettingsOverviewCards> {
  String? _modelName;
  String? _modelSubtitle;
  int? _todayInputTokens;
  int? _todayOutputTokens;
  StreamSubscription<Object?>? _bindingSubscription;

  @override
  void initState() {
    super.initState();
    _loadModel();
    _loadTodayTokens();
    // The list can stay mounted under the pushed detail route, so refresh
    // the model card when the chat binding changes elsewhere.
    _bindingSubscription = widget
        .clients
        .preferencesFunctionalConfigManager
        .functionModelBindingFlow()
        .skip(1)
        .listen((_) => _loadModel());
  }

  @override
  void dispose() {
    unawaited(_bindingSubscription?.cancel());
    super.dispose();
  }

  Future<void> _loadModel() async {
    try {
      final binding = await widget.clients.preferencesFunctionalConfigManager
          .getModelBindingForFunction(
            functionType: core_proxy.FunctionType.chat,
          );
      final summaries = await widget.clients.preferencesModelConfigManager
          .getAllModelSummaries();
      core_proxy.ProviderModelSummary? summary;
      for (final candidate in summaries) {
        if (candidate.providerId == binding.providerId &&
            candidate.modelId == binding.modelId) {
          summary = candidate;
          break;
        }
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _modelName = binding.modelId.trim().isEmpty
            ? '未配置'
            : modelDisplayName(binding.modelId, listedName: summary?.listedName);
        final providerName = summary?.providerName.trim() ?? '';
        _modelSubtitle = providerName.isEmpty ? '点击切换模型' : providerName;
      });
    } catch (_) {
      // Keep the '—' placeholder; the model category itself surfaces errors.
    }
  }

  Future<void> _loadTodayTokens() async {
    try {
      final records = await widget.clients.repositoryUsageStatisticsStore
          .getAllRequestRecords();
      final now = DateTime.now();
      final startMs = DateTime(now.year, now.month, now.day)
          .millisecondsSinceEpoch;
      final endMs = DateTime(now.year, now.month, now.day + 1)
          .millisecondsSinceEpoch;
      var inputTokens = 0;
      var outputTokens = 0;
      for (final record in records) {
        if (record.createdAtMs < startMs || record.createdAtMs >= endMs) {
          continue;
        }
        inputTokens += record.inputTokens;
        outputTokens += record.outputTokens;
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _todayInputTokens = inputTokens;
        _todayOutputTokens = outputTokens;
      });
    } catch (_) {
      // Keep the '—' placeholder; the usage category itself surfaces errors.
    }
  }

  @override
  Widget build(BuildContext context) {
    final inputTokens = _todayInputTokens;
    final outputTokens = _todayOutputTokens;
    final todayLoaded = inputTokens != null && outputTokens != null;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
        Expanded(
          child: _OverviewCard(
            icon: Icons.smart_toy_outlined,
            label: '当前模型',
            value: _modelName ?? '—',
            subtitle: _modelSubtitle ?? '点击切换模型',
            onTap: () => widget.onCategorySelected(SettingsCategory.model),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _OverviewCard(
            icon: Icons.query_stats_outlined,
            label: '今日 Token',
            value: todayLoaded
                ? formatCompactTokenCount(inputTokens + outputTokens)
                : '—',
            subtitle: todayLoaded
                ? '输入 ${formatCompactTokenCount(inputTokens)} · '
                      '输出 ${formatCompactTokenCount(outputTokens)}'
                : '点击查看用量',
            onTap: () => widget.onCategorySelected(SettingsCategory.usage),
          ),
        ),
        ],
      ),
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return OperitGlassSurface(
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.34),
      layer: OperitGlassSurfaceLayer.control,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(
        color: colorScheme.outlineVariant.withValues(alpha: 0.18),
      ),
      material: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[
                          colorScheme.primary.withValues(alpha: 0.20),
                          colorScheme.secondary.withValues(alpha: 0.12),
                        ],
                      ),
                    ),
                    child: Icon(icon, size: 17, color: colorScheme.primary),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: colorScheme.onSurface.withValues(alpha: 0.45),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colorScheme.onSurface,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.70),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
