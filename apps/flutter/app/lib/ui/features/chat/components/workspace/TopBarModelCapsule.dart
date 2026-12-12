// ignore_for_file: file_names

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../../data/model_selection/AgentModelSelectorRepository.dart';
import '../../../../common/ModelDisplayName.dart';
import '../../viewmodel/ChatViewModel.dart';

/// Right-hand top-bar capsule showing the current chat model; tapping
/// opens the large card model selector. The label re-reads the shared
/// selector repository whenever the chat or [revision] changes, so a
/// model switch is reflected without a second data path.
class TopBarModelCapsule extends StatefulWidget {
  const TopBarModelCapsule({
    super.key,
    required this.viewModel,
    required this.currentChatId,
    required this.onPressed,
    this.revision = 0,
  });

  final ChatViewModel viewModel;
  final String? currentChatId;
  final VoidCallback onPressed;

  /// Bump after the selector closes to refresh the displayed model.
  final int revision;

  @override
  State<TopBarModelCapsule> createState() => _TopBarModelCapsuleState();
}

class _TopBarModelCapsuleState extends State<TopBarModelCapsule> {
  String _label = '模型';

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  @override
  void didUpdateWidget(covariant TopBarModelCapsule oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentChatId != widget.currentChatId ||
        oldWidget.revision != widget.revision ||
        oldWidget.viewModel != widget.viewModel) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    final repository = AgentModelSelectorRepository(
      clients: widget.viewModel.clients,
    );
    try {
      final data = await repository.fetch(
        widget.currentChatId,
        forceRefresh: widget.revision > 0,
      );
      if (!mounted) return;
      final binding = data.selection.singleBinding;
      if (binding == null) return;
      final provider = data.providers
          .where((item) => item.id == binding.providerId)
          .firstOrNull;
      final model = provider?.models
          .where((item) => item.id == binding.modelId)
          .firstOrNull;
      setState(() {
        _label = modelDisplayName(
          binding.modelId,
          listedName: model?.listed?.name,
        );
      });
    } catch (_) {
      // Keep the generic label; the selector itself reports load errors.
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Material(
        color: colorScheme.surfaceContainerLow,
        shape: StadiumBorder(
          side: BorderSide(
            color: colorScheme.primary.withValues(alpha: 0.28),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onPressed,
          customBorder: const StadiumBorder(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 168),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.smart_toy_outlined,
                    size: 16,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(
                            color: colorScheme.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.expand_more_rounded,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
