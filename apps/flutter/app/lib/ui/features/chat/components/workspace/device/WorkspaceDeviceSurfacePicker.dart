// ignore_for_file: file_names
import 'package:flutter/material.dart';
import 'package:operit2/core/bridge/ProxyCoreRuntimeBridge.dart';
import 'package:operit2/core/proxy/generated/CoreProxyClients.g.dart';
import 'package:operit2/core/proxy/generated/CoreProxyModels.g.dart';
import '../WorkspaceArtifactOwner.dart';
import '../WorkspaceArtifactPicker.dart';
import 'BoundDeviceSurfaceStore.dart';

const _coreClients = GeneratedCoreProxyClients(ProxyCoreRuntimeBridge());

/// Distinguishes display targets from native windows in the shared surface inventory.
bool isDeviceDisplaySurface(RuntimeDeviceSurface surface) =>
    surface.windowId == null || surface.windowId!.startsWith('display:');

/// Retains both owner and native target when opening a device interface artifact.
class WorkspaceDeviceSurfaceSelection {
  /// Describes an existing desktop/window without taking ownership of its lifetime.
  const WorkspaceDeviceSurfaceSelection(this.owner, this.surface);

  /// Selects the device's primary screen independently of native window discovery.
  const WorkspaceDeviceSurfaceSelection.desktop(this.owner)
    : surface = const RuntimeDeviceSurface(
        windowId: null,
        title: '主屏幕',
        packageName: '',
        active: false,
      );

  final WorkspaceArtifactOwner owner;
  final RuntimeDeviceSurface surface;
}

/// Rebuilds a surface from a persisted binding (see BoundDeviceSurfaceStore).
RuntimeDeviceSurface boundSurface({
  required String? windowId,
  required String title,
  required String packageName,
}) => RuntimeDeviceSurface(
  windowId: windowId,
  title: title,
  packageName: packageName,
  active: false,
);

/// Discovers the desktops and native windows of online device-space members.
Future<WorkspaceDeviceSurfaceSelection?> showWorkspaceDeviceSurfacePicker(
  BuildContext context, {
  GeneratedCoreProxyClients clients = _coreClients,
}) => showDialog<WorkspaceDeviceSurfaceSelection>(
  context: context,
  builder: (_) => _DeviceSurfacePicker(clients: clients),
);

/// Lists only explicit windows on the current artifact owner.
Future<RuntimeDeviceSurface?> showWorkspaceDeviceWindowPicker(
  BuildContext context, {
  required String? nodeId,
  required String? windowId,
  GeneratedCoreProxyClients clients = _coreClients,
}) => showDialog<RuntimeDeviceSurface>(
  context: context,
  builder: (_) =>
      _DeviceWindowPicker(clients: clients, nodeId: nodeId, windowId: windowId),
);

/// Lists each attached screen independently on the current artifact owner.
Future<RuntimeDeviceSurface?> showWorkspaceDeviceScreenPicker(
  BuildContext context, {
  required String? nodeId,
  required String? windowId,
  GeneratedCoreProxyClients clients = _coreClients,
}) => showDialog<RuntimeDeviceSurface>(
  context: context,
  builder: (_) => _DeviceWindowPicker(
    clients: clients,
    nodeId: nodeId,
    windowId: windowId,
    screens: true,
  ),
);

class _DeviceSurfacePicker extends StatefulWidget {
  /// Creates an independent device-space discovery lifetime.
  const _DeviceSurfacePicker({required this.clients});

  final GeneratedCoreProxyClients clients;

  /// Retains the routed discovery requests until refresh.
  @override
  State<_DeviceSurfacePicker> createState() => _DeviceSurfacePickerState();
}

class _DeviceSurfacePickerState extends State<_DeviceSurfacePicker> {
  late Future<RuntimeDeviceSpaceTopology> _topology;
  WorkspaceDeviceSurfaceSelection? _bound;
  bool _boundLoaded = false;
  bool _autoBindAttempted = false;

  /// Starts discovery as soon as the picker opens.
  @override
  void initState() {
    super.initState();
    _reload();
  }

  /// Refreshes reachability and discards the old device window lists.
  void _reload() {
    _topology = widget.clients.server.runtimeRemoteLinkService
        .deviceSpaceTopology();
    BoundDeviceSurfaceStore.load().then((bound) {
      if (mounted) {
        setState(() {
          _bound = bound;
          _boundLoaded = true;
        });
      }
    });
  }

  /// Binds the local device's primary screen the first time the picker
  /// opens, so the user's own phone can be invoked directly afterwards.
  void _maybeAutoBindLocal(
    RuntimeDeviceSpaceTopology topology,
    List<RuntimeDeviceSpaceDevice> devices,
  ) {
    if (!_boundLoaded || _bound != null || _autoBindAttempted) return;
    _autoBindAttempted = true;
    for (final device in devices) {
      if (device.deviceId == topology.currentDeviceId) {
        final selection = WorkspaceDeviceSurfaceSelection.desktop(
          WorkspaceArtifactOwner.fromDevice(device, topology.currentDeviceId),
        );
        BoundDeviceSurfaceStore.save(selection);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _bound = selection);
        });
        return;
      }
    }
  }

  void _openBound() {
    final bound = _bound;
    if (bound != null) Navigator.pop(context, bound);
  }

  Future<void> _unbind() async {
    await BoundDeviceSurfaceStore.clear();
    if (mounted) {
      setState(() {
        _bound = null;
        _autoBindAttempted = true;
      });
    }
  }

  /// Keeps each device visible while its own targets are loading.
  @override
  Widget build(BuildContext context) => WorkspaceArtifactPicker(
    title: '选择设备界面',
    closeLabel: '关闭',
    onRefresh: () => setState(_reload),
    child: FutureBuilder<RuntimeDeviceSpaceTopology>(
      key: ObjectKey(_topology),
      future: _topology,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return WorkspaceArtifactPickerStatus(
            '无法读取设备列表',
            error: snapshot.error,
          );
        }
        final topology = snapshot.data;
        if (topology == null) {
          return const WorkspaceArtifactPickerStatus('正在查找在线设备…');
        }

        final currentId = topology.currentDeviceId;
        final devices =
            topology.devices
                .where(
                  (device) => device.online || device.deviceId == currentId,
                )
                .toList()
              ..sort((a, b) {
                final localOrder = (b.deviceId == currentId ? 1 : 0).compareTo(
                  a.deviceId == currentId ? 1 : 0,
                );
                return localOrder == 0
                    ? a.deviceName.compareTo(b.deviceName)
                    : localOrder;
              });
        if (devices.isEmpty) {
          return const WorkspaceArtifactPickerStatus('设备空间暂无在线设备');
        }
        _maybeAutoBindLocal(topology, devices);
        final bound = _bound;

        return Column(
          spacing: 6,
          children: [
            if (bound != null)
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.phone_android_outlined),
                  title: Text(
                    '已绑定：${bound.owner.deviceName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    bound.surface.windowId == null
                        ? '主屏幕 · 点按直接打开'
                        : '${bound.surface.title} · 点按直接打开',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.link_off_outlined),
                    tooltip: '解除绑定',
                    onPressed: _unbind,
                  ),
                  onTap: _openBound,
                ),
              ),
            for (final device in devices)
              _DeviceGroup(
                key: ValueKey(device.deviceId),
                owner: WorkspaceArtifactOwner.fromDevice(device, currentId),
                loadSurfaces: () => widget
                    .clients
                    .servicesRuntimeDeviceSurfaceService
                    .listDeviceSurfaces(targetNodeId: device.deviceId),
              ),
          ],
        );
      },
    ),
  );
}

class _DeviceGroup extends StatelessWidget {
  /// Groups a device's primary screen, screen inventory and windows under its identity.
  const _DeviceGroup({
    super.key,
    required this.owner,
    required this.loadSurfaces,
  });

  final WorkspaceArtifactOwner owner;
  final Future<List<RuntimeDeviceSurface>> Function() loadSurfaces;

  /// Returns the exact target and its owner to the workspace, remembering
  /// it as the bound device surface for direct invocation next time.
  void _select(BuildContext context, RuntimeDeviceSurface surface) {
    final selection = WorkspaceDeviceSurfaceSelection(owner, surface);
    BoundDeviceSurfaceStore.save(selection);
    Navigator.pop(context, selection);
  }

  /// Keeps the primary shortcut visible while screen and window inventories load on demand.
  @override
  Widget build(BuildContext context) {
    final desktop = WorkspaceDeviceSurfaceSelection.desktop(owner);
    return WorkspaceArtifactDeviceGroup(
      owner: owner,
      children: [
        WorkspaceArtifactPrimaryAction(
          icon: Icons.desktop_windows_outlined,
          label: desktop.surface.title,
          onTap: () {
            BoundDeviceSurfaceStore.save(desktop);
            Navigator.pop(context, desktop);
          },
        ),
        ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          leading: const Icon(Icons.monitor_outlined),
          title: const Text('选择屏幕'),
          childrenPadding: const EdgeInsetsDirectional.only(
            start: 12,
            bottom: 4,
          ),
          children: [
            _WindowList(
              loadSurfaces: loadSurfaces,
              screens: true,
              onSelect: (screen) => _select(context, screen),
            ),
          ],
        ),
        ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          controlAffinity: ListTileControlAffinity.trailing,
          leading: const Icon(Icons.layers_outlined),
          title: const Text('选择窗口'),
          childrenPadding: const EdgeInsetsDirectional.only(
            start: 12,
            bottom: 4,
          ),
          children: [
            _WindowList(
              loadSurfaces: loadSurfaces,
              onSelect: (window) => _select(context, window),
            ),
          ],
        ),
      ],
    );
  }
}

class _DeviceWindowPicker extends StatefulWidget {
  /// Opens a picker for the current artifact's owner and marks its locked window.
  const _DeviceWindowPicker({
    required this.clients,
    required this.nodeId,
    required this.windowId,
    this.screens = false,
  });

  final GeneratedCoreProxyClients clients;
  final String? nodeId;
  final String? windowId;
  final bool screens;

  /// Retains one window query per refresh.
  @override
  State<_DeviceWindowPicker> createState() => _DeviceWindowPickerState();
}

class _DeviceWindowPickerState extends State<_DeviceWindowPicker> {
  int _refreshRevision = 0;

  /// Offers exact native window targets for locking.
  @override
  Widget build(BuildContext context) => WorkspaceArtifactPicker(
    title: widget.screens ? '切换屏幕' : '锁定窗口',
    closeLabel: '关闭',
    onRefresh: () => setState(() => _refreshRevision++),
    child: _WindowList(
      key: ValueKey(_refreshRevision),
      loadSurfaces: () => widget.clients.servicesRuntimeDeviceSurfaceService
          .listDeviceSurfaces(targetNodeId: widget.nodeId),
      selectedId: widget.windowId,
      screens: widget.screens,
      onSelect: (window) => Navigator.pop(context, window),
    ),
  );
}

class _WindowList extends StatefulWidget {
  /// Displays the requested screen or window inventory and its discovery state.
  const _WindowList({
    super.key,
    required this.loadSurfaces,
    required this.onSelect,
    this.selectedId,
    this.screens = false,
  });

  final Future<List<RuntimeDeviceSurface>> Function() loadSurfaces;
  final ValueChanged<RuntimeDeviceSurface> onSelect;
  final String? selectedId;
  final bool screens;

  /// Starts discovery when the user first opens the window list.
  @override
  State<_WindowList> createState() => _WindowListState();
}

class _WindowListState extends State<_WindowList> {
  late final Future<List<RuntimeDeviceSurface>> _surfaces = widget
      .loadSurfaces();

  /// Reports target discovery without affecting the independent primary-screen action.
  @override
  Widget build(BuildContext context) =>
      FutureBuilder<List<RuntimeDeviceSurface>>(
        future: _surfaces,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return WorkspaceArtifactPickerStatus(
              widget.screens ? '无法读取屏幕列表' : '无法读取窗口列表',
              error: snapshot.error,
            );
          }
          final targets = snapshot.data;
          if (targets == null) {
            return WorkspaceArtifactPickerStatus(
              widget.screens ? '正在读取屏幕…' : '正在读取窗口…',
            );
          }
          final windows = targets.where(
            (surface) => isDeviceDisplaySurface(surface) == widget.screens,
          );
          if (windows.isEmpty) {
            return WorkspaceArtifactPickerStatus(
              widget.screens ? '这台设备没有可用的屏幕' : '这台设备没有可用的窗口',
            );
          }
          return Column(
            children: [
              for (final window in windows)
                _SurfaceTile(
                  surface: window,
                  selected: window.windowId == widget.selectedId,
                  onTap: () => widget.onSelect(window),
                ),
            ],
          );
        },
      );
}

class _SurfaceTile extends StatelessWidget {
  /// Displays one native target as a single full-row action.
  const _SurfaceTile({
    required this.surface,
    required this.onTap,
    this.selected = false,
  });

  final RuntimeDeviceSurface surface;
  final VoidCallback onTap;
  final bool selected;

  /// Shows an application name when the native window has no title.
  @override
  Widget build(BuildContext context) {
    final title = surface.title.trim();
    final app = surface.packageName.trim();
    final label = title.isNotEmpty
        ? title
        : app.isNotEmpty
        ? app
        : '未命名窗口';
    final subtitle = [
      if (title.isNotEmpty && app.isNotEmpty && app != title) app,
      if (surface.active && !selected) '当前窗口',
    ].join(' · ');
    return ListTile(
      leading: Icon(
        isDeviceDisplaySurface(surface)
            ? Icons.monitor_outlined
            : Icons.web_asset_outlined,
      ),
      title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: subtitle.isEmpty
          ? null
          : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      selected: selected,
      trailing: selected ? const Icon(Icons.check) : null,
      onTap: onTap,
    );
  }
}
