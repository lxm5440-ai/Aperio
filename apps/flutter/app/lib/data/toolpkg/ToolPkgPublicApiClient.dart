// ignore_for_file: file_names

import '../../core/proxy/generated/CoreProxyClients.g.dart';

/// Data-layer client for ToolPkg public APIs: owner resolution, invocation,
/// and strict JSON shape validation shared by UI catalogs and repositories.
/// Contains no widget or presentation logic.
class ToolPkgPublicApiClient {
  const ToolPkgPublicApiClient({required this.clients});

  final GeneratedCoreProxyClients clients;

  /// Requires unique enabled owners that actually registered the exact API name.
  Future<List<String>> owners(String api) async {
    final declarations = await clients.application
        .packageManager()
        .getToolPkgPublicApiOwners(apiName: api);
    final owners = <String>{};
    for (final declaration in declarations) {
      if (declaration.apiName != api ||
          declaration.containerPackageName.isEmpty ||
          !owners.add(declaration.containerPackageName)) {
        throw StateError('Invalid or duplicate public API owner for $api.');
      }
    }
    return owners.toList(growable: false);
  }

  /// Calls a published method without executing an AI tool or a navigation action.
  Future<Object?> invoke(String owner, String api, Object? payload) =>
      clients.application.packageManager().invokeToolPkgPublicApi(
        packageName: owner,
        methodName: api,
        payload: payload,
      );

  /// Requires a JSON object without guessing field aliases or serializing DTOs.
  Map<String, Object?> object(Object? value, String path) {
    if (value is! Map || value.keys.any((key) => key is! String)) {
      throw FormatException('$path must be an object.');
    }
    return value.map((key, value) => MapEntry(key as String, value));
  }

  /// Requires the exact documented display fields, including nullable values.
  void fields(Map<String, Object?> data, Set<String> keys, String path) {
    if (data.length != keys.length || !keys.every(data.containsKey)) {
      throw FormatException('$path has invalid fields.');
    }
  }

  /// Requires a JSON array without synthesizing absent registry data.
  List<Object?> list(Object? value, String path) {
    if (value is! List) throw FormatException('$path must be an array.');
    return List<Object?>.of(value);
  }

  /// Requires display text while preserving the plugin's exact spelling.
  String text(Object? value, String path) {
    if (value is! String) throw FormatException('$path must be text.');
    return value;
  }

  /// Requires an explicit nullable display value rather than an absent field.
  String? nullableText(Object? value, String path) =>
      value == null ? null : text(value, path);

  /// Rejects blank registered identities without normalizing them.
  String identity(Object? value, String path) {
    final text = this.text(value, path);
    if (text.trim().isEmpty) throw FormatException('$path must not be blank.');
    return text;
  }
}
