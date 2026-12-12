// ignore_for_file: file_names
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../settings/assistant_identity/AssistantIdentityStore.dart';
import '../tts/TtsPlaybackController.dart';
import '../voice_input/ChatVoiceInputSession.dart';

/// Lightweight virtual assistant face for voice conversation.
///
/// Pure CustomPainter (no assets, no extra package): a teal-blue orb face
/// whose expression follows listening / thinking / speaking state, so a
/// voice chat feels like talking face to face. Animation only runs while
/// a state is active; idle is a static frame to save power.
class VirtualAvatarOverlay extends StatefulWidget {
  const VirtualAvatarOverlay({
    super.key,
    required this.voiceInput,
    required this.isThinking,
  });

  final ChatVoiceInputSession voiceInput;
  final bool isThinking;

  @override
  State<VirtualAvatarOverlay> createState() => _VirtualAvatarOverlayState();
}

enum _AvatarMood { idle, listening, thinking, speaking, done, error }

/// The virtual assistant face at any size, idle expression. Used by
/// the chat top-bar capsule （本机合成胶囊） so the virtual avatar lives
/// at the top with its progress ring, not only in the big
/// bottom-right circle (default off).
class VirtualAvatarFace extends StatelessWidget {
  const VirtualAvatarFace({
    super.key,
    required this.styleIndex,
    this.size = 22,
  });

  final int styleIndex;
  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _AvatarFacePainter(
        mood: _AvatarMood.idle,
        t: 0,
        level: 0,
        styleIndex: styleIndex,
      ),
    );
  }
}

class _VirtualAvatarOverlayState extends State<VirtualAvatarOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  _AvatarMood get _mood {
    if (widget.voiceInput.phase == ChatVoiceInputPhase.error ||
        TtsPlaybackController.instance.state.phase == TtsPlaybackPhase.error) {
      return _AvatarMood.error;
    }
    if (widget.voiceInput.phase == ChatVoiceInputPhase.listening) {
      return _AvatarMood.listening;
    }
    final tts = TtsPlaybackController.instance.state.phase;
    if (tts == TtsPlaybackPhase.playing) return _AvatarMood.speaking;
    if (widget.isThinking ||
        widget.voiceInput.phase == ChatVoiceInputPhase.thinking ||
        tts == TtsPlaybackPhase.preparing) {
      return _AvatarMood.thinking;
    }
    return _AvatarMood.idle;
  }

  void _syncAnimation() {
    final active = _mood != _AvatarMood.idle;
    if (active && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!active && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void initState() {
    super.initState();
    widget.voiceInput.addListener(_onStateChanged);
    TtsPlaybackController.instance.addListener(_onStateChanged);
    AssistantIdentityStore.current.addListener(_onStateChanged);
    AssistantIdentityStore.voiceToggleHandler = _toggleVoice;
    // ignore: discarded_futures
    AssistantIdentityStore.load();
    _syncAnimation();
  }

  /// Tap the face to start voice input; tap again while listening to stop.
  void _toggleVoice() {
    if (widget.voiceInput.phase == ChatVoiceInputPhase.listening) {
      // ignore: discarded_futures
      widget.voiceInput.stop();
    } else {
      // ignore: discarded_futures
      widget.voiceInput.start();
    }
  }

  @override
  void didUpdateWidget(VirtualAvatarOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.voiceInput != widget.voiceInput) {
      oldWidget.voiceInput.removeListener(_onStateChanged);
      widget.voiceInput.addListener(_onStateChanged);
    }
    _syncAnimation();
  }

  void _onStateChanged() {
    if (!mounted) return;
    setState(_syncAnimation);
  }

  @override
  void dispose() {
    widget.voiceInput.removeListener(_onStateChanged);
    TtsPlaybackController.instance.removeListener(_onStateChanged);
    AssistantIdentityStore.current.removeListener(_onStateChanged);
    if (AssistantIdentityStore.voiceToggleHandler == _toggleVoice) {
      AssistantIdentityStore.voiceToggleHandler = null;
    }
    _controller.dispose();
    super.dispose();
  }

  String get _label => switch (_mood) {
    _AvatarMood.listening => '在听…',
    _AvatarMood.thinking => '想一想…',
    _AvatarMood.speaking => '说话中',
    _AvatarMood.done => '已完成',
    _AvatarMood.error => '出问题了，点我重试',
    _AvatarMood.idle => '',
  };

  @override
  Widget build(BuildContext context) {
    final identity = AssistantIdentityStore.current.value;
    // Big bottom-right circle has its own switch (default off since
    // v2.3.46); message dual avatars stay on showAvatars. Staying
    // mounted while shrunk keeps voiceToggleHandler registered, so
    // tapping the AI message avatar still starts/stops voice input.
    if (!identity.showVirtualAvatar) {
      return const SizedBox.shrink();
    }
    final mood = _mood;
    return GestureDetector(
      onTap: _toggleVoice,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              // Custom image replaces the painted face; the mood ring
              // and label below still show listening/speaking state.
              if (identity.aiAvatarImagePath.isNotEmpty) {
                final active = mood != _AvatarMood.idle;
                return Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: active
                          ? const Color(0xFF5E9CC4)
                          : Colors.transparent,
                      width: 3,
                    ),
                  ),
                  child: ClipOval(
                    child: Image.file(
                      File(identity.aiAvatarImagePath),
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) =>
                          CustomPaint(
                            size: const Size(72, 72),
                            painter: _AvatarFacePainter(
                              mood: mood,
                              t: _controller.value,
                              level: widget.voiceInput.level,
                              styleIndex: identity.aiAvatarStyle,
                            ),
                          ),
                    ),
                  ),
                );
              }
              return CustomPaint(
                size: const Size(72, 72),
                painter: _AvatarFacePainter(
                  mood: mood,
                  t: _controller.value,
                  level: widget.voiceInput.level,
                  styleIndex: identity.aiAvatarStyle,
                ),
              );
            },
          ),
          if (_label.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xCC2E5A7A),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: const Color(0xFFB9D9EE).withValues(alpha: 0.6),
                ),
              ),
              child: Text(
                _label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _AvatarFacePainter extends CustomPainter {
  const _AvatarFacePainter({
    required this.mood,
    required this.t,
    required this.level,
    this.styleIndex = 0,
  });

  final _AvatarMood mood;
  final double t;
  final double level;
  final int styleIndex;

  static final _styles = <List<Color>>[
    for (final pair in assistantAvatarPresetColors)
      <Color>[Color(pair[0]), Color(pair[1])],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final bob = mood == _AvatarMood.idle ? 0.0 : math.sin(t * math.pi) * 2.0;
    final c = center.translate(0, bob);
    final radius = size.width * 0.42;

    // Soft glow while active, same white-core teal halo as the
    // floating light dot so the two feel like one assistant.
    if (mood != _AvatarMood.idle) {
      final glowRadius = radius + 8 + level.clamp(0, 1) * 6;
      canvas.drawCircle(
        c,
        glowRadius,
        Paint()
          ..shader = RadialGradient(
            colors: <Color>[
              const Color(0xFFB9D9EE).withValues(alpha: 0.35),
              const Color(0xFF5E9CC4).withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: c, radius: glowRadius)),
      );
    }

    // 3D-like shading: soft shadow + radial highlight (no assets).
    canvas.drawOval(
      Rect.fromCenter(
        center: c.translate(0, radius * 0.92),
        width: radius * 1.5,
        height: radius * 0.32,
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.18),
    );
    final face = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: _styles[styleIndex.clamp(0, _styles.length - 1)],
      ).createShader(Rect.fromCircle(center: c, radius: radius));
    canvas.drawCircle(c, radius, face);
    canvas.drawCircle(
      c.translate(-radius * 0.34, -radius * 0.38),
      radius * 0.34,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            Colors.white.withValues(alpha: 0.55),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(
          Rect.fromCircle(
            center: c.translate(-radius * 0.34, -radius * 0.38),
            radius: radius * 0.34,
          ),
        ),
    );
    if (mood == _AvatarMood.error) {
      canvas.drawCircle(
        c,
        radius + 3,
        Paint()
          ..color = const Color(0xFFF59E0B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }

    final white = Paint()..color = Colors.white;
    final eyeY = c.dy - radius * 0.18;
    final eyeDx = radius * 0.36;
    // Eyes: thinking looks up, listening wide, idle/speaking normal.
    final eyeR = mood == _AvatarMood.listening ? radius * 0.13 : radius * 0.11;
    final lookUp = mood == _AvatarMood.thinking ? -radius * 0.08 : 0.0;
    canvas.drawCircle(Offset(c.dx - eyeDx, eyeY + lookUp), eyeR, white);
    canvas.drawCircle(Offset(c.dx + eyeDx, eyeY + lookUp), eyeR, white);

    // Mouth: speaking opens/closes, listening small o, thinking flat,
    // idle a gentle smile.
    final mouthPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final mouthY = c.dy + radius * 0.34;
    switch (mood) {
      case _AvatarMood.speaking:
        final open = 2.0 + (math.sin(t * math.pi * 4).abs()) * radius * 0.16;
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(c.dx, mouthY),
            width: radius * 0.42,
            height: open * 2,
          ),
          Paint()..color = Colors.white,
        );
      case _AvatarMood.listening:
        canvas.drawCircle(Offset(c.dx, mouthY), radius * 0.1, white);
      case _AvatarMood.thinking:
        canvas.drawLine(
          Offset(c.dx - radius * 0.22, mouthY),
          Offset(c.dx + radius * 0.22, mouthY),
          mouthPaint,
        );
      case _AvatarMood.done:
      case _AvatarMood.error:
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(c.dx, mouthY - radius * 0.12),
            width: radius * 0.72,
            height: radius * 0.5,
          ),
          mood == _AvatarMood.done ? 0.15 * math.pi : 1.15 * math.pi,
          0.7 * math.pi,
          false,
          mouthPaint,
        );
      case _AvatarMood.idle:
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(c.dx, mouthY - radius * 0.12),
            width: radius * 0.72,
            height: radius * 0.5,
          ),
          0.15 * math.pi,
          0.7 * math.pi,
          false,
          mouthPaint,
        );
    }
  }

  @override
  bool shouldRepaint(_AvatarFacePainter old) =>
      old.mood != mood ||
      old.t != t ||
      old.level != level ||
      old.styleIndex != styleIndex;
}
