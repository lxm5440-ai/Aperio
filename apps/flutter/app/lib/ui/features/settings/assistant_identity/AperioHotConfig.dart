// ignore_for_file: file_names

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/host/FileSaveService.dart';
import '../app_access/AppAccessStore.dart';
import 'AssistantIdentityStore.dart';

/// Hot-update config + config backup bundle (Dart side).
///
/// Hot config: `aperio_hot_config.json` in the app documents
/// directory wins, the support-directory mirror is second, built-in
/// defaults are the fallback. Editing that file (or using the
/// in-app editor below) changes deep-link templates, shortcut skill
/// templates and path priority with no recompile. External entries
/// override built-ins by package name / template id; anything the
/// file omits keeps its built-in value, and a corrupt file falls
/// back to built-ins instead of breaking startup.
///
/// Backup bundle: one JSON file carrying assistant identity,
/// app-access switches, hot config (incl. skill templates and
/// memory entries kept in config) with a config version and a
/// SHA-256 checksum over the payload. It is NOT encrypted: the
/// Dart dependencies only provide hashing (`crypto`), no vetted
/// symmetric cipher / key storage is wired up, and a home-grown
/// cipher would be worse than an honest label — the bundle says so
/// in `encrypted: false` + `encryptionNote`, and the import dialog
/// repeats it. Import verifies version + checksum first, writes a
/// pre-import backup of the current config into the documents
/// directory, and only then applies anything, so a bad import can
/// be rolled back by importing that file.
///
/// Memory note: core/Rust memory entries have no Dart store to read
/// today, so only memory entries kept in this config file
/// (`memoryEntries`) travel in the bundle; core memory still rides
/// the existing snapshot/chat backup in Settings → 数据.
class SkillTemplate {
  const SkillTemplate({
    required this.id,
    required this.title,
    required this.prompt,
    this.deepLinkTemplate = '',
  });

  final String id;
  final String title;

  /// Instruction template; `{query}` is replaced with user input.
  final String prompt;
  final String deepLinkTemplate;

  SkillTemplate copyWith({String? title, String? prompt, String? deepLink}) =>
      SkillTemplate(
        id: id,
        title: title ?? this.title,
        prompt: prompt ?? this.prompt,
        deepLinkTemplate: deepLink ?? deepLinkTemplate,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'prompt': prompt,
    'deepLinkTemplate': deepLinkTemplate,
  };

  static SkillTemplate? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] as String? ?? '').trim();
    final title = (raw['title'] as String? ?? '').trim();
    if (id.isEmpty || title.isEmpty) return null;
    return SkillTemplate(
      id: id,
      title: title,
      prompt: (raw['prompt'] as String? ?? '').trim(),
      deepLinkTemplate: (raw['deepLinkTemplate'] as String? ?? '').trim(),
    );
  }
}

class AperioHotConfig {
  const AperioHotConfig({
    this.configVersion = AperioHotConfigStore.currentConfigVersion,
    this.deepLinkTemplates = const <String, String>{},
    this.skillTemplates = const <SkillTemplate>[],
    this.pathPriority = const <String>[],
    this.memoryEntries = const <String>[],
    this.source = 'builtin',
  });

  final int configVersion;

  /// packageName -> deep-link template ({query}/{lat}/{lon}).
  final Map<String, String> deepLinkTemplates;
  final List<SkillTemplate> skillTemplates;

  /// Access-path priority, e.g. deepLink > shizukuUi > estimate.
  final List<String> pathPriority;
  final List<String> memoryEntries;

  /// Where the effective config came from: documents/support/builtin.
  final String source;

  AperioHotConfig copyWith({
    Map<String, String>? deepLinkTemplates,
    List<SkillTemplate>? skillTemplates,
    List<String>? pathPriority,
    List<String>? memoryEntries,
  }) => AperioHotConfig(
    configVersion: configVersion,
    deepLinkTemplates: deepLinkTemplates ?? this.deepLinkTemplates,
    skillTemplates: skillTemplates ?? this.skillTemplates,
    pathPriority: pathPriority ?? this.pathPriority,
    memoryEntries: memoryEntries ?? this.memoryEntries,
    source: source,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'configVersion': configVersion,
    'deepLinkTemplates': deepLinkTemplates,
    'skillTemplates': skillTemplates.map((t) => t.toJson()).toList(),
    'pathPriority': pathPriority,
    'memoryEntries': memoryEntries,
  };
}

class AperioHotConfigStore {
  AperioHotConfigStore._();

  static const int currentConfigVersion = 1;
  static const String fileName = 'aperio_hot_config.json';

  static AperioHotConfig? _cached;

  static AperioHotConfig builtin() => AperioHotConfig(
    deepLinkTemplates: <String, String>{
      for (final route in directAccessPresets) route.packageName: route.scheme,
    },
    skillTemplates: const <SkillTemplate>[
      SkillTemplate(
        id: 'route_query',
        title: '查路线',
        prompt: '查{query}的路线：整句搜索起点到终点，读时长/里程/费用后在浮层汇报，不停留在地图全屏。',
        deepLinkTemplate:
            'amapuri://route/plan/?dname={query}&dev=1&t=0',
      ),
      SkillTemplate(
        id: 'nearby_search',
        title: '找附近',
        prompt: '找附近的{query}：优先用已接入的地图/生活应用真访问，结果在浮层汇报。',
      ),
      SkillTemplate(
        id: 'quick_note',
        title: '记一件事',
        prompt: '把「{query}」记进记忆，并确认记了什么。',
      ),
      SkillTemplate(
        id: 'translate_read',
        title: '翻译朗读',
        prompt: '把「{query}」翻译成中文并朗读，先给译文再简短说明。',
      ),
    ],
    pathPriority: const <String>['deepLink', 'shizukuUi', 'estimate'],
  );

  static Future<List<(File, String)>> _files() async {
    final files = <(File, String)>[];
    try {
      final docs = await getApplicationDocumentsDirectory();
      files.add((File('${docs.path}/$fileName'), 'documents'));
    } catch (_) {}
    try {
      final support = await getApplicationSupportDirectory();
      final mirror = File('${support.path}/$fileName');
      if (!files.any((entry) => entry.$1.path == mirror.path)) {
        files.add((mirror, 'support'));
      }
    } catch (_) {}
    return files;
  }

  /// Documents first, support mirror second, built-in fallback.
  /// External entries override built-ins key by key.
  static Future<AperioHotConfig> load({bool force = false}) async {
    if (_cached != null && !force) return _cached!;
    final base = builtin();
    var effective = base;
    for (final (file, source) in await _files()) {
      try {
        if (!await file.exists()) continue;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map<String, dynamic>) continue;
        effective = _merge(base, decoded, source);
        break;
      } catch (_) {
        // Corrupt external file: keep looking, then built-ins.
      }
    }
    _cached = effective;
    return effective;
  }

  static AperioHotConfig _merge(
    AperioHotConfig base,
    Map<String, dynamic> json,
    String source,
  ) {
    final deepLinks = Map<String, String>.of(base.deepLinkTemplates);
    final rawLinks = json['deepLinkTemplates'];
    if (rawLinks is Map) {
      rawLinks.forEach((key, value) {
        final template = value.toString().trim();
        if (template.isNotEmpty) deepLinks[key.toString()] = template;
      });
    }
    final skills = <String, SkillTemplate>{
      for (final t in base.skillTemplates) t.id: t,
    };
    final rawSkills = json['skillTemplates'];
    if (rawSkills is List) {
      for (final raw in rawSkills) {
        final template = SkillTemplate.fromJson(raw);
        if (template != null) skills[template.id] = template;
      }
    }
    List<String> stringList(Object? raw, List<String> fallback) {
      if (raw is! List) return fallback;
      final values = raw
          .map((item) => item.toString().trim())
          .where((item) => item.isNotEmpty)
          .toList(growable: false);
      return values.isEmpty ? fallback : values;
    }

    return AperioHotConfig(
      configVersion:
          (json['configVersion'] as num? ?? currentConfigVersion).toInt(),
      deepLinkTemplates: deepLinks,
      skillTemplates: skills.values.toList(growable: false),
      pathPriority: stringList(json['pathPriority'], base.pathPriority),
      memoryEntries: stringList(json['memoryEntries'], base.memoryEntries),
      source: source,
    );
  }

  static Future<void> save(AperioHotConfig config) async {
    _cached = config;
    final encoded = const JsonEncoder.withIndent(
      '  ',
    ).convert(config.toJson());
    for (final (file, _) in await _files()) {
      try {
        await file.writeAsString(encoded, flush: true);
      } catch (_) {}
    }
  }
}

/// Config backup bundle export/import. See file header for the
/// not-encrypted rationale.
class AperioConfigBackup {
  AperioConfigBackup._();

  static const String format = 'aperio-config-backup';
  static const int bundleVersion = 1;
  static const String encryptionNote =
      '未加密：当前 Dart 依赖只有哈希（crypto），没有可用的对称加密与密钥存储；'
      '本包只带 SHA-256 校验和防损坏/篡改，请勿把备份文件发给不可信的人。';

  static String _checksum(Map<String, dynamic> payload) =>
      sha256.convert(utf8.encode(jsonEncode(payload))).toString();

  static Future<Map<String, dynamic>> buildBundle() async {
    final identity = await AssistantIdentityStore.load();
    final appAccess = await AppAccessStore.load();
    final hotConfig = await AperioHotConfigStore.load();
    final payload = <String, dynamic>{
      'assistantIdentity': identity.toJson(),
      'appAccess': appAccess.toJson(),
      'hotConfig': hotConfig.toJson(),
      'memoryEntries': hotConfig.memoryEntries,
    };
    return <String, dynamic>{
      'format': format,
      'bundleVersion': bundleVersion,
      'configVersion': AperioHotConfigStore.currentConfigVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'encrypted': false,
      'encryptionNote': encryptionNote,
      'payload': payload,
      'checksumSha256': _checksum(payload),
    };
  }

  static Future<String> exportJson() async =>
      const JsonEncoder.withIndent('  ').convert(await buildBundle());

  /// Verifies and applies a bundle. Returns the pre-import backup
  /// path. Throws [FormatException] with a user-readable message on
  /// any verification failure; nothing is applied in that case.
  static Future<String> importJson(String text) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw const FormatException('文件不是有效的 JSON，未导入。');
    }
    if (decoded is! Map<String, dynamic> || decoded['format'] != format) {
      throw const FormatException('不是 Aperio 配置备份包，未导入。');
    }
    final version = (decoded['bundleVersion'] as num? ?? 0).toInt();
    if (version > bundleVersion) {
      throw FormatException('备份包版本 $version 比当前应用支持的 $bundleVersion 新，请先升级应用，未导入。');
    }
    final payload = decoded['payload'];
    if (payload is! Map<String, dynamic>) {
      throw const FormatException('备份包缺少内容，未导入。');
    }
    final expected = (decoded['checksumSha256'] as String? ?? '').trim();
    if (expected.isEmpty || expected != _checksum(payload)) {
      throw const FormatException('校验和不匹配，文件可能已损坏或被改动，未导入。');
    }

    // Anti-loss: snapshot current config before touching anything.
    final docs = await getApplicationDocumentsDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final preImport = File(
      '${docs.path}/aperio_backup_before_import_$stamp.json',
    );
    await preImport.writeAsString(await exportJson(), flush: true);

    final identity = payload['assistantIdentity'];
    if (identity is Map<String, dynamic>) {
      await AssistantIdentityStore.save(AssistantIdentity.fromJson(identity));
    }
    final appAccess = payload['appAccess'];
    if (appAccess is Map<String, dynamic>) {
      await AppAccessStore.save(AppAccessConfig.fromJson(appAccess));
    }
    final hotConfig = payload['hotConfig'];
    if (hotConfig is Map<String, dynamic>) {
      final merged = AperioHotConfigStore._merge(
        AperioHotConfigStore.builtin(),
        hotConfig,
        'documents',
      );
      await AperioHotConfigStore.save(merged);
    }
    return preImport.path;
  }
}

/// Settings panel: export/import the bundle, open the shortcut
/// skill-template editor, and show where the hot config lives.
class AperioHotConfigPanel extends StatefulWidget {
  const AperioHotConfigPanel({super.key});

  @override
  State<AperioHotConfigPanel> createState() => _AperioHotConfigPanelState();
}

class _AperioHotConfigPanelState extends State<AperioHotConfigPanel> {
  String _source = 'builtin';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final config = await AperioHotConfigStore.load(force: true);
    if (!mounted) return;
    setState(() => _source = config.source);
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final jsonText = await AperioConfigBackup.exportJson();
      final saved = await FileSaveService.saveBytes(
        bytes: Uint8List.fromList(utf8.encode(jsonText)),
        name:
            'aperio-config-backup-${DateTime.now().millisecondsSinceEpoch}.json',
        mimeType: 'application/json',
        acceptedTypeGroups: const <XTypeGroup>[
          XTypeGroup(label: 'Aperio config backup', extensions: <String>['json']),
        ],
      );
      _snack(saved == null ? '已取消导出' : '配置备份包已导出（未加密，带校验和）');
    } catch (_) {
      _snack('导出失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_busy) return;
    final file = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[
        XTypeGroup(label: 'Aperio config backup', extensions: <String>['json']),
      ],
    );
    if (file == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('导入配置备份包？'),
        content: Text(
          '${file.name}\n\n将覆盖助手身份、应用接入开关与热更新配置。'
          '导入前会自动把当前配置备份到应用文档目录，可回滚。\n\n'
          '${AperioConfigBackup.encryptionNote}',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final preImportPath = await AperioConfigBackup.importJson(
        await file.readAsString(),
      );
      await _reload();
      _snack('导入完成；导入前备份在 $preImportPath');
    } on FormatException catch (error) {
      _snack(error.message);
    } catch (_) {
      _snack('导入失败，当前配置未被修改');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sourceLabel = switch (_source) {
      'documents' => '应用文档目录的 ${AperioHotConfigStore.fileName}',
      'support' => '支持目录镜像的 ${AperioHotConfigStore.fileName}',
      _ => '内置默认（把 ${AperioHotConfigStore.fileName} 放进应用文档目录即可热更新）',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '深链模板 / 快捷技能 / 路径优先级来自：$sourceLabel。改文件或用下方编辑入口，'
          '不用重新编译。',
          style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: <Widget>[
            OutlinedButton.icon(
              onPressed: _busy ? null : () => unawaited(_export()),
              icon: const Icon(Icons.upload_file_outlined, size: 18),
              label: const Text('导出配置备份包'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => unawaited(_import()),
              icon: const Icon(Icons.download_outlined, size: 18),
              label: const Text('导入配置备份包'),
            ),
            OutlinedButton.icon(
              onPressed: () => unawaited(
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SkillTemplateEditorPage(),
                  ),
                ),
              ),
              icon: const Icon(Icons.bolt_outlined, size: 18),
              label: const Text('快捷技能模板'),
            ),
            TextButton.icon(
              onPressed: () => unawaited(_reload()),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重新加载热配置'),
            ),
          ],
        ),
        Text(
          AperioConfigBackup.encryptionNote,
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// Preset shortcut-skill templates: view, edit, add. Saves go to
/// the hot-config file, so edits apply without a rebuild.
class SkillTemplateEditorPage extends StatefulWidget {
  const SkillTemplateEditorPage({super.key});

  @override
  State<SkillTemplateEditorPage> createState() =>
      _SkillTemplateEditorPageState();
}

class _SkillTemplateEditorPageState extends State<SkillTemplateEditorPage> {
  List<SkillTemplate> _templates = const <SkillTemplate>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final config = await AperioHotConfigStore.load(force: true);
    if (!mounted) return;
    setState(() => _templates = config.skillTemplates);
  }

  Future<void> _persist(List<SkillTemplate> templates) async {
    final config = await AperioHotConfigStore.load();
    await AperioHotConfigStore.save(
      config.copyWith(skillTemplates: templates),
    );
    if (!mounted) return;
    setState(() => _templates = templates);
  }

  Future<void> _edit(SkillTemplate? existing) async {
    final titleController = TextEditingController(text: existing?.title ?? '');
    final promptController = TextEditingController(
      text: existing?.prompt ?? '',
    );
    final linkController = TextEditingController(
      text: existing?.deepLinkTemplate ?? '',
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(existing == null ? '新增快捷技能' : '编辑快捷技能'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: titleController,
                decoration: const InputDecoration(labelText: '名称'),
              ),
              TextField(
                controller: promptController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: '指令模板（{query} 为输入）',
                ),
              ),
              TextField(
                controller: linkController,
                decoration: const InputDecoration(labelText: '深链模板（可空）'),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (saved != true) return;
    final title = titleController.text.trim();
    if (title.isEmpty) return;
    final template = SkillTemplate(
      id:
          existing?.id ??
          'custom_${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      prompt: promptController.text.trim(),
      deepLinkTemplate: linkController.text.trim(),
    );
    final next = <SkillTemplate>[
      for (final item in _templates)
        if (item.id != template.id) item,
      template,
    ];
    await _persist(next);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('快捷技能模板')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => unawaited(_edit(null)),
        child: const Icon(Icons.add_rounded),
      ),
      body: ListView.builder(
        itemCount: _templates.length,
        itemBuilder: (context, index) {
          final template = _templates[index];
          return ListTile(
            leading: const Icon(Icons.bolt_outlined),
            title: Text(template.title),
            subtitle: Text(
              template.deepLinkTemplate.isEmpty
                  ? template.prompt
                  : '${template.prompt}\n${template.deepLinkTemplate}',
            ),
            isThreeLine: template.deepLinkTemplate.isNotEmpty,
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => unawaited(_edit(template)),
          );
        },
      ),
    );
  }
}
