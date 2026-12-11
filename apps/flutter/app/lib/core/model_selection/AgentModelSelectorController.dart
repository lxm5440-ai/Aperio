// ignore_for_file: file_names

import 'package:flutter/foundation.dart';

import '../../data/model_selection/AgentModelSelectorRepository.dart';
import '../proxy/generated/CoreProxyModels.g.dart' as core_proxy;

/// Unified state container for the model selector's high-refresh state.
///
/// Both the popup and the embedded menu section previously duplicated this
/// state in two `State` objects and drove it with scattered `setState`
/// calls. They now share this [ChangeNotifier]; widgets render from it via
/// `ListenableBuilder` and only forward user intents.
class AgentModelSelectorController extends ChangeNotifier {
  Future<AgentModelSelectorData>? settingsFuture;
  AgentModelSelectorData? cachedData;
  String? expandedProviderId;
  String? expandedFamilyKey;
  bool sectionExpanded = false;
  bool dropdownExpanded = false;

  /// The chat model's thinking as last set here, shown over loaded data.
  core_proxy.ModelThinkingSettings? thinking;

  /// Starts (or restarts) a load, keeping any cached snapshot visible.
  void startLoad(
    Future<AgentModelSelectorData> future, {
    AgentModelSelectorData? cached,
  }) {
    if (cached != null) cachedData = cached;
    settingsFuture = future;
    notifyListeners();
  }

  /// Records a loaded snapshot without notifying: called during build.
  void recordLoaded(AgentModelSelectorData data) {
    cachedData = data;
  }

  /// Applies a thinking change; [reload] runs when the set failed.
  void applyThinking(
    core_proxy.ModelThinkingSettings? settings, {
    AgentModelSelectorData? updatedCache,
    Future<AgentModelSelectorData>? reload,
  }) {
    thinking = settings;
    if (updatedCache != null) cachedData = updatedCache;
    if (reload != null) settingsFuture = reload;
    notifyListeners();
  }

  /// Discards model-specific state when the target chat changes.
  void resetForTarget(AgentModelSelectorData? cached) {
    thinking = null;
    cachedData = cached;
    expandedProviderId = null;
    expandedFamilyKey = null;
    notifyListeners();
  }

  void setExpandedProvider(String? providerId) {
    expandedProviderId = providerId;
    if (providerId == null) expandedFamilyKey = null;
    notifyListeners();
  }

  void setExpandedFamily(String? familyKey) {
    expandedFamilyKey = familyKey;
    notifyListeners();
  }

  void toggleSection() {
    sectionExpanded = !sectionExpanded;
    if (!sectionExpanded) {
      dropdownExpanded = false;
      expandedProviderId = null;
    }
    notifyListeners();
  }

  void setDropdownExpanded(bool expanded) {
    dropdownExpanded = expanded;
    notifyListeners();
  }
}
