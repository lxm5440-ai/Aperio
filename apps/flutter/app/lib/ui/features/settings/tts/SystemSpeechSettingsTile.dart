// ignore_for_file: file_names

part of 'TtsSettingsPanel.dart';

/// 「系统语音识别」选项：Android 系统 SpeechRecognizer，免下载本地模型、
/// 免 API。移植 ROM 上服务是否存在未知，所以先检测、如实展示，
/// 不可用时明确说明并指回下方本地模型/API 配置。
class _SystemSpeechTile extends StatefulWidget {
  const _SystemSpeechTile();

  @override
  State<_SystemSpeechTile> createState() => _SystemSpeechTileState();
}

class _SystemSpeechTileState extends State<_SystemSpeechTile> {
  final SystemSpeechService _service = SystemSpeechService.instance;

  SystemSpeechDetection? _detection;
  String? _detectError;
  bool _detecting = true;
  bool _testing = false;
  String? _testText;
  StreamSubscription<SystemSpeechEvent>? _testEvents;

  @override
  void initState() {
    super.initState();
    _service.preferredNotifier.addListener(_onPreferredChanged);
    unawaited(_service.isPreferred());
    unawaited(_detect());
  }

  @override
  void dispose() {
    _service.preferredNotifier.removeListener(_onPreferredChanged);
    unawaited(_testEvents?.cancel());
    if (_testing) unawaited(_service.cancel());
    super.dispose();
  }

  void _onPreferredChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _detect() async {
    setState(() {
      _detecting = true;
      _detectError = null;
    });
    try {
      final detection = await _service.detect();
      if (!mounted) return;
      setState(() {
        _detection = detection;
        _detecting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _detectError = error is SystemSpeechException
            ? error.message
            : '检测失败：$error';
        _detecting = false;
      });
    }
  }

  Future<void> _setPreferred(bool preferred) async {
    try {
      await _service.setPreferred(preferred);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('保存选择失败：$error')));
    }
  }

  Future<void> _requestPermission() async {
    try {
      final granted = await _service.requestPermission();
      if (!mounted) return;
      if (!granted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('麦克风权限未授权，系统语音识别用不了')),
        );
      }
      await _detect();
    } on SystemSpeechException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  Future<void> _toggleTest() async {
    if (_testing) {
      await _service.stop();
      return;
    }
    setState(() {
      _testing = true;
      _testText = '正在听，请说话…';
    });
    _testEvents = _service.events.listen((event) {
      if (!mounted) return;
      switch (event) {
        case SystemSpeechPartial(:final text):
          if (text.trim().isNotEmpty) setState(() => _testText = text);
        case SystemSpeechFinal(:final text):
          setState(() {
            _testing = false;
            _testText = text.trim().isEmpty ? '没识别到文字' : '识别结果：$text';
          });
          unawaited(_testEvents?.cancel());
          _testEvents = null;
        case SystemSpeechFailure(:final error):
          setState(() {
            _testing = false;
            _testText = '测试失败：${error.message}';
          });
          unawaited(_testEvents?.cancel());
          _testEvents = null;
        case SystemSpeechReady() || SystemSpeechRms():
          break;
      }
    });
    try {
      await _service.start();
    } on SystemSpeechException catch (error) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testText = '测试失败：${error.message}';
      });
      unawaited(_testEvents?.cancel());
      _testEvents = null;
    }
  }

  String _statusText() {
    if (_detecting) return '正在检测系统识别服务…';
    final error = _detectError;
    if (error != null) return '检测失败：$error。可改用下方本地模型或 API 配置。';
    final detection = _detection;
    if (detection == null) return '尚未检测';
    if (!detection.available) {
      return '${detection.reason ?? '系统语音识别不可用'}。'
          '可改用下方本地模型（需下载）或 API 配置。';
    }
    final service = detection.displayServiceLabel ?? '系统服务';
    final mode = detection.onDeviceAvailable ? '设备端识别（离线）' : '云端服务（需联网）';
    final permission = detection.hasRecordPermission ? '' : ' · 缺麦克风权限';
    return '可用：$service · $mode · ${detection.languageSupportLabel}$permission';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final preferred = _service.preferredNotifier.value;
    final detection = _detection;
    final available = detection?.available ?? false;
    final radius = BorderRadius.circular(12);
    return Material(
      color: preferred
          ? colorScheme.primaryContainer.withValues(alpha: 0.16)
          : colorScheme.surfaceContainerHighest.withValues(alpha: 0.28),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: preferred
              ? colorScheme.primary.withValues(alpha: 0.45)
              : colorScheme.outlineVariant.withValues(alpha: 0.28),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.record_voice_over_outlined,
                  size: 34,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        '系统语音识别',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '免下载模型、免 API，用手机系统自带的识别服务',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (preferred)
                  const SettingsActivePill(label: '当前使用')
                else
                  SettingsSetActiveButton(
                    label: '设为当前',
                    onPressed: available ? () => _setPreferred(true) : null,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _statusText(),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: available
                    ? colorScheme.onSurfaceVariant
                    : colorScheme.error,
              ),
            ),
            if (preferred) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                '识别失败时会自动回退到下方当前选中的本地模型/API 配置；'
                '在下方改选配置会停用系统识别。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (_testText != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                _testText!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurface,
                ),
              ),
            ],
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: <Widget>[
                TextButton.icon(
                  onPressed: _detecting ? null : _detect,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('重新检测'),
                ),
                if (available && !(detection?.hasRecordPermission ?? true))
                  TextButton.icon(
                    onPressed: _requestPermission,
                    icon: const Icon(Icons.mic_outlined, size: 16),
                    label: const Text('授权麦克风'),
                  ),
                if (available && (detection?.hasRecordPermission ?? false))
                  TextButton.icon(
                    onPressed: _toggleTest,
                    icon: Icon(
                      _testing ? Icons.stop_outlined : Icons.mic_outlined,
                      size: 16,
                    ),
                    label: Text(_testing ? '停止测试' : '测试识别'),
                  ),
                if (preferred)
                  TextButton.icon(
                    onPressed: () => _setPreferred(false),
                    icon: const Icon(Icons.close, size: 16),
                    label: const Text('停用系统识别'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
