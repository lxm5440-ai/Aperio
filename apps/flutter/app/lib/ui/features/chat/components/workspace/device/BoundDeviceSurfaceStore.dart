// ignore_for_file: file_names
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../WorkspaceArtifactOwner.dart';
import 'WorkspaceDeviceSurfacePicker.dart';

/// Persists the user's bound device surface so it can be invoked directly
/// without re-selecting it every time.
///
/// The binding is stored as a small JSON file in the app documents
/// directory. It only contains the device-space identity the app already
/// knows (node id, display name, platform) plus the chosen surface; no
/// extra personal identifiers are collected.
class BoundDeviceSurfaceStore {
  BoundDeviceSurfaceStore._();

  static const _fileName = 'bound_device_surface.json';

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_fileName');
  }

  /// Loads the bound selection, or null when nothing is bound yet.
  static Future<WorkspaceDeviceSurfaceSelection?> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      final nodeId = decoded['nodeId'] as String?;
      final deviceName = decoded['deviceName'] as String?;
      if (nodeId == null || nodeId.isEmpty || deviceName == null) {
        return null;
      }
      return WorkspaceDeviceSurfaceSelection(
        WorkspaceArtifactOwner(
          nodeId: nodeId,
          deviceName: deviceName,
          platform: decoded['platform'] as String? ?? '',
          isLocal: decoded['isLocal'] as bool? ?? false,
        ),
        // RuntimeDeviceSurface is reconstructed through the desktop
        // shortcut when only the primary screen was bound; explicit
        // windows keep their native id and title.
        boundSurface(
          windowId: decoded['windowId'] as String?,
          title: decoded['title'] as String? ?? '主屏幕',
          packageName: decoded['packageName'] as String? ?? '',
        ),
      );
    } catch (_) {
      // A corrupt binding must never block opening the picker.
      return null;
    }
  }

  /// Saves [selection] as the bound device surface.
  static Future<void> save(WorkspaceDeviceSurfaceSelection selection) async {
    try {
      final file = await _file();
      await file.writeAsString(
        jsonEncode(<String, dynamic>{
          'nodeId': selection.owner.nodeId,
          'deviceName': selection.owner.deviceName,
          'platform': selection.owner.platform,
          'isLocal': selection.owner.isLocal,
          'windowId': selection.surface.windowId,
          'title': selection.surface.title,
          'packageName': selection.surface.packageName,
        }),
      );
    } catch (_) {
      // Binding is a convenience; failing to persist is not fatal.
    }
  }

  /// Removes the current binding.
  static Future<void> clear() async {
    try {
      final file = await _file();
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Ignore: the next save overwrites any stale binding.
    }
  }
}
