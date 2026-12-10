// ignore_for_file: file_names

/// Dart -> native contract for the floating voice/result mini-window.
///
/// The floating window itself is rendered natively (Android overlay);
/// Dart only pushes phase/text/level through `updateVoiceOverlay` and
/// `showResultOverlay` on the `app.operit/assistant` channel. This
/// contract rides along with those pushes so the native side can lay
/// the window out without another Dart release:
///
/// - one-tap 回主界面 (`home`) and 看详情 (`detail`) entries are always
///   present; tapping them calls back into Dart as `overlayHome` /
///   `overlayDetail` (handled in AIChatScreen), and the native side
///   brings the main app forward (detail = main app on this chat).
/// - the voice button is a large bottom thumb-zone button
///   (`voiceButton`), tapping it calls back as `overlayVoiceStart`.
/// - the result card stays within the bottom half of the screen
///   (`resultCard.maxHeightFraction` = 0.5), scrolls internally, and
///   reserves bottom inset so it never covers the voice/home/detail
///   buttons underneath it.
///
/// Older native builds ignore the extra keys, so this is safe to ship
/// before the native layout consumes them.
class OverlayUxContract {
  OverlayUxContract._();

  static const int uxVersion = 1;

  /// Callback method names the native window sends back to Dart.
  static const String homeCallback = 'overlayHome';
  static const String detailCallback = 'overlayDetail';
  static const String voiceCallback = 'overlayVoiceStart';

  static Map<String, Object> _base() => <String, Object>{
    'uxVersion': uxVersion,
    'actions': <String>['home', 'detail', 'voice', 'close'],
    'actionLabels': <String, String>{
      'home': '回主界面',
      'detail': '看详情',
      'voice': '说话',
      'close': '关闭',
    },
    'actionCallbacks': <String, String>{
      'home': homeCallback,
      'detail': detailCallback,
      'voice': voiceCallback,
    },
    // Bottom large button inside the thumb arc: full-width-ish, at
    // least 72dp tall, anchored above the system gesture area.
    'voiceButton': <String, Object>{
      'placement': 'bottom',
      'thumbZone': true,
      'minHeightDp': 72,
      'minWidthFraction': 0.72,
      'bottomMarginDp': 20,
    },
    // Result card: bottom half-screen at most, internally scrollable,
    // with reserved inset for the button row so key buttons stay
    // visible and tappable while the card is up.
    'resultCard': <String, Object>{
      'anchor': 'bottom',
      'maxHeightFraction': 0.5,
      'scrollable': true,
      'reserveBottomButtonInsetDp': 96,
      'avoidCoveringPrimaryButtons': true,
    },
    // High-risk confirm buttons in the mini-window are manual-tap
    // only; voice must never confirm them (see
    // HighRiskConfirmationGate).
    'confirmButtonsManualTapOnly': true,
  };

  /// Extra args merged into every `updateVoiceOverlay` push.
  static Map<String, Object> voiceOverlayArgs({required String phase}) {
    final args = _base();
    // While listening/thinking the card is compact; the half-screen
    // budget applies to the readable done/error/speaking result.
    if (phase == 'listening' || phase == 'thinking') {
      args['resultCard'] = <String, Object>{
        'anchor': 'bottom',
        'maxHeightFraction': 0.34,
        'scrollable': true,
        'reserveBottomButtonInsetDp': 96,
        'avoidCoveringPrimaryButtons': true,
      };
    }
    return args;
  }

  /// Extra args merged into `showResultOverlay` (typed-task result).
  static Map<String, Object> resultOverlayArgs() => _base();
}
