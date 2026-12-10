// ignore_for_file: file_names

part of 'DrawerContent.dart';

/// Describes one visible tree row without constructing its controls or render objects.
class _SidebarRow {
  /// Keeps identity independent of position when a directory expands or moves.
  const _SidebarRow(this.id, this.build);

  final String id;
  final Widget Function() build;
}

extension _LazyWorkspaceContent on _DrawerContentState {
  /// Shares one recycling sliver across projects, groups, branches, and recent chats.
  Widget _workspaceHistorySliver(
    List<_WorkspaceSection> sections,
    bool searching, {
    List<core_proxy.ChatHistoryListItem> recent = const [],
  }) {
    // Recent shortcuts must not duplicate the project rows below: while the
    // recent section is visible, its chats are excluded from the sections.
    // Searching drops the recent section entirely (sections already filter
    // to matches), and collapsing it restores the full section lists, so no
    // conversation ever becomes unreachable.
    final showRecent = recent.isNotEmpty && !searching;
    final recentShownIds = showRecent && !_recentHistoryCollapsed
        ? recent
              .take(_DrawerContentState._previewLimit)
              .map((chat) => chat.id)
              .toSet()
        : const <String>{};
    // Four clearly separated blocks, one kind each: 普通聊天 (unbound
    // chats, 未分组 appears only here), then 工作区 (bound workspaces).
    // 角色卡 / 记忆 blocks follow in the owning scroll view.
    final normalSections =
        sections.where((section) => section.workspaceId == null).toList();
    final workspaceSections =
        sections.where((section) => section.workspaceId != null).toList();
    Iterable<_SidebarRow> sectionRows(List<_WorkspaceSection> list) sync* {
      for (var index = 0; index < list.length; index++) {
        yield* _workspaceSectionRows(
          _sectionWithout(list[index], recentShownIds),
          searching,
          topPadding: widget.conversationsOnly && index > 0 ? 8 : 0,
          suppressEmpty:
              list[index].histories.isNotEmpty &&
              list[index].histories.every(
                (chat) => recentShownIds.contains(chat.id),
              ),
        );
      }
    }

    final rows = <_SidebarRow>[
      if (showRecent) ..._recentHistoryRows(recent),
      if (!searching || normalSections.isNotEmpty) ...< _SidebarRow>[
        _SidebarRow(
          'block:normal',
          () => _sidebarBlockHeader(
            icon: Icons.chat_bubble_outline_rounded,
            label: '普通聊天',
            lightLine: const Color(0xFFD8BFA5),
            lightIcon: const Color(0xFF9A6B4F),
          ),
        ),
        if (normalSections.isEmpty)
          _SidebarRow(
            'block:normal-empty',
            () => SidebarStatusText(
              text: '暂无普通聊天',
              appearance: widget.appearance,
            ),
          ),
        ...sectionRows(normalSections),
      ],
      if (!searching || workspaceSections.isNotEmpty) ...<_SidebarRow>[
        _SidebarRow(
          'block:workspace',
          () => _sidebarBlockHeader(
            icon: Icons.folder_outlined,
            label: '工作区',
            lightLine: const Color(0xFFB7C9B8),
            lightIcon: const Color(0xFF5F7A63),
            trailingLabel: '新建',
            trailingIcon: Icons.add_rounded,
            onTrailing: () => unawaited(_showCreateWorkspaceDialog()),
          ),
        ),
        if (workspaceSections.isEmpty)
          _SidebarRow(
            'block:workspace-empty',
            () => SidebarStatusText(
              text: '暂无工作区，点右上角新建',
              appearance: widget.appearance,
            ),
          ),
        ...sectionRows(workspaceSections),
      ],
    ];
    final indices = <String, int>{
      for (var index = 0; index < rows.length; index++) rows[index].id: index,
    };
    return SliverList(
      key: const ValueKey('workspace-history-list'),
      delegate: SliverChildBuilderDelegate(
        (context, index) => KeyedSubtree(
          key: ValueKey(rows[index].id),
          child: rows[index].build(),
        ),
        childCount: rows.length,
        findChildIndexCallback: (key) =>
            key is ValueKey<String> ? indices[key.value] : null,
        addAutomaticKeepAlives: false,
      ),
    );
  }

  /// Copies [section] without the chats already shown as recent shortcuts.
  _WorkspaceSection _sectionWithout(
    _WorkspaceSection section,
    Set<String> excludedIds,
  ) {
    if (excludedIds.isEmpty) return section;
    return _WorkspaceSection(
      key: section.key,
      label: section.label,
      workspaceId: section.workspaceId,
      subtitle: section.subtitle,
      canCreate: section.canCreate,
    )..histories.addAll(
      section.histories.where((chat) => !excludedIds.contains(chat.id)),
    );
  }

  /// Flattens a project header and only its currently expanded groups.
  Iterable<_SidebarRow> _workspaceSectionRows(
    _WorkspaceSection section,
    bool searching, {
    required double topPadding,
    bool suppressEmpty = false,
  }) sync* {
    final expanded =
        searching && widget.conversationsOnly ||
        !_collapsedWorkspaces.contains(section.key);
    // The 普通聊天 block header replaces the unbound section header, so
    // the same title never appears twice.
    if (section.workspaceId != null)
    yield _SidebarRow(
      'header:${section.key}',
      () => Padding(
        padding: EdgeInsets.only(top: topPadding),
        child: _WorkspaceHeader(
          key: ValueKey('workspace-header:${section.key}'),
          label: section.label,
          subtitle: section.subtitle,
          unbound: section.workspaceId == null,
          flat: widget.conversationsOnly,
          expanded: expanded,
          pinned: _pinnedDirectories.contains(
            SidebarDirectory.workspace(section.workspaceId),
          ),
          appearance: widget.appearance,
          canCreate: section.canCreate,
          onToggleExpanded: () => _toggleWorkspace(section.key),
          onCreateConversation: () =>
              unawaited(_createConversation(workspaceId: section.workspaceId)),
          onCreateGroup: () => unawaited(_createWorkspaceGroup(section)),
          onTogglePinned: () => unawaited(
            _toggleDirectoryPinned(
              SidebarDirectory.workspace(section.workspaceId),
            ),
          ),
          onDelete: section.workspaceId == null
              ? null
              : () => unawaited(_deleteWorkspace(section)),
        ),
      ),
    );
    if (!expanded) return;
    if (section.histories.isEmpty) {
      // A section emptied only by recent-shortcut deduplication is not
      // actually empty; its chats are listed under 最近会话 above.
      if (widget.conversationsOnly && !suppressEmpty) {
        yield _SidebarRow(
          'empty:${section.key}',
          () => SidebarStatusText(text: '暂无会话', appearance: widget.appearance),
        );
      }
      return;
    }
    final groups = _nativeGroups(section);
    for (var index = 0; index < groups.length; index++) {
      final group = groups[index];
      final open =
          searching && widget.conversationsOnly ||
          !_collapsedGroups.contains(group.key);
      final top = widget.conversationsOnly && index > 0 ? 4.0 : 0.0;
      yield _SidebarRow(
        'group:${group.key}',
        () => Padding(
          padding: EdgeInsets.only(top: top),
          child: _GroupSectionHeader(
            key: ValueKey('workspace-group:${group.key}'),
            group: group,
            pinned: _pinnedDirectories.contains(group.directory),
            expanded: open,
            compact: widget.conversationsOnly,
            appearance: widget.appearance,
            canCreate: section.canCreate,
            onToggleExpanded: () => _toggleGroup(group.key),
            onCreateChat: () => unawaited(
              _runGroupMutation(
                () => _createGroupedConversation(section, group.name),
              ),
            ),
            onCreateGroup: () => unawaited(_createWorkspaceGroup(section)),
            onRename: () => unawaited(_renameWorkspaceGroup(section, group)),
            onTogglePinned: () =>
                unawaited(_toggleDirectoryPinned(group.directory)),
            onDissolve: () =>
                unawaited(_dissolveWorkspaceGroup(section, group)),
            canAcceptDrop: (chat) => _workspaceKey(chat) == section.key,
            onMoveToGroup: (chat) => unawaited(
              _runGroupMutation(() => _moveWorkspaceGroup(chat, group.name)),
            ),
          ),
        ),
      );
      if (open) yield* _workspaceGroupRows(group, searching);
    }
  }

  /// Keeps expansion in the drawer owner while offscreen conversation widgets are disposed.
  Iterable<_SidebarRow> _workspaceGroupRows(
    _NativeWorkspaceGroup group,
    bool searching,
  ) sync* {
    final tree = ChatHistoryTree(group.histories);
    final retained = tree.matching(
      (chat) =>
          chat.pinned ||
          chat.id == widget.currentChatId ||
          widget.activeStreamingChatIds.contains(chat.id),
    );
    final preview = [
      for (var index = 0; index < tree.roots.length; index++)
        if (index < _DrawerContentState._previewLimit ||
            retained.contains(tree.roots[index].id))
          tree.roots[index],
    ];
    final expanded = _expandedWorkspaces.contains(group.key);
    final rows = <_SidebarRow>[];

    /// Appends lightweight row factories for expanded descendants in tree order.
    void append(core_proxy.ChatHistoryListItem chat, int depth) {
      final children = tree.children[chat.id]!;
      final open = searching || _expandedChatBranches.contains(chat.id);
      rows.add(
        _SidebarRow(
          'chat:${chat.id}',
          () => Padding(
            padding: EdgeInsetsDirectional.only(
              start: (widget.conversationsOnly ? 20.0 : 16.0) + depth * 16,
            ),
            child: _historyRow(
              chat,
              childCount: children.length,
              childrenExpanded: open,
            ),
          ),
        ),
      );
      if (open) {
        for (final child in children) {
          append(child, depth + 1);
        }
      }
    }

    for (final chat in searching || expanded ? tree.roots : preview) {
      append(chat, 0);
    }
    if (!searching && preview.length < tree.roots.length) {
      rows.add(
        _SidebarRow(
          'limit:${group.key}',
          () => Padding(
            padding: EdgeInsetsDirectional.only(
              start: widget.conversationsOnly ? 20 : 0,
            ),
            child: _HistoryLimitButton(
              key: ValueKey('history-limit:${group.key}'),
              icon: expanded ? Icons.expand_less : Icons.expand_more,
              label: expanded
                  ? '收起'
                  : '展开更多 ${tree.roots.length - preview.length}',
              workspaceStyle: true,
              flat: widget.conversationsOnly,
              appearance: widget.appearance,
              onClick: () => _togglePreview(group.key),
            ),
          ),
        ),
      );
    }
    for (var index = 0; index < rows.length; index++) {
      final row = rows[index];
      final first = index == 0, last = index == rows.length - 1;
      yield _SidebarRow(
        row.id,
        () => widget.conversationsOnly
            ? _DesktopGroupBody(
                appearance: widget.appearance,
                first: first,
                last: last,
                child: row.build(),
              )
            : row.build(),
      );
    }
  }

  /// Recent shortcuts, capped at the preview limit. There is deliberately
  /// no expand-all row: expanding used to repeat every conversation that
  /// the project sections below already list.
  Iterable<_SidebarRow> _recentHistoryRows(
    List<core_proxy.ChatHistoryListItem> histories,
  ) sync* {
    yield _SidebarRow('recent:header', _desktopRecentHeader);
    if (_recentHistoryCollapsed) return;
    for (final chat in histories.take(_DrawerContentState._previewLimit)) {
      yield _SidebarRow(
        'recent:${chat.id}',
        () => _historyRow(chat, recent: true),
      );
    }
  }
}
