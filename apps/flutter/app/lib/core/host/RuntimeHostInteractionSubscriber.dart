// ignore_for_file: file_names

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../bridge/PlatformCoreProxy.dart';
import '../bridge/ProxyCoreRuntimeBridge.dart';
import '../browser/BrowserAutomationBridge.dart';
import '../browser/BrowserAutomationModels.dart';
import '../link/CoreLinkProtocol.dart';
import '../logging/ClientLogger.dart';
import '../proxy/generated/CoreProxyClients.g.dart';
import '../proxy/generated/CoreProxyModels.g.dart';
import '../web_visit/WebVisitBridge.dart';
import '../web_visit/WebVisitModels.dart';
import 'AppToastController.dart';
import 'RuntimeHostInteractionDelivery.dart';
import 'RuntimeFloatingWindowController.dart';
import 'ComposeDslFilePickerService.dart';
import 'ComposeDslFileSaveService.dart';
import 'ComposeWebViewControllerBridge.dart';
import 'browser/RuntimeBrowserSessionRegistry.dart';

class _BrowserInteractHostTiming {
  const _BrowserInteractHostTiming({
    required this.sessionId,
    required this.acceptElapsedUs,
    required this.handleElapsedUs,
  });

  final String? sessionId;
  final int acceptElapsedUs;
  final int handleElapsedUs;
}

class _BrowserInteractHostStats {
  final Stopwatch windowStopwatch = Stopwatch()..start();
  int count = 0;
  int errorCount = 0;
  int totalAcceptElapsedUs = 0;
  int totalHandleElapsedUs = 0;
  int totalRespondElapsedUs = 0;
  int totalRoundTripElapsedUs = 0;
  int maxAcceptElapsedUs = 0;
  int maxHandleElapsedUs = 0;
  int maxRespondElapsedUs = 0;
  int maxRoundTripElapsedUs = 0;
  String? slowestSessionId;
}

class RuntimeHostInteractionSubscriber {
  RuntimeHostInteractionSubscriber._();

  static const MethodChannel _channel = MethodChannel('operit/runtime');
  static const String _browserInputLogTag = 'RuntimeBrowserInput';
  static const int _browserInteractHostSummaryIntervalMs = 500;
  // Layered foreground-location failure counts, kept across chat rounds
  // for the life of the process (native Android counts persist on disk).
  static final Map<String, int> _locationFailureCounts = <String, int>{};
  static int _locationConsecutiveFailures = 0;

  static StateError _locationFailure(String code, String zh, String advice) {
    final count = (_locationFailureCounts[code] ?? 0) + 1;
    _locationFailureCounts[code] = count;
    _locationConsecutiveFailures += 1;
    return StateError(
      '[$code] $zh。这是该类第$count次、连续失败第$_locationConsecutiveFailures次'
      '（跨轮次累计）。$advice。不要换工具对同一目标反复重试。'
      '累计计数=$_locationFailureCounts',
    );
  }
  static const GeneratedCoreProxyClients _clients = GeneratedCoreProxyClients(
    ProxyCoreRuntimeBridge(coreProxy: platformCoreProxy),
  );
  static final _delivery = RuntimeHostInteractionDelivery(
    dispatch: _dispatch,
    respond: _respondOwnerHostInteraction,
    errorResponse: _errorResponse,
    onDispatchError: _reportDispatchError,
  );
  static const List<RuntimeHostInteractionKind> _ownerKinds =
      <RuntimeHostInteractionKind>[
        RuntimeHostInteractionKind.browserAutomation,
        RuntimeHostInteractionKind.browserSession,
        RuntimeHostInteractionKind.webVisit,
        RuntimeHostInteractionKind.composeWebViewController,
        RuntimeHostInteractionKind.composeFilePicker,
        RuntimeHostInteractionKind.composeFileSave,
        RuntimeHostInteractionKind.systemCaptureScreenshot,
        RuntimeHostInteractionKind.systemLanguageCode,
        RuntimeHostInteractionKind.systemRecognizeText,
        RuntimeHostInteractionKind.systemOperation,
        RuntimeHostInteractionKind.systemVideoRead,
        RuntimeHostInteractionKind.fileOpen,
        RuntimeHostInteractionKind.fileShare,
        RuntimeHostInteractionKind.audioPlay,
        RuntimeHostInteractionKind.musicPlayback,
        RuntimeHostInteractionKind.bluetooth,
        RuntimeHostInteractionKind.ttsSynthesis,
        RuntimeHostInteractionKind.ttsPlayback,
        RuntimeHostInteractionKind.localInference,
      ];

  static StreamSubscription<RuntimeHostInteractionRequest>? _subscription;
  static Timer? _reconnectTimer;
  static bool _uninstalled = false;
  static int _ttsPlaybackOwnerSequence = 0;
  static final Map<String, _BrowserInteractHostTiming>
  _browserInteractHostTimings = <String, _BrowserInteractHostTiming>{};
  static _BrowserInteractHostStats _browserInteractHostStats =
      _BrowserInteractHostStats();

  /// Returns whether the owner host interaction stream is currently subscribed.
  static bool get isInstalled => _subscription != null;

  /// Installs the owner host interaction stream listener.
  static void install() {
    _uninstalled = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    if (_subscription != null) {
      return;
    }
    try {
      final pending = _delivery.pending;
      final resumingRequestIds = pending
          .map((request) => request.requestId)
          .toSet();
      late final StreamSubscription<RuntimeHostInteractionRequest> subscription;
      subscription = _clients.servicesRuntimeHostInteractionService
          .ownerHostInteractionEvents(kinds: _ownerKinds)
          .listen(
            (event) {
              // A replay may already be queued when the resumed response is accepted.
              if (resumingRequestIds.contains(event.requestId)) return;
              unawaited(_handleEvent(event, subscription));
            },
            onError: (Object error, StackTrace stackTrace) {
              if (!identical(_subscription, subscription)) return;
              _releaseSubscription(subscription);
              FlutterError.reportError(
                FlutterErrorDetails(
                  exception: error,
                  stack: stackTrace,
                  library: 'runtime host interaction subscriber',
                  context: ErrorDescription(
                    'listening owner host interaction stream',
                  ),
                ),
              );
              _scheduleReconnect();
            },
            onDone: () {
              if (!identical(_subscription, subscription)) return;
              _releaseSubscription(subscription);
              ClientLogger.v(
                'owner host interaction stream closed',
                tag: 'RuntimeHostInteraction',
                verboseLevel: VerboseLevel.level4,
              );
              _scheduleReconnect();
            },
            cancelOnError: true,
          );
      _subscription = subscription;
      for (final request in pending) {
        unawaited(_handleEvent(request, subscription));
      }
    } catch (error, stackTrace) {
      // A synchronous failure while re-subscribing must not break the
      // reconnect chain, or pending interactions would wait for their full
      // timeout with no consumer.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'runtime host interaction subscriber',
          context: ErrorDescription('installing owner host interaction stream'),
        ),
      );
      _scheduleReconnect();
    }
  }

  /// Schedules a reconnect if the host subscriber was not deliberately uninstalled.
  static void _scheduleReconnect() {
    if (_uninstalled) {
      return;
    }
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(milliseconds: 500), () {
      _reconnectTimer = null;
      if (!_uninstalled && _subscription == null) {
        install();
      }
    });
  }

  /// Stops the owner host interaction stream listener.
  static Future<void> uninstall() async {
    _uninstalled = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final subscription = _subscription;
    _subscription = null;
    _delivery.clear();
    RuntimeFloatingWindowController.cancelRecording();
    await subscription?.cancel();
  }

  /// Completes outstanding owner requests on their original Core before dispatch changes identities.
  static Future<void> retireIdentity() async {
    final pending = _delivery.pending;
    await uninstall();
    for (final request in pending) {
      try {
        await _respondOwnerHostInteraction(
          request.requestId,
          _errorResponse(
            StateError('Owner identity changed before the operation completed'),
          ),
        );
      } catch (error) {
        // A completed or expired broker request needs no second cancellation response.
        if (!RuntimeHostInteractionDelivery.isCoreRejection(error)) rethrow;
      }
    }
  }

  /// Clears the active subscription when the matching stream terminates.
  static void _releaseSubscription(
    StreamSubscription<RuntimeHostInteractionRequest> subscription,
  ) {
    if (identical(_subscription, subscription)) {
      _subscription = null;
    }
  }

  /// Reconnects the owner stream after a completion loses its transport connection.
  static void _reconnectAfterDeliveryFailure() {
    if (_uninstalled) return;
    final subscription = _subscription;
    _subscription = null;
    unawaited(subscription?.cancel());
    _scheduleReconnect();
  }

  /// True for ordinary tool/operation failures: the operation ran and
  /// failed in an expected way (no GPS signal, app has no launchable
  /// entry, permission denied, bad tool parameters, timeout). These
  /// already return to Core/model as the structured error response, so
  /// they must not also be reported as Flutter framework crashes --
  /// that turned 3 tool failures into "FlutterFramework x42" in the
  /// exported error log. Genuine programming/protocol errors (type
  /// errors, missing payloads, missing plugins) still report as
  /// crashes below so real bugs stay visible.
  static bool _isExpectedToolFailure(
    Object error,
    RuntimeHostInteractionRequest request,
  ) {
    if (error is PlatformException ||
        error is FormatException ||
        error is TimeoutException) {
      return true;
    }
    // System operations are plain tools (start_app, location,
    // floating_window, clipboard, ...): their argument/state/
    // unsupported failures are tool results, not crashes. Programming
    // errors (type errors, missing plugins, assertions) are not
    // ArgumentError/StateError/UnsupportedError, so they still report.
    if (request.kind == RuntimeHostInteractionKind.systemOperation &&
        (error is ArgumentError ||
            error is StateError ||
            error is UnsupportedError)) {
      return true;
    }
    // Foreground-location failures are crafted StateErrors whose
    // message starts with a [LOC_*] code (see _locationFailure).
    if (error is StateError && error.message.startsWith('[LOC_')) {
      return true;
    }
    // geolocator's service/permission exceptions, matched by name to
    // avoid depending on which of its types the barrel file exports.
    final type = error.runtimeType.toString();
    return type == 'LocationServiceDisabledException' ||
        type == 'PermissionDeniedException';
  }

  /// Reports native execution failures while their structured response returns to Core.
  static void _reportDispatchError(
    Object error,
    StackTrace stackTrace,
    RuntimeHostInteractionRequest request,
  ) {
    if (_isExpectedToolFailure(error, request)) {
      // One warning line for diagnosis; the failure itself reaches
      // the model through the error response, not the crash log.
      ClientLogger.w(
        'owner host interaction tool failure: '
        '${error.toString().replaceAll('\n', ' ')}',
        tag: 'RuntimeHostInteraction',
      );
      return;
    }
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'runtime host interaction subscriber',
        context: ErrorDescription('executing owner host interaction'),
      ),
    );
  }

  /// Delivers the original operation result through the current owner connection.
  static Future<void> _handleEvent(
    RuntimeHostInteractionRequest request,
    StreamSubscription<RuntimeHostInteractionRequest> subscription,
  ) async {
    if (!identical(_subscription, subscription)) return;
    final eventStopwatch = Stopwatch()..start();
    try {
      final respondElapsed = await _delivery.deliver(request);
      if (respondElapsed == null) return;
      _recordBrowserInteractHostResponseTiming(
        request.requestId,
        respondElapsedUs: respondElapsed.inMicroseconds,
        roundTripElapsedUs: eventStopwatch.elapsedMicroseconds,
        failed: false,
      );
    } catch (error, stackTrace) {
      _recordBrowserInteractHostResponseTiming(
        request.requestId,
        respondElapsedUs: 0,
        roundTripElapsedUs: eventStopwatch.elapsedMicroseconds,
        failed: true,
      );
      if (!RuntimeHostInteractionDelivery.isCoreRejection(error) &&
          identical(_subscription, subscription)) {
        _reconnectAfterDeliveryFailure();
      }
      if (error is CoreLinkError &&
          error.message ==
              'host interaction request not found: ${request.requestId}') {
        ClientLogger.w(
          'Host interaction expired or was cancelled by Core: ${request.requestId}',
          tag: 'RuntimeHostInteraction',
        );
      } else {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'runtime host interaction subscriber',
            context: ErrorDescription('responding owner host interaction'),
          ),
        );
      }
    }
  }

  /// Sends a response only after the native operation has completed.
  static Future<void> _respondOwnerHostInteraction(
    String requestId,
    RuntimeHostInteractionResponse response,
  ) => _clients.servicesRuntimeHostInteractionService
      .respondOwnerHostInteraction(requestId: requestId, response: response);

  /// Builds a typed error response for one failed owner interaction.
  static RuntimeHostInteractionResponse _errorResponse(Object error) {
    return _response(error: error.toString());
  }

  /// Dispatches one owner host interaction request by kind.
  static Future<RuntimeHostInteractionResponse> _dispatch(
    RuntimeHostInteractionRequest request,
  ) {
    return switch (request.kind) {
      RuntimeHostInteractionKind.browserAutomation => _handleBrowserAutomation(
        _requirePayload(request.browserAutomation, request.kind),
      ),
      RuntimeHostInteractionKind.browserSession => _handleBrowserSession(
        _requirePayload(request.browserSession, request.kind),
        request.requestId,
      ),
      RuntimeHostInteractionKind.webVisit => _handleWebVisit(
        _requirePayload(request.webVisit, request.kind),
      ),
      RuntimeHostInteractionKind.composeWebViewController =>
        _handleComposeWebViewController(
          _requirePayload(request.composeWebViewController, request.kind),
        ),
      RuntimeHostInteractionKind.composeFilePicker => _handleComposeFilePicker(
        _requirePayload(request.composeFilePicker, request.kind),
      ),
      RuntimeHostInteractionKind.composeFileSave => _handleComposeFileSave(
        _requirePayload(request.composeFileSave, request.kind),
      ),
      RuntimeHostInteractionKind.systemCaptureScreenshot =>
        _handleSystemCaptureScreenshot(),
      RuntimeHostInteractionKind.systemLanguageCode =>
        _handleSystemLanguageCode(),
      RuntimeHostInteractionKind.systemRecognizeText =>
        _handleSystemRecognizeText(
          _requirePayload(request.systemRecognizeText, request.kind),
        ),
      RuntimeHostInteractionKind.systemOperation => _handleSystemOperation(
        _requirePayload(request.systemOperation, request.kind),
      ),
      RuntimeHostInteractionKind.systemVideoRead => _handleSystemVideoRead(
        _requirePayload(request.systemVideoRead, request.kind),
      ),
      RuntimeHostInteractionKind.fileOpen => _handleFileOpen(
        _requirePayload(request.fileOpen, request.kind),
      ),
      RuntimeHostInteractionKind.fileShare => _handleFileShare(
        _requirePayload(request.fileShare, request.kind),
      ),
      RuntimeHostInteractionKind.audioPlay => _handleAudioPlay(
        _requirePayload(request.audioPlay, request.kind),
      ),
      RuntimeHostInteractionKind.musicPlayback => _handleMusicPlayback(
        _requirePayload(request.musicPlayback, request.kind),
      ),
      RuntimeHostInteractionKind.bluetooth => _handleBluetooth(
        _requirePayload(request.bluetooth, request.kind),
      ),
      RuntimeHostInteractionKind.ttsSynthesis => _handleTtsSynthesis(
        _requirePayload(request.ttsSynthesis, request.kind),
      ),
      RuntimeHostInteractionKind.ttsPlayback => _handleTtsPlayback(
        _requirePayload(request.ttsPlayback, request.kind),
      ),
      RuntimeHostInteractionKind.localInference => _handleLocalInference(
        _requirePayload(request.localInference, request.kind),
      ),
      RuntimeHostInteractionKind.appNotification => throw StateError(
        'application notification is handled by the app notification service',
      ),
    };
  }

  /// Handles one browser automation owner request.
  static Future<RuntimeHostInteractionResponse> _handleBrowserAutomation(
    RuntimeHostInteractionBrowserAutomationPayload payload,
  ) async {
    final request = BrowserAutomationRequest.fromHostPayload(payload);
    try {
      final response = await BrowserAutomationBridge.handle(request);
      return _response(
        browserAutomation: RuntimeHostInteractionBrowserAutomationResponse(
          requestId: response.requestId,
          success: response.success,
          result: response.result,
          error: response.error,
        ),
      );
    } catch (error) {
      return _response(
        browserAutomation: RuntimeHostInteractionBrowserAutomationResponse(
          requestId: request.requestId,
          success: false,
          result: '',
          error: error.toString(),
        ),
      );
    }
  }

  /// Handles one browser session owner request.
  static Future<RuntimeHostInteractionResponse> _handleBrowserSession(
    RuntimeHostInteractionBrowserSessionPayload payload,
    String requestId,
  ) async {
    final handleStopwatch = Stopwatch()..start();
    final command = RuntimeBrowserCommand.fromJson(
      jsonDecode(payload.commandJson) as Map<String, Object?>,
    );
    final RuntimeBrowserCommandResult result;
    if (command.action == 'interact') {
      final acceptStopwatch = Stopwatch()..start();
      result = RuntimeBrowserSessionRegistry.instance
          .acceptRuntimeBrowserInteraction(command);
      acceptStopwatch.stop();
      final response = _response(
        browserSession: RuntimeHostInteractionBrowserSessionResponse(
          resultJson: jsonEncode(result.toJson()),
        ),
      );
      handleStopwatch.stop();
      _browserInteractHostTimings[requestId] = _BrowserInteractHostTiming(
        sessionId: result.session?.sessionId,
        acceptElapsedUs: acceptStopwatch.elapsedMicroseconds,
        handleElapsedUs: handleStopwatch.elapsedMicroseconds,
      );
      return response;
    }
    result = await RuntimeBrowserSessionRegistry.instance
        .handleRuntimeBrowserCommand(command);
    return _response(
      browserSession: RuntimeHostInteractionBrowserSessionResponse(
        resultJson: jsonEncode(result.toJson()),
      ),
    );
  }

  /// Records one browser interaction host response timing.
  static void _recordBrowserInteractHostResponseTiming(
    String requestId, {
    required int respondElapsedUs,
    required int roundTripElapsedUs,
    required bool failed,
  }) {
    final timing = _browserInteractHostTimings.remove(requestId);
    if (timing == null) {
      return;
    }
    final stats = _browserInteractHostStats;
    stats.count += 1;
    if (failed) {
      stats.errorCount += 1;
    }
    stats.totalAcceptElapsedUs += timing.acceptElapsedUs;
    stats.totalHandleElapsedUs += timing.handleElapsedUs;
    stats.totalRespondElapsedUs += respondElapsedUs;
    stats.totalRoundTripElapsedUs += roundTripElapsedUs;
    if (timing.acceptElapsedUs > stats.maxAcceptElapsedUs) {
      stats.maxAcceptElapsedUs = timing.acceptElapsedUs;
    }
    if (timing.handleElapsedUs > stats.maxHandleElapsedUs) {
      stats.maxHandleElapsedUs = timing.handleElapsedUs;
    }
    if (respondElapsedUs > stats.maxRespondElapsedUs) {
      stats.maxRespondElapsedUs = respondElapsedUs;
    }
    if (roundTripElapsedUs > stats.maxRoundTripElapsedUs) {
      stats.maxRoundTripElapsedUs = roundTripElapsedUs;
      stats.slowestSessionId = timing.sessionId;
    }
    if (stats.windowStopwatch.elapsedMilliseconds >=
        _browserInteractHostSummaryIntervalMs) {
      _logBrowserInteractHostSummary(stats);
      _browserInteractHostStats = _BrowserInteractHostStats();
    }
  }

  /// Logs one compact browser interaction host timing summary.
  static void _logBrowserInteractHostSummary(_BrowserInteractHostStats stats) {
    ClientLogger.v(
      'host summary elapsedMs=${stats.windowStopwatch.elapsedMilliseconds} '
      'accepted=${stats.count} errors=${stats.errorCount} '
      'avgAcceptUs=${_averageMicroseconds(stats.totalAcceptElapsedUs, stats.count)} '
      'maxAcceptUs=${stats.maxAcceptElapsedUs} '
      'avgHandleUs=${_averageMicroseconds(stats.totalHandleElapsedUs, stats.count)} '
      'maxHandleUs=${stats.maxHandleElapsedUs} '
      'avgRespondUs=${_averageMicroseconds(stats.totalRespondElapsedUs, stats.count)} '
      'maxRespondUs=${stats.maxRespondElapsedUs} '
      'avgRoundTripUs=${_averageMicroseconds(stats.totalRoundTripElapsedUs, stats.count)} '
      'maxRoundTripUs=${stats.maxRoundTripElapsedUs} '
      'slowestSession=${stats.slowestSessionId}',
      tag: _browserInputLogTag,
      verboseLevel: VerboseLevel.level3,
    );
  }

  /// Formats an average duration in microseconds.
  static String _averageMicroseconds(int totalElapsedUs, int count) {
    return (totalElapsedUs / count).toStringAsFixed(1);
  }

  /// Handles one web visit owner request.
  static Future<RuntimeHostInteractionResponse> _handleWebVisit(
    RuntimeHostInteractionWebVisitPayload payload,
  ) async {
    final request = WebVisitRequest.fromHostPayload(payload);
    try {
      final response = await WebVisitBridge.handle(request);
      return _response(webVisit: _webVisitResponse(response));
    } catch (error) {
      return _response(
        webVisit: RuntimeHostInteractionWebVisitResponse(
          requestId: request.requestId,
          success: false,
          result: null,
          error: error.toString(),
        ),
      );
    }
  }

  static Future<RuntimeHostInteractionResponse> _handleComposeWebViewController(
    RuntimeHostInteractionComposeWebViewControllerPayload payload,
  ) async {
    final result = await ComposeWebViewControllerBridge.handle(
      payload.commandJson,
    );
    return _response(
      composeWebViewController:
          RuntimeHostInteractionComposeWebViewControllerResponse(
            result: result,
          ),
    );
  }

  /// Opens one Compose DSL file picker through the platform owner.
  static Future<RuntimeHostInteractionResponse> _handleComposeFilePicker(
    RuntimeHostInteractionComposeFilePickerPayload payload,
  ) async {
    final resultJson = await ComposeDslFilePickerService.open(
      payload.requestJson,
    );
    return _response(
      composeFilePicker: RuntimeHostInteractionComposeFilePickerResponse(
        resultJson: resultJson,
      ),
    );
  }

  /// Saves one Compose DSL export through the platform owner.
  static Future<RuntimeHostInteractionResponse> _handleComposeFileSave(
    RuntimeHostInteractionComposeFileSavePayload payload,
  ) async {
    final resultJson = await ComposeDslFileSaveService.save(
      payload.requestJson,
    );
    return _response(
      composeFileSave: RuntimeHostInteractionComposeFileSaveResponse(
        resultJson: resultJson,
      ),
    );
  }

  static Future<RuntimeHostInteractionResponse>
  _handleSystemCaptureScreenshot() async {
    final rawResponse = await _channel.invokeMethod<Object?>(
      'ownerSystemCaptureScreenshot',
    );
    final response =
        RuntimeHostInteractionSystemCaptureScreenshotResponse.fromJson(
          _requireMethodResponseMap(
            rawResponse,
            'ownerSystemCaptureScreenshot',
          ),
        );
    return _response(systemCaptureScreenshot: response);
  }

  static Future<RuntimeHostInteractionResponse>
  _handleSystemLanguageCode() async {
    final rawResponse = await _channel.invokeMethod<Object?>(
      'ownerSystemLanguageCode',
    );
    final response = RuntimeHostInteractionSystemLanguageCodeResponse.fromJson(
      _requireMethodResponseMap(rawResponse, 'ownerSystemLanguageCode'),
    );
    return _response(systemLanguageCode: response);
  }

  static Future<RuntimeHostInteractionResponse> _handleSystemRecognizeText(
    RuntimeHostInteractionSystemRecognizeTextPayload payload,
  ) async {
    final rawResponse = await _channel.invokeMethod<Object?>(
      'ownerSystemRecognizeText',
      payload.toJson(),
    );
    final response = RuntimeHostInteractionSystemRecognizeTextResponse.fromJson(
      _requireMethodResponseMap(rawResponse, 'ownerSystemRecognizeText'),
    );
    return _response(systemRecognizeText: response);
  }

  /// Transfers native compressed video as bytes through the typed owner boundary.
  static Future<RuntimeHostInteractionResponse> _handleSystemVideoRead(
    RuntimeHostInteractionSystemVideoReadPayload payload,
  ) async {
    final data = await _channel.invokeMethod<Uint8List>(
      'ownerSystemVideoRead',
      <String, Object?>{'sessionId': payload.sessionId},
    );
    if (data == null) throw StateError('Owner returned no binary video output');
    return _response(
      systemVideoRead: RuntimeHostInteractionSystemVideoReadResponse(
        data: data,
      ),
    );
  }

  /// Handles a generic system-operation request through the owner MethodChannel.
  static Future<RuntimeHostInteractionResponse> _handleSystemOperation(
    RuntimeHostInteractionSystemOperationPayload payload,
  ) async {
    if (payload.operation == 'floating_window') {
      final result = await RuntimeFloatingWindowController.command(
        (jsonDecode(payload.paramsJson) as Map).cast<String, Object?>(),
      );
      return _response(
        systemOperation: RuntimeHostInteractionSystemOperationResponse(
          resultJson: jsonEncode(result),
        ),
      );
    }
    if (payload.operation == 'toast') {
      return _handleToastOperation(payload);
    }
    if (payload.operation == 'set_clipboard_text') {
      return _handleClipboardWriteOperation(payload);
    }
    if (payload.operation == 'get_device_location_foreground') {
      return _handleForegroundLocationOperation(payload);
    }
    final Object? rawResponse;
    try {
      rawResponse = await _channel.invokeMethod<Object?>(
        'ownerSystemOperation',
        payload.toJson(),
      );
    } on PlatformException catch (error) {
      throw _friendlySystemOperationError(payload.operation, error);
    }
    final response = RuntimeHostInteractionSystemOperationResponse.fromJson(
      _requireMethodResponseMap(rawResponse, 'ownerSystemOperation'),
    );
    return _response(systemOperation: response);
  }

  /// Rewrites known native system-operation failures into a readable
  /// Chinese tool error for the model; anything else passes through
  /// unchanged. The result still travels as the normal error response.
  static Object _friendlySystemOperationError(
    String operation,
    PlatformException error,
  ) {
    final message = error.message ?? '';
    if (operation == 'start_app') {
      final noEntry = RegExp(
        r'No launchable activity found for ([A-Za-z0-9_.]+)',
      ).firstMatch(message);
      if (noEntry != null) {
        // Keep it a PlatformException so _isExpectedToolFailure
        // classifies it as a normal tool failure, not a crash.
        return PlatformException(
          code: error.code,
          message:
              'start_app 失败：未找到可启动入口（包名 ${noEntry.group(1)}）。'
              '该应用可能未安装、已被停用，或这台机型/渠道版的包名不同'
              '（例如三星版应用包名可能与通用版不一样）。'
              '请先用 list_installed_apps 核对手机上实际的包名再启动，'
              '不要反复重试同一个包名。',
        );
      }
    }
    return error;
  }

  /// Reads one foreground location through the Flutter geolocation plugin.
  static Future<RuntimeHostInteractionResponse>
  _handleForegroundLocationOperation(
    RuntimeHostInteractionSystemOperationPayload payload,
  ) async {
    final decoded = jsonDecode(payload.paramsJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'get_device_location_foreground paramsJson must be an object',
      );
    }
    final timeout = decoded['timeout'];
    final highAccuracy = decoded['highAccuracy'];
    final includeAddress = decoded['includeAddress'];
    if (timeout is! int || timeout <= 0) {
      throw const FormatException(
        'get_device_location_foreground timeout must be a positive integer',
      );
    }
    if (highAccuracy is! bool || includeAddress is! bool) {
      throw const FormatException(
        'get_device_location_foreground parameters have invalid types',
      );
    }

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw _locationFailure('LOC_LOCATION_OFF', '系统定位开关已关闭',
          '请用户打开系统定位开关，或直接打字/语音告诉我位置');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      throw _locationFailure('LOC_PERMISSION_DENIED', '定位权限未授权（权限关）',
          '请用户在系统设置里打开定位权限，或直接打字/语音告诉我位置');
    }
    if (permission == LocationPermission.deniedForever) {
      throw _locationFailure('LOC_PERMISSION_DENIED', '定位权限已被永久拒绝（权限关）',
          '请用户在系统设置里手动打开定位权限，或直接打字/语音告诉我位置');
    }

    final Position position;
    try {
      position = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: highAccuracy
              ? LocationAccuracy.best
              : LocationAccuracy.medium,
          timeLimit: Duration(seconds: timeout),
        ),
      );
    } on TimeoutException {
      throw _locationFailure('LOC_FUSED_TIMEOUT', '融合定位超时（没返回结果）',
          '到室外重试，或直接打字/语音告诉我位置，不要反复重试定位');
    }
    _locationConsecutiveFailures = 0;
    final result = <String, Object?>{
      'latitude': position.latitude,
      'longitude': position.longitude,
      'accuracy': position.accuracy,
      'provider': 'flutter-geolocator',
      'timestamp': position.timestamp.millisecondsSinceEpoch,
      'rawData': jsonEncode(<String, Object?>{
        'altitude': position.altitude,
        'altitudeAccuracy': position.altitudeAccuracy,
        'heading': position.heading,
        'headingAccuracy': position.headingAccuracy,
        'speed': position.speed,
        'speedAccuracy': position.speedAccuracy,
        'isMocked': position.isMocked,
      }),
      'address': '',
      'city': '',
      'province': '',
      'country': '',
    };
    return _response(
      systemOperation: RuntimeHostInteractionSystemOperationResponse(
        resultJson: jsonEncode(result),
      ),
    );
  }

  /// Presents one system-operation toast inside the Flutter application.
  static RuntimeHostInteractionResponse _handleToastOperation(
    RuntimeHostInteractionSystemOperationPayload payload,
  ) {
    final decoded = jsonDecode(payload.paramsJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('toast paramsJson must be an object');
    }
    final message = decoded['message'];
    if (message is! String || message.trim().isEmpty) {
      throw const FormatException('toast message must be a non-empty string');
    }
    AppToastController.instance.show(message);
    return _response(
      systemOperation: RuntimeHostInteractionSystemOperationResponse(
        resultJson: jsonEncode(<String, Object?>{'success': true}),
      ),
    );
  }

  /// Writes system-operation clipboard text inside the Flutter application.
  static Future<RuntimeHostInteractionResponse> _handleClipboardWriteOperation(
    RuntimeHostInteractionSystemOperationPayload payload,
  ) async {
    final decoded = jsonDecode(payload.paramsJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'set_clipboard_text paramsJson must be an object',
      );
    }
    final text = decoded['text'];
    if (text is! String || text.isEmpty) {
      throw const FormatException(
        'set_clipboard_text text must be a non-empty string',
      );
    }
    await Clipboard.setData(ClipboardData(text: text));
    return _response(
      systemOperation: RuntimeHostInteractionSystemOperationResponse(
        resultJson: jsonEncode(<String, Object?>{
          'success': true,
          'text': text,
        }),
      ),
    );
  }

  static Future<RuntimeHostInteractionResponse> _handleAudioPlay(
    RuntimeHostInteractionAudioPlayPayload payload,
  ) async {
    final rawResponse = await _channel.invokeMethod<Object?>(
      'ownerAudioPlay',
      payload.toJson(),
    );
    final response = RuntimeHostInteractionAudioPlayResponse.fromJson(
      _requireMethodResponseMap(rawResponse, 'ownerAudioPlay'),
    );
    return _response(audioPlay: response);
  }

  /// Handles a file-open request through the owner MethodChannel.
  static Future<RuntimeHostInteractionResponse> _handleFileOpen(
    RuntimeHostInteractionFileOpenPayload payload,
  ) async {
    final rawResponse = await _channel.invokeMethod<Object?>(
      'ownerFileOpen',
      payload.toJson(),
    );
    final response = RuntimeHostInteractionFileOperationResponse.fromJson(
      _requireMethodResponseMap(rawResponse, 'ownerFileOpen'),
    );
    return _response(fileOpen: response);
  }

  /// Handles a file-share request through the owner MethodChannel.
  static Future<RuntimeHostInteractionResponse> _handleFileShare(
    RuntimeHostInteractionFileSharePayload payload,
  ) async {
    final rawResponse = await _channel.invokeMethod<Object?>(
      'ownerFileShare',
      payload.toJson(),
    );
    final response = RuntimeHostInteractionFileOperationResponse.fromJson(
      _requireMethodResponseMap(rawResponse, 'ownerFileShare'),
    );
    return _response(fileShare: response);
  }

  static Future<RuntimeHostInteractionResponse> _handleMusicPlayback(
    RuntimeHostInteractionMusicPlaybackPayload payload,
  ) async {
    final rawResponse = await _channel.invokeMethod<Object?>(
      'ownerMusicPlayback',
      payload.toJson(),
    );
    final response = RuntimeHostInteractionMusicPlaybackResponse.fromJson(
      _requireMethodResponseMap(rawResponse, 'ownerMusicPlayback'),
    );
    return _response(musicPlayback: response);
  }

  static Future<RuntimeHostInteractionResponse> _handleBluetooth(
    RuntimeHostInteractionBluetoothPayload payload,
  ) async {
    final rawResponse = await _channel.invokeMethod<Object?>(
      'ownerBluetooth',
      payload.toJson(),
    );
    final response = RuntimeHostInteractionBluetoothResponse.fromJson(
      _requireMethodResponseMap(rawResponse, 'ownerBluetooth'),
    );
    return _response(bluetooth: response);
  }

  static Future<RuntimeHostInteractionResponse> _handleTtsSynthesis(
    RuntimeHostInteractionTtsSynthesisPayload payload,
  ) async {
    final rawResponse = await _channel.invokeMethod<Object?>(
      'ownerTtsSynthesize',
      payload.toJson(),
    );
    final response = RuntimeHostInteractionTtsSynthesisResponse.fromJson(
      _requireMethodResponseMap(rawResponse, 'ownerTtsSynthesize'),
    );
    return _response(ttsSynthesis: response);
  }

  static T _requirePayload<T>(T? payload, RuntimeHostInteractionKind kind) {
    if (payload == null) {
      throw StateError('$kind payload is missing');
    }
    return payload;
  }

  static Map<String, Object?> _requireMethodResponseMap(
    Object? rawResponse,
    String method,
  ) {
    if (rawResponse is! Map<Object?, Object?>) {
      throw StateError('$method response must be a map');
    }
    return rawResponse.map((key, value) {
      if (key is! String) {
        throw StateError('$method response key must be a string: $key');
      }
      return MapEntry(key, value);
    });
  }

  static RuntimeHostInteractionWebVisitResponse _webVisitResponse(
    WebVisitResponse response,
  ) {
    return RuntimeHostInteractionWebVisitResponse(
      requestId: response.requestId,
      success: response.success,
      result: response.result == null
          ? null
          : _webVisitResult(response.result!),
      error: response.error,
    );
  }

  /// Forwards one insertion-ordered TTS command with an owner sequence.
  static Future<RuntimeHostInteractionResponse> _handleTtsPlayback(
    RuntimeHostInteractionTtsPlaybackPayload payload,
  ) async {
    final methodPayload = payload.toJson();
    methodPayload['ownerSequence'] = ++_ttsPlaybackOwnerSequence;
    final rawResponse = await _channel.invokeMethod<Object?>(
      'ownerTtsPlayback',
      methodPayload,
    );
    final response = RuntimeHostInteractionTtsPlaybackResponse.fromJson(
      _requireMethodResponseMap(rawResponse, 'ownerTtsPlayback'),
    );
    return _response(ttsPlayback: response);
  }

  /// Handles one owner-host local inference command.
  static Future<RuntimeHostInteractionResponse> _handleLocalInference(
    RuntimeHostInteractionLocalInferencePayload payload,
  ) async {
    final rawResponse = await _channel.invokeMethod<Object?>(
      'ownerLocalInference',
      payload.toJson(),
    );
    final response = RuntimeHostInteractionLocalInferenceResponse.fromJson(
      _requireMethodResponseMap(rawResponse, 'ownerLocalInference'),
    );
    return _response(localInference: response);
  }

  static RuntimeHostInteractionWebVisitResult _webVisitResult(
    WebVisitResult result,
  ) {
    return RuntimeHostInteractionWebVisitResult(
      url: result.url,
      title: result.title,
      content: result.content,
      metadata: result.metadata.entries
          .map(
            (entry) => RuntimeHostInteractionWebVisitMetadataEntry(
              name: entry.key,
              value: entry.value,
            ),
          )
          .toList(growable: false),
      links: result.links
          .map(
            (link) => RuntimeHostInteractionWebVisitLink(
              url: link.url,
              text: link.text,
            ),
          )
          .toList(growable: false),
      imageLinks: result.imageLinks,
    );
  }

  static RuntimeHostInteractionResponse _response({
    String? error,
    RuntimeHostInteractionBrowserAutomationResponse? browserAutomation,
    RuntimeHostInteractionBrowserSessionResponse? browserSession,
    RuntimeHostInteractionWebVisitResponse? webVisit,
    RuntimeHostInteractionComposeWebViewControllerResponse?
    composeWebViewController,
    RuntimeHostInteractionComposeFilePickerResponse? composeFilePicker,
    RuntimeHostInteractionComposeFileSaveResponse? composeFileSave,
    RuntimeHostInteractionSystemCaptureScreenshotResponse?
    systemCaptureScreenshot,
    RuntimeHostInteractionSystemLanguageCodeResponse? systemLanguageCode,
    RuntimeHostInteractionSystemRecognizeTextResponse? systemRecognizeText,
    RuntimeHostInteractionSystemOperationResponse? systemOperation,
    RuntimeHostInteractionSystemVideoReadResponse? systemVideoRead,
    RuntimeHostInteractionFileOperationResponse? fileOpen,
    RuntimeHostInteractionFileOperationResponse? fileShare,
    RuntimeHostInteractionAudioPlayResponse? audioPlay,
    RuntimeHostInteractionMusicPlaybackResponse? musicPlayback,
    RuntimeHostInteractionBluetoothResponse? bluetooth,
    RuntimeHostInteractionTtsSynthesisResponse? ttsSynthesis,
    RuntimeHostInteractionTtsPlaybackResponse? ttsPlayback,
    RuntimeHostInteractionLocalInferenceResponse? localInference,
  }) {
    return RuntimeHostInteractionResponse(
      error: error,
      browserAutomation: browserAutomation,
      browserSession: browserSession,
      webVisit: webVisit,
      composeWebViewController: composeWebViewController,
      composeFilePicker: composeFilePicker,
      composeFileSave: composeFileSave,
      systemCaptureScreenshot: systemCaptureScreenshot,
      systemLanguageCode: systemLanguageCode,
      systemRecognizeText: systemRecognizeText,
      systemOperation: systemOperation,
      systemVideoRead: systemVideoRead,
      fileOpen: fileOpen,
      fileShare: fileShare,
      audioPlay: audioPlay,
      musicPlayback: musicPlayback,
      bluetooth: bluetooth,
      ttsSynthesis: ttsSynthesis,
      ttsPlayback: ttsPlayback,
      localInference: localInference,
    );
  }
}
