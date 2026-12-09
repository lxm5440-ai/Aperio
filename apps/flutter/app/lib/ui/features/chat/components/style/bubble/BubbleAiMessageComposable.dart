// ignore_for_file: file_names

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:operit2/core/proxy/generated/CoreProxyModels.g.dart'
    show MessagePartKind;
import 'package:operit2/l10n/generated/app_localizations.dart';
import 'package:operit_ui/operit_ui.dart'
    show
        resolveThemeBubbleMaxWidth,
        themeBubbleAvatarGap,
        themeBubbleAvatarSize;

import '../../../../../common/ChatAvatarImage.dart';
import '../../../../../common/markdown/MarkdownImageRenderer.dart';
import '../../../../../common/markdown/MarkdownNodeGrouper.dart';
import '../../../../../common/markdown/StreamMarkdownRenderer.dart';
import '../../../../../common/markdown/StreamMarkdownRendererState.dart';
import '../../../../../../data/preferences/UserPreferencesManager.dart';
import '../../../../../theme/OperitTheme.dart';
import '../../part/StructuredMessagePartRenderer.dart';
import '../../part/ThinkToolsXmlNodeGrouper.dart';
import '../../part/ToolCallResultMergeRender.dart';
import '../../../viewmodel/ChatViewModel.dart';
import '../../../../settings/assistant_identity/AssistantIdentityStore.dart';
import '../MessageHeaderMetadata.dart';
import 'BubbleSurface.dart';

class BubbleAiMessageComposable extends StatefulWidget {
  const BubbleAiMessageComposable({
    super.key,
    required this.message,
    required this.backgroundColor,
    required this.textColor,
    this.surfaceStyle = ThemeSurfaceStyle.normal,
    this.bubbleImageStyle,
    this.bubbleRoundedCornersEnabled = true,
    this.bubbleContentPaddingLeft = 8,
    this.bubbleContentPaddingRight = 8,
    this.avatarImagePath,
    this.initialThinkingExpanded = false,
    this.allowExpandedThinkingFullHeight = false,
    this.expandThinkToolsGroups = false,
    this.forceShowThinkingProcess = false,
    this.onLinkClick,
    this.isHidden = false,
    this.enableDialogs = true,
    this.onAvatarLongPressMention,
    this.onIdentityTap,
    this.splitMarkdownContent,
  });

  final ChatUiMessage message;
  final Color backgroundColor;
  final Color textColor;
  final ThemeSurfaceStyle surfaceStyle;
  final BubbleImageStyle? bubbleImageStyle;
  final bool bubbleRoundedCornersEnabled;
  final double bubbleContentPaddingLeft;
  final double bubbleContentPaddingRight;
  final String? avatarImagePath;
  final bool initialThinkingExpanded;
  final bool allowExpandedThinkingFullHeight;
  final bool expandThinkToolsGroups;
  final bool forceShowThinkingProcess;
  final void Function(String url)? onLinkClick;
  final bool isHidden;
  final bool enableDialogs;
  final void Function(String roleName)? onAvatarLongPressMention;
  final VoidCallback? onIdentityTap;
  final MarkdownContentSplitter? splitMarkdownContent;

  @override
  State<BubbleAiMessageComposable> createState() =>
      _BubbleAiMessageComposableState();
}

class _BubbleAiMessageComposableState extends State<BubbleAiMessageComposable> {
  static const Duration _touchHoldDuration = Duration(milliseconds: 1500);

  late StreamMarkdownRendererState _rendererState;
  late String _renderIdentity;
  bool _isMessageHovered = false;
  bool _isMessageTouched = false;
  Timer? _touchHoldTimer;

  /// Creates persistent Markdown renderer state for this message widget.
  @override
  void initState() {
    super.initState();
    _renderIdentity = _messageRenderIdentity(widget.message);
    _rendererState = StreamMarkdownRendererState();
  }

  @override
  void dispose() {
    _touchHoldTimer?.cancel();
    super.dispose();
  }

  void _handlePointerEnd() {
    _touchHoldTimer?.cancel();
    _touchHoldTimer = Timer(_touchHoldDuration, () {
      if (!mounted) {
        return;
      }
      setState(() {
        _isMessageTouched = false;
      });
    });
  }

  /// Resets renderer state when the visible message variant changes.
  @override
  void didUpdateWidget(covariant BubbleAiMessageComposable oldWidget) {
    super.didUpdateWidget(oldWidget);
    final renderIdentity = _messageRenderIdentity(widget.message);
    if (renderIdentity != _renderIdentity) {
      _renderIdentity = renderIdentity;
      _rendererState = StreamMarkdownRendererState();
    }
  }

  /// Builds the AI bubble with the active variant renderer identity.
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final snapshot = OperitTheme.of(context).themePreferenceSnapshot;
    final backgroundColor = widget.backgroundColor;
    final textColor = widget.textColor;
    final showThinkingProcess =
        widget.forceShowThinkingProcess || snapshot.showThinkingProcess;
    final roleNameText = bubbleAiPrimaryTitle(widget.message, snapshot);
    final metadataText = _metadataText(widget.message, snapshot, l10n: l10n);
    final tooltipText = formatMessageMetadataTooltip(
      widget.message,
      snapshot,
      l10n: l10n,
    );
    final avatarImagePath = widget.avatarImagePath;
    final messageFontFamily = operitMessageFontFamily(snapshot, isUser: false);
    final messageFontFamilyFallback = operitMessageFontFamilyFallback(
      snapshot,
      isUser: false,
    );
    final messageTheme = theme.copyWith(
      textTheme: theme.textTheme.apply(
        fontFamily: messageFontFamily,
        fontFamilyFallback: messageFontFamilyFallback,
      ),
      primaryTextTheme: theme.primaryTextTheme.apply(
        fontFamily: messageFontFamily,
        fontFamilyFallback: messageFontFamilyFallback,
      ),
    );
    final nodeGrouper = ThinkToolsXmlNodeGrouper(
      showThinkingProcess: showThinkingProcess,
      forceExpandGroups: widget.expandThinkToolsGroups,
    );
    final effectiveBubbleImageStyle = widget.bubbleImageStyle;
    final bubbleShape = widget.bubbleRoundedCornersEnabled
        ? const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(6),
            bottomRight: Radius.circular(20),
          )
        : BorderRadius.zero;
    final contentPadding = EdgeInsets.fromLTRB(
      widget.bubbleContentPaddingLeft + 6,
      10,
      widget.bubbleContentPaddingRight + 6,
      10,
    );
    final imageMarkdown = _singleMarkdownImage(widget.message);
    final renderIdentity = _messageRenderIdentity(widget.message);

    final messageBody = Theme(
      data: messageTheme,
      child: DefaultTextStyle.merge(
        style: TextStyle(
          fontFamily: messageFontFamily,
          fontFamilyFallback: messageFontFamilyFallback,
        ),
        child: KeyedSubtree(
          key: ValueKey<String>(renderIdentity),
          child: StreamingStructuredMessageRenderer(
            parts: widget.message.parts,
            contentStream: widget.message.contentStream,
            isComplete: widget.message.completedAt > 0,
            textColor: textColor,
            backgroundColor: backgroundColor,
            nodeGrouper: nodeGrouper,
            mergeRender: const ToolCallResultMergeRender(),
            streamState: _rendererState,
            onLinkClick: widget.enableDialogs ? widget.onLinkClick : null,
            rendererId: 'bubble-ai-$renderIdentity',
            showThinkingProcess: showThinkingProcess,
            initialThinkingExpanded: widget.initialThinkingExpanded,
            allowExpandedThinkingFullHeight:
                widget.allowExpandedThinkingFullHeight,
            splitMarkdownContent: widget.splitMarkdownContent,
          ),
        ),
      ),
    );

    final isInteracting = _isMessageHovered || _isMessageTouched;
    final layoutChild = snapshot.bubbleWideLayoutEnabled
        ? _WideAiBubbleLayout(
            // Canonical avatar field: identity.showAvatars (theme
            // snapshot bubbleShowAvatar is legacy, no longer read).
            bubbleShowAvatar:
                AssistantIdentityStore.current.value.showAvatars,
            avatarImagePath: avatarImagePath,
            avatarShape: snapshot.avatarShape,
            avatarCornerRadius: snapshot.avatarCornerRadius,
            onAvatarLongPress: _avatarLongPressCallback(),
            onIdentityTap: widget.enableDialogs ? widget.onIdentityTap : null,
            roleNameText: roleNameText,
            metadataText: metadataText,
            tooltipText: tooltipText,
            isInteracting: isInteracting,
            imageMarkdown: imageMarkdown,
            enableImagePreview: widget.enableDialogs,
            bubbleShape: bubbleShape,
            backgroundColor: backgroundColor,
            textColor: textColor,
            imageStyle: effectiveBubbleImageStyle,

            surfaceStyle: widget.surfaceStyle,
            contentPadding: contentPadding,
            forceExpandedWidth: _shouldUseExpandedBubbleLayout(_rendererState),
            messageBody: messageBody,
          )
        : _NormalAiBubbleLayout(
            // Canonical avatar field: identity.showAvatars (theme
            // snapshot bubbleShowAvatar is legacy, no longer read).
            bubbleShowAvatar:
                AssistantIdentityStore.current.value.showAvatars,
            avatarImagePath: avatarImagePath,
            avatarShape: snapshot.avatarShape,
            avatarCornerRadius: snapshot.avatarCornerRadius,
            onAvatarLongPress: _avatarLongPressCallback(),
            onIdentityTap: widget.enableDialogs ? widget.onIdentityTap : null,
            displayText: _normalDisplayText(
              widget.message,
              snapshot,
              l10n: l10n,
            ),
            tooltipText: tooltipText,
            isInteracting: isInteracting,
            imageMarkdown: imageMarkdown,
            enableImagePreview: widget.enableDialogs,
            bubbleShape: bubbleShape,
            backgroundColor: backgroundColor,
            textColor: textColor,
            imageStyle: effectiveBubbleImageStyle,

            surfaceStyle: widget.surfaceStyle,
            contentPadding: contentPadding,
            forceExpandedWidth: _shouldUseExpandedBubbleLayout(_rendererState),
            messageBody: messageBody,
          );

    return MouseRegion(
      onEnter: (_) {
        if (!_isMessageHovered) {
          setState(() {
            _isMessageHovered = true;
          });
        }
      },
      onExit: (_) {
        if (_isMessageHovered) {
          setState(() {
            _isMessageHovered = false;
          });
        }
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) {
          _touchHoldTimer?.cancel();
          if (!_isMessageTouched) {
            setState(() {
              _isMessageTouched = true;
            });
          }
        },
        onPointerUp: (_) => _handlePointerEnd(),
        onPointerCancel: (_) => _handlePointerEnd(),
        child: _AnimatedAiBubbleVisibility(
          isHidden: widget.isHidden,
          child: layoutChild,
        ),
      ),
    );
  }

  VoidCallback? _avatarLongPressCallback() {
    final roleName = widget.message.roleName.trim();
    if (roleName.isEmpty || widget.onAvatarLongPressMention == null) {
      return null;
    }
    return () => widget.onAvatarLongPressMention!(roleName);
  }
}

/// Builds the renderer identity for one visible AI response variant.
String _messageRenderIdentity(ChatUiMessage message) {
  return '${message.timestamp}-v${message.selectedVariantIndex}';
}

class _AnimatedAiBubbleVisibility extends StatelessWidget {
  const _AnimatedAiBubbleVisibility({
    required this.isHidden,
    required this.child,
  });

  final bool isHidden;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: isHidden ? 1 : 0),
      duration: const Duration(milliseconds: 300),
      builder: (context, hiddenValue, child) {
        return Opacity(
          opacity: 1 - hiddenValue,
          child: Transform.translate(
            offset: Offset(0, 100 * hiddenValue),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

class _WideAiBubbleLayout extends StatelessWidget {
  const _WideAiBubbleLayout({
    required this.bubbleShowAvatar,
    required this.avatarImagePath,
    required this.avatarShape,
    required this.avatarCornerRadius,
    required this.onAvatarLongPress,
    required this.onIdentityTap,
    required this.roleNameText,
    required this.metadataText,
    required this.tooltipText,
    required this.isInteracting,
    required this.imageMarkdown,
    required this.enableImagePreview,
    required this.bubbleShape,
    required this.backgroundColor,
    required this.textColor,
    required this.imageStyle,
    required this.surfaceStyle,
    required this.contentPadding,
    required this.forceExpandedWidth,
    required this.messageBody,
  });

  final bool bubbleShowAvatar;
  final String? avatarImagePath;
  final String avatarShape;
  final double avatarCornerRadius;
  final VoidCallback? onAvatarLongPress;
  final VoidCallback? onIdentityTap;
  final String roleNameText;
  final String metadataText;
  final String tooltipText;
  final bool isInteracting;
  final String? imageMarkdown;
  final bool enableImagePreview;
  final BorderRadius bubbleShape;
  final Color backgroundColor;
  final Color textColor;
  final BubbleImageStyle? imageStyle;
  final ThemeSurfaceStyle surfaceStyle;
  final EdgeInsets contentPadding;
  final bool forceExpandedWidth;
  final Widget messageBody;

  @override
  Widget build(BuildContext context) {
    final headerVisible = bubbleShowAvatar || roleNameText.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (headerVisible) ...<Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                if (bubbleShowAvatar) ...<Widget>[
                  _MessageAvatar(
                    imagePath: avatarImagePath,
                    avatarShape: avatarShape,
                    cornerRadius: avatarCornerRadius,
                    onLongPress: onAvatarLongPress,
                    onTap: onIdentityTap,
                  ),
                  const SizedBox(width: themeBubbleAvatarGap),
                ],
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (roleNameText.isNotEmpty)
                        InkWell(
                          onTap: onIdentityTap,
                          child: Text(
                            roleNameText,
                            softWrap: true,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurface,
                                ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          LayoutBuilder(
            builder: (context, constraints) {
              final maxBubbleWidth = resolveThemeBubbleMaxWidth(
                constraints.maxWidth,
                wideLayout: true,
              );
              if (imageMarkdown != null) {
                return _AiImageOnlyBubble(
                  imageMarkdown: imageMarkdown!,
                  textColor: textColor,
                  enablePreview: enableImagePreview,
                  maxWidth: maxBubbleWidth,
                );
              }
              return ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: maxBubbleWidth,
                  minHeight: 44,
                ),
                child: _AiBubbleBody(
                  backgroundColor: backgroundColor,
                  bubbleShape: bubbleShape,
                  imageStyle: imageStyle,

                  surfaceStyle: surfaceStyle,
                  contentPadding: contentPadding,
                  forceExpandedWidth: forceExpandedWidth,
                  messageBody: messageBody,
                ),
              );
            },
          ),
          if (metadataText.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4),
              child: _BubbleMetadataLabel(
                text: metadataText,
                tooltip: tooltipText,
                externalActive: isInteracting,
              ),
            ),
        ],
      ),
    );
  }
}

class _NormalAiBubbleLayout extends StatelessWidget {
  const _NormalAiBubbleLayout({
    required this.bubbleShowAvatar,
    required this.avatarImagePath,
    required this.avatarShape,
    required this.avatarCornerRadius,
    required this.onAvatarLongPress,
    required this.onIdentityTap,
    required this.displayText,
    required this.tooltipText,
    required this.isInteracting,
    required this.imageMarkdown,
    required this.enableImagePreview,
    required this.bubbleShape,
    required this.backgroundColor,
    required this.textColor,
    required this.imageStyle,
    required this.surfaceStyle,
    required this.contentPadding,
    required this.forceExpandedWidth,
    required this.messageBody,
  });

  final bool bubbleShowAvatar;
  final String? avatarImagePath;
  final String avatarShape;
  final double avatarCornerRadius;
  final VoidCallback? onAvatarLongPress;
  final VoidCallback? onIdentityTap;
  final String displayText;
  final String tooltipText;
  final bool isInteracting;
  final String? imageMarkdown;
  final bool enableImagePreview;
  final BorderRadius bubbleShape;
  final Color backgroundColor;
  final Color textColor;
  final BubbleImageStyle? imageStyle;
  final ThemeSurfaceStyle surfaceStyle;
  final EdgeInsets contentPadding;
  final bool forceExpandedWidth;
  final Widget messageBody;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (bubbleShowAvatar) ...<Widget>[
            _MessageAvatar(
              imagePath: avatarImagePath,
              avatarShape: avatarShape,
              cornerRadius: avatarCornerRadius,
              onLongPress: onAvatarLongPress,
              onTap: onIdentityTap,
            ),
            const SizedBox(width: themeBubbleAvatarGap),
          ],
          Expanded(
            child: Padding(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final maxBubbleWidth = resolveThemeBubbleMaxWidth(
                        constraints.maxWidth,
                        wideLayout: false,
                      );
                      if (imageMarkdown != null) {
                        return _AiImageOnlyBubble(
                          imageMarkdown: imageMarkdown!,
                          textColor: textColor,
                          enablePreview: enableImagePreview,
                          maxWidth: maxBubbleWidth,
                        );
                      }
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: maxBubbleWidth,
                            minHeight: 44,
                          ),
                          child: _AiBubbleBody(
                            backgroundColor: backgroundColor,
                            bubbleShape: bubbleShape,
                            imageStyle: imageStyle,

                            surfaceStyle: surfaceStyle,
                            contentPadding: contentPadding,
                            forceExpandedWidth: forceExpandedWidth,
                            messageBody: messageBody,
                          ),
                        ),
                      );
                    },
                  ),
                  if (displayText.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4, left: 4),
                      child: InkWell(
                        onTap: onIdentityTap,
                        child: _BubbleMetadataLabel(
                          text: displayText,
                          tooltip: tooltipText,
                          externalActive: isInteracting,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AiBubbleBody extends StatelessWidget {
  const _AiBubbleBody({
    required this.backgroundColor,
    required this.bubbleShape,
    required this.imageStyle,
    required this.surfaceStyle,
    required this.contentPadding,
    required this.forceExpandedWidth,
    required this.messageBody,
  });

  final Color backgroundColor;
  final BorderRadius bubbleShape;
  final BubbleImageStyle? imageStyle;
  final ThemeSurfaceStyle surfaceStyle;
  final EdgeInsets contentPadding;
  final bool forceExpandedWidth;
  final Widget messageBody;

  @override
  Widget build(BuildContext context) {
    final body = Padding(
      padding: contentPadding,
      // Kotlin changes the width modifier without replacing the content owner.
      // Keep the same Flutter element path when parsed XML requests full width.
      child: SizedBox(
        width: forceExpandedWidth ? double.infinity : null,
        child: messageBody,
      ),
    );
    return BubbleSurface(
      color: backgroundColor,
      borderRadius: bubbleShape,
      imageStyle: imageStyle,

      surfaceStyle: surfaceStyle,
      child: body,
    );
  }
}

/// Pure-image messages bypass BubbleSurface, but keep the normal image caption.
class _AiImageOnlyBubble extends StatelessWidget {
  const _AiImageOnlyBubble({
    required this.imageMarkdown,
    required this.maxWidth,
    required this.textColor,
    required this.enablePreview,
  });

  final String imageMarkdown;
  final double maxWidth;
  final Color textColor;
  final bool enablePreview;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: maxWidth,
      child: MarkdownImageRenderer(
        imageMarkdown: imageMarkdown,
        textColor: textColor,
        enablePreview: enablePreview,
      ),
    );
  }
}

class _MessageAvatar extends StatelessWidget {
  /// Creates an AI message avatar that can render an imported theme asset.
  const _MessageAvatar({
    required this.imagePath,
    required this.avatarShape,
    required this.cornerRadius,
    this.onLongPress,
    this.onTap,
  });

  final String? imagePath;
  final String avatarShape;
  final double cornerRadius;
  final VoidCallback? onLongPress;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final square = avatarShape == UserPreferencesManager.AVATAR_SHAPE_SQUARE;
    final identity = AssistantIdentityStore.current.value;
    final styles = <List<Color>>[
      for (final pair in assistantAvatarPresetColors)
        <Color>[Color(pair[0]), Color(pair[1])],
    ];
    // Custom identity image wins over the theme avatar image.
    final customPath = identity.aiAvatarImagePath;
    final hasCustomImage = customPath.isNotEmpty;
    // Non-nullable local, mirroring the user bubble: a hasCustomImage ||
    // ... boolean does not promote the nullable field for later use.
    final themeAvatarPath = imagePath != null && imagePath!.trim().isNotEmpty
        ? imagePath!
        : '';
    final hasImage = hasCustomImage || themeAvatarPath.isNotEmpty;
    final name = identity.assistantName.trim();
    return GestureDetector(
      onLongPress: onLongPress,
      // Tap the AI avatar to start/stop voice input (WeChat-style);
      // fall back to the identity action when no chat page is mounted.
      onTap: () {
        final toggle = AssistantIdentityStore.voiceToggleHandler;
        if (toggle != null) {
          toggle();
        } else {
          onTap?.call();
        }
      },
      child: Container(
        width: themeBubbleAvatarSize,
        height: themeBubbleAvatarSize,
        decoration: BoxDecoration(
          shape: square ? BoxShape.rectangle : BoxShape.circle,
          borderRadius: square ? BorderRadius.circular(cornerRadius) : null,
          gradient: hasImage
              ? null
              : LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors:
                      styles[identity.aiAvatarStyle.clamp(
                        0,
                        styles.length - 1,
                      )],
                ),
        ),
        clipBehavior: Clip.antiAlias,
        child: hasCustomImage
            ? Image.file(
                File(customPath),
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => Center(
                  child: Text(
                    name.isEmpty ? '欧' : name.characters.first,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                ),
              )
            : hasImage
            ? ChatAvatarImage(avatarUri: themeAvatarPath, fit: BoxFit.cover)
            : Center(
                child: Text(
                  name.isEmpty ? '欧' : name.characters.first,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
              ),
      ),
    );
  }
}

class _BubbleMetadataLabel extends StatelessWidget {
  const _BubbleMetadataLabel({
    required this.text,
    required this.tooltip,
    this.externalActive = false,
  });

  final String text;
  final String tooltip;
  final bool externalActive;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      text,
      softWrap: true,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
      ),
    );
    return MouseFollowingTooltip(
      message: tooltip,
      externalActive: externalActive,
      child: label,
    );
  }
}

String _metadataText(
  ChatUiMessage message,
  ThemePreferenceSnapshot snapshot, {
  AppLocalizations? l10n,
}) {
  final parts = <String>[];
  final modelProvider = formatModelProviderLabel(message, snapshot);
  if (modelProvider.isNotEmpty) {
    parts.add(modelProvider);
  }
  final stats = formatMessageStatsText(message, snapshot, l10n: l10n);
  if (stats.isNotEmpty) {
    parts.add(stats);
  }
  return parts.join(' · ');
}

/// Combines the explicit participant or model name with the enabled secondary metadata.
String _normalDisplayText(
  ChatUiMessage message,
  ThemePreferenceSnapshot snapshot, {
  AppLocalizations? l10n,
}) {
  final parts = <String>[];
  final title = bubbleAiPrimaryTitle(message, snapshot);
  if (title.isNotEmpty) {
    parts.add(title);
  }
  final modelProvider = formatModelProviderLabel(message, snapshot);
  if (modelProvider.isNotEmpty) {
    parts.add(modelProvider);
  }
  final stats = formatMessageStatsText(message, snapshot, l10n: l10n);
  if (stats.isNotEmpty) {
    parts.add(stats);
  }
  return parts.join(' · ');
}

String? _singleMarkdownImage(ChatUiMessage message) {
  // Never drop structured thinking/tool/status parts via the image shortcut.
  if (message.contentStream != null ||
      message.parts.any((part) => part.kind != MessagePartKind.markdown)) {
    return null;
  }
  final text = message.displayText.trim();
  return isStandaloneMarkdownImage(text) ? text : null;
}

bool _shouldUseExpandedBubbleLayout(StreamMarkdownRendererState state) {
  return state.renderNodes.any(
    (node) => const <MarkdownNodeType>{
      MarkdownNodeType.codeBlock,
      MarkdownNodeType.table,
      MarkdownNodeType.xmlBlock,
      MarkdownNodeType.image,
      MarkdownNodeType.blockLatex,
    }.contains(node.type),
  );
}
