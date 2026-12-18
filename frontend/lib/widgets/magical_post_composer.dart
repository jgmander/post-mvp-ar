import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/api_service.dart';
import '../services/voice_dictation_service.dart';
import '../theme/app_theme.dart';
import 'post_brand_mark.dart';

class MagicalPostDraftResult {
  final String caption;
  final String postType; // 'pin' | 'balloon'
  final bool isPermanent;

  const MagicalPostDraftResult({
    required this.caption,
    required this.postType,
    required this.isPermanent,
  });
}

class MagicalPostComposer extends StatefulWidget {
  final String initialPlaceName;
  final String initialPlaceCategory;
  final String anchorSurface; // 'building' | 'surface' | 'terrain' | 'open_sky'
  final String? lockSummary;
  final bool isOpenSkyMode;
  final bool isSignedIn;
  final bool startWithVoice;
  final String? initialDraftText;
  final Future<MagicalPostDraftResult?> Function()? onResolvePlaceStream;
  final Future<void> Function(MagicalPostDraftResult draft) onSubmit;

  const MagicalPostComposer({
    super.key,
    required this.initialPlaceName,
    this.initialPlaceCategory = 'point_of_interest',
    this.anchorSurface = 'building',
    this.lockSummary,
    this.isOpenSkyMode = false,
    required this.isSignedIn,
    this.startWithVoice = false,
    this.initialDraftText,
    this.onResolvePlaceStream,
    required this.onSubmit,
  });

  @override
  State<MagicalPostComposer> createState() => _MagicalPostComposerState();
}

class _MagicalPostComposerState extends State<MagicalPostComposer>
    with SingleTickerProviderStateMixin {
  final VoiceDictationService _voice = VoiceDictationService();
  late final TextEditingController _textCtrl;
  final FocusNode _focusNode = FocusNode();

  late String _postType;
  late bool _isPermanent;
  bool _userOverrodeType = false;
  bool _userOverrodeLifespan = false;
  bool _showOverrideDrawer = false;

  bool _isListening = false;
  bool _isRefiningVoice = false;
  bool _isSubmitting = false;
  double _voiceLevel = 0.0;
  String? _voiceHint;

  // 3-second hands-free auto-post countdown ring
  Timer? _autoPostTimer;
  int _countdownTicksRemaining = 0; // 30 ticks = 3.0s at 100ms
  static const int _totalCountdownTicks = 30;

  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _postType = widget.isOpenSkyMode ? 'balloon' : 'pin';
    _isPermanent = widget.isSignedIn && !widget.isOpenSkyMode;
    _textCtrl = TextEditingController(text: widget.initialDraftText ?? '');
    _textCtrl.addListener(_onTextMutated);

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );

    if (widget.startWithVoice) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _beginVoiceDictation(enableAutoPostOnPause: true);
      });
    }
  }

  @override
  void dispose() {
    _autoPostTimer?.cancel();
    _voice.stopListening();
    _textCtrl.removeListener(_onTextMutated);
    _textCtrl.dispose();
    _focusNode.dispose();
    _pulseCtrl.dispose();
    super.dispose();
  }

  void _onTextMutated() {
    final text = _textCtrl.text;
    if (text.trim().isEmpty) {
      if (mounted) setState(() {});
      return;
    }
    final parsed = VoiceIntentDraft.parseLocal(text);
    bool changed = false;
    if (!_userOverrodeType &&
        parsed.inferredPostType != null &&
        parsed.inferredPostType != _postType) {
      _postType = parsed.inferredPostType!;
      changed = true;
    }
    if (widget.isSignedIn &&
        !_userOverrodeLifespan &&
        parsed.inferredPermanent != null &&
        parsed.inferredPermanent != _isPermanent) {
      _isPermanent = parsed.inferredPermanent!;
      changed = true;
    }
    if (mounted) {
      setState(() {
        if (changed) HapticFeedback.selectionClick();
      });
    }
  }

  void _cancelAutoPost({bool openKeyboard = false}) {
    if (_autoPostTimer != null || _countdownTicksRemaining > 0) {
      _autoPostTimer?.cancel();
      _autoPostTimer = null;
      setState(() {
        _countdownTicksRemaining = 0;
        _voiceHint = 'Auto-post paused. Edit or tap Stick It when ready.';
      });
      HapticFeedback.lightImpact();
    }
    if (openKeyboard) {
      _focusNode.requestFocus();
    }
  }

  Future<void> _beginVoiceDictation({required bool enableAutoPostOnPause}) async {
    _cancelAutoPost();
    _focusNode.unfocus();
    setState(() {
      _voiceHint = 'Listening... speak naturally';
      _isListening = true;
    });
    _pulseCtrl.repeat(reverse: true);
    HapticFeedback.mediumImpact();

    final started = await _voice.startListening(
      onTranscript: (raw) {
        if (!mounted) return;
        final draft = VoiceIntentDraft.parseLocal(raw);
        setState(() {
          _textCtrl.value = TextEditingValue(
            text: draft.cleanCaption,
            selection: TextSelection.collapsed(offset: draft.cleanCaption.length),
          );
          if (!_userOverrodeType && draft.inferredPostType != null) {
            _postType = draft.inferredPostType!;
          }
          if (widget.isSignedIn &&
              !_userOverrodeLifespan &&
              draft.inferredPermanent != null) {
            _isPermanent = draft.inferredPermanent!;
          }
        });
      },
      onSoundLevel: (lvl) {
        if (mounted) setState(() => _voiceLevel = lvl);
      },
      onSilencePause: () {
        if (mounted) {
          _handleVoiceEndpointReached(enableAutoPost: enableAutoPostOnPause);
        }
      },
      onError: (msg) {
        if (!mounted) return;
        setState(() {
          _isListening = false;
          _voiceLevel = 0.0;
          _voiceHint = msg;
        });
        _pulseCtrl.stop();
      },
    );

    if (!started && mounted) {
      _pulseCtrl.stop();
      setState(() => _isListening = false);
    }
  }

  Future<void> _toggleVoiceButton() async {
    if (_isListening) {
      await _voice.stopListening();
      if (mounted) {
        await _handleVoiceEndpointReached(enableAutoPost: widget.startWithVoice);
      }
    } else {
      await _beginVoiceDictation(enableAutoPostOnPause: widget.startWithVoice);
    }
  }

  Future<void> _handleVoiceEndpointReached({required bool enableAutoPost}) async {
    final spokenRaw = _voice.latestTranscript.trim().isNotEmpty
        ? _voice.latestTranscript.trim()
        : _textCtrl.text.trim();
    _pulseCtrl.stop();
    setState(() {
      _isListening = false;
      _voiceLevel = 0.0;
    });
    if (spokenRaw.isEmpty) return;

    setState(() {
      _isRefiningVoice = true;
      _voiceHint = 'Polishing your sticker...';
    });

    final remote = await ApiService().parseVoicePostIntent(
      transcript: spokenRaw,
      placeName: widget.initialPlaceName,
      placeCategory: widget.initialPlaceCategory,
      defaultSurface: widget.anchorSurface,
      isSignedIn: widget.isSignedIn,
    );

    if (!mounted) return;
    if (remote != null) {
      final clean = (remote['clean_caption'] as String?)?.trim();
      final rType = remote['post_type'] as String?;
      final rPerm = remote['is_permanent'] as bool?;
      setState(() {
        if (clean != null && clean.isNotEmpty) {
          _textCtrl.value = TextEditingValue(
            text: clean,
            selection: TextSelection.collapsed(offset: clean.length),
          );
        }
        if (!_userOverrodeType && (rType == 'pin' || rType == 'balloon')) {
          _postType = rType!;
        }
        if (widget.isSignedIn && !_userOverrodeLifespan && rPerm != null) {
          _isPermanent = rPerm;
        }
      });
    }

    setState(() {
      _isRefiningVoice = false;
      _voiceHint = null;
    });

    if (enableAutoPost && _textCtrl.text.trim().isNotEmpty) {
      final autoEnabled = await VoiceDictationService.isHandsFreeAutoPostEnabled();
      if (autoEnabled && mounted) {
        _startThreeSecondCountdown();
      }
    }
  }

  void _startThreeSecondCountdown() {
    _autoPostTimer?.cancel();
    setState(() => _countdownTicksRemaining = _totalCountdownTicks);
    HapticFeedback.selectionClick();

    _autoPostTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_countdownTicksRemaining <= 1) {
        timer.cancel();
        setState(() => _countdownTicksRemaining = 0);
        _submitNow();
      } else {
        final next = _countdownTicksRemaining - 1;
        if (next % 10 == 0) {
          HapticFeedback.selectionClick();
        }
        setState(() => _countdownTicksRemaining = next);
      }
    });
  }

  Future<void> _submitNow() async {
    _autoPostTimer?.cancel();
    _countdownTicksRemaining = 0;
    if (_isSubmitting) return;
    final caption = _textCtrl.text.trim();
    if (caption.isEmpty) return;

    await _voice.stopListening();
    setState(() => _isSubmitting = true);
    try {
      await widget.onSubmit(
        MagicalPostDraftResult(
          caption: caption,
          postType: _postType,
          isPermanent: widget.isSignedIn && _isPermanent,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  List<String> _buildPromptSparks() {
    if (widget.isOpenSkyMode) {
      return const ['Parked here', 'Tailgate spot', 'Meet right here'];
    }
    final cat = widget.initialPlaceCategory.toLowerCase();
    if (cat.contains('restaurant') ||
        cat.contains('food') ||
        cat.contains('cafe') ||
        cat.contains('bar')) {
      return const ['Must-order:', 'Hidden gem', 'Open late tip'];
    }
    return const ['Hidden gem', 'Local tip:', 'Parked nearby'];
  }

  String _formatLabel() {
    if (_postType == 'balloon') return '🎈 Sky Balloon';
    return widget.anchorSurface == 'building' ? '🏷️ Building Sticker' : '📍 Ground Pin';
  }

  String _lifespanLabel() {
    return (widget.isSignedIn && _isPermanent) ? '📌 Forever' : '⚡ Today';
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final effectiveLive24h = !(widget.isSignedIn && _isPermanent);
    final brandColor = effectiveLive24h ? AppColors.liveAmber : AppColors.ownPost;
    final hasText = _textCtrl.text.trim().isNotEmpty;
    final isCountingDown = _countdownTicksRemaining > 0;
    final secondsLeft = (_countdownTicksRemaining / 10.0).ceil();

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWearableCompact = constraints.maxWidth <= 290;
        if (isWearableCompact) {
          return _buildWearableCompactHud(
            brandColor: brandColor,
            hasText: hasText,
            isCountingDown: isCountingDown,
            secondsLeft: secondsLeft,
          );
        }

        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: isCountingDown ? () => _cancelAutoPost() : null,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF0E1424),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.55),
                  blurRadius: 30,
                  offset: const Offset(0, -6),
                ),
              ],
            ),
            padding: EdgeInsets.only(
              top: 12,
              left: 20 + media.padding.left,
              right: 20 + media.padding.right,
              bottom: media.viewInsets.bottom + 24,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Top Row: Location + Single Changeable Smart-Default Summary Pill
                  Row(
                    children: [
                      Expanded(
                        flex: 5,
                        child: Row(
                          children: [
                            Icon(
                              widget.isOpenSkyMode
                                  ? Icons.satellite_alt_rounded
                                  : Icons.place_rounded,
                              size: 16,
                              color: brandColor,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                widget.initialPlaceName.isNotEmpty
                                    ? widget.initialPlaceName
                                    : (widget.lockSummary ?? 'Spot locked'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Changeable Smart Summary Pill (1 tap to override format or duration)
                      Flexible(
                        flex: 6,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(20),
                            onTap: () {
                              _cancelAutoPost();
                              HapticFeedback.selectionClick();
                              setState(() => _showOverrideDrawer = !_showOverrideDrawer);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: brandColor.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: brandColor.withValues(alpha: 0.65)),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '${_formatLabel()} · ${_lifespanLabel()}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(width: 3),
                                    Icon(
                                      _showOverrideDrawer
                                          ? Icons.expand_less_rounded
                                          : Icons.expand_more_rounded,
                                      size: 16,
                                      color: Colors.white70,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  // Wearable Bluetooth Mic Badge (shown automatically when glasses/watch/earbuds active)
                  if (_voice.wearableMicActive) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.ownPost.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.bluetooth_audio_rounded, size: 13, color: AppColors.accent),
                            SizedBox(width: 5),
                            Text(
                              'Wearable / Bluetooth Mic Active',
                              style: TextStyle(
                                color: AppColors.accent,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  // Expandable Override Drawer (hidden by default for zero upfront cognitive load)
                  if (_showOverrideDrawer) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: _buildMiniToggle(
                                  label: widget.anchorSurface == 'building'
                                      ? '🏷️ Building Sticker'
                                      : '📍 Ground Pin',
                                  selected: _postType == 'pin',
                                  activeColor: AppColors.ownPost,
                                  onTap: () => setState(() {
                                    _postType = 'pin';
                                    _userOverrodeType = true;
                                  }),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _buildMiniToggle(
                                  label: '🎈 Sky Balloon',
                                  selected: _postType == 'balloon',
                                  activeColor: AppColors.ownPost,
                                  onTap: () => setState(() {
                                    _postType = 'balloon';
                                    _userOverrodeType = true;
                                  }),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (widget.isSignedIn)
                            Row(
                              children: [
                                Expanded(
                                  child: _buildMiniToggle(
                                    label: '📌 Forever',
                                    selected: _isPermanent,
                                    activeColor: AppColors.ownPost,
                                    onTap: () => setState(() {
                                      _isPermanent = true;
                                      _userOverrodeLifespan = true;
                                    }),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _buildMiniToggle(
                                    label: '⚡ Today (24h)',
                                    selected: !_isPermanent,
                                    activeColor: AppColors.liveAmber,
                                    darkTextOnSelect: true,
                                    onTap: () => setState(() {
                                      _isPermanent = false;
                                      _userOverrodeLifespan = true;
                                    }),
                                  ),
                                ),
                              ],
                            )
                          else
                            const Text(
                              '⚡ Guest notes stay live for 24h (sign in right after to keep Forever)',
                              style: TextStyle(color: Colors.white60, fontSize: 11),
                              textAlign: TextAlign.center,
                            ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),

                  // Direct-on-Sticker Live Vinyl Input Card (Signature White Die-Cut Border + Folded-Note P Tab)
                  Container(
                    padding: const EdgeInsets.all(3.5),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: [
                        BoxShadow(
                          color: brandColor.withValues(alpha: _isListening ? 0.55 : 0.28),
                          blurRadius: _isListening ? 24 : 14,
                          spreadRadius: _isListening ? 2 : 0,
                        ),
                      ],
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF0B1326),
                        borderRadius: BorderRadius.circular(18.5),
                        border: Border.all(color: brandColor, width: 1.5),
                      ),
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Left Signature Brand Stamp Tab
                            Container(
                              width: 58,
                              decoration: BoxDecoration(
                                color: brandColor,
                                borderRadius: const BorderRadius.horizontal(
                                  left: Radius.circular(16.5),
                                ),
                              ),
                              alignment: Alignment.center,
                              child: PostBrandMark(
                                size: 34,
                                fillColor: effectiveLive24h
                                    ? const Color(0xFF0B1326)
                                    : AppColors.ownPost,
                                borderColor: Colors.white,
                                glyphColor: Colors.white,
                              ),
                            ),
                            // Center Direct Text / Live Transcript Field
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                child: TextField(
                                  controller: _textCtrl,
                                  focusNode: _focusNode,
                                  autofocus: !widget.startWithVoice,
                                  enabled: !_isSubmitting,
                                  maxLines: 2,
                                  minLines: 1,
                                  textInputAction: TextInputAction.done,
                                  onTap: () => _cancelAutoPost(),
                                  onSubmitted: (_) => _submitNow(),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    height: 1.25,
                                  ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    border: InputBorder.none,
                                    hintText: _isListening
                                        ? 'Speak your note...'
                                        : (widget.isOpenSkyMode
                                            ? 'Tag your spot (or tap mic)...'
                                            : 'Speak or type your note...'),
                                    hintStyle: TextStyle(
                                      color: _isListening
                                          ? AppColors.accent.withValues(alpha: 0.85)
                                          : Colors.white38,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            // Right Pulsing Voice Dictation Mic Button
                            Padding(
                              padding: const EdgeInsets.only(right: 8, top: 8, bottom: 8),
                              child: Center(
                                child: AnimatedBuilder(
                                  animation: _pulseCtrl,
                                  builder: (context, _) {
                                    final halo = _isListening
                                        ? (6.0 + (_voiceLevel * 14.0) + (_pulseCtrl.value * 4.0))
                                        : 0.0;
                                    return GestureDetector(
                                      onTap: _isSubmitting ? null : _toggleVoiceButton,
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 120),
                                        width: 46,
                                        height: 46,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: _isListening
                                              ? AppColors.ownPost
                                              : Colors.white.withValues(alpha: 0.10),
                                          boxShadow: _isListening
                                              ? [
                                                  BoxShadow(
                                                    color: AppColors.accent.withValues(alpha: 0.6),
                                                    blurRadius: halo,
                                                    spreadRadius: halo * 0.25,
                                                  ),
                                                ]
                                              : null,
                                        ),
                                        child: Icon(
                                          _isListening ? Icons.graphic_eq_rounded : Icons.mic_rounded,
                                          color: _isListening ? Colors.white : AppColors.accent,
                                          size: 24,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // Voice status / NL refinement hint
                  if (_voiceHint != null || _isRefiningVoice) ...[
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (_isRefiningVoice) ...[
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.accent,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Flexible(
                          child: Text(
                            _voiceHint ?? 'Polishing your sticker...',
                            style: const TextStyle(
                              color: AppColors.accent,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
                  ],

                  // Disappearing Featherweight Prompt Sparks (shown ONLY before typing/speaking)
                  if (!hasText && !_isListening && !isCountingDown) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _buildPromptSparks().map((spark) {
                        return ActionChip(
                          visualDensity: VisualDensity.compact,
                          backgroundColor: Colors.white.withValues(alpha: 0.06),
                          side: const BorderSide(color: Colors.white12),
                          label: Text(
                            '✨ $spark',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            final text = spark.endsWith(':') ? '$spark ' : spark;
                            _textCtrl.value = TextEditingValue(
                              text: text,
                              selection: TextSelection.collapsed(offset: text.length),
                            );
                            if (spark == 'Parked here' || spark == 'Tailgate spot') {
                              setState(() {
                                _postType = 'balloon';
                                if (widget.isSignedIn) _isPermanent = false;
                              });
                            }
                            _focusNode.requestFocus();
                          },
                        );
                      }).toList(),
                    ),
                  ],

                  const SizedBox(height: 18),

                  // Primary Submit Button (or 3-Second Cancellable Hands-Free Countdown Bar)
                  if (_isSubmitting)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: CircularProgressIndicator(color: AppColors.accent),
                      ),
                    )
                  else if (isCountingDown)
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => _cancelAutoPost(openKeyboard: true),
                      child: Container(
                        height: 54,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          color: AppColors.ownPost.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.accent, width: 1.5),
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                value: _countdownTicksRemaining / _totalCountdownTicks,
                                strokeWidth: 3,
                                color: Colors.white,
                                backgroundColor: Colors.white24,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Sticking hands-free in ${secondsLeft}s · Tap to edit',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _submitNow,
                              child: const Text(
                                'Now',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    SizedBox(
                      height: 54,
                      child: ElevatedButton(
                        onPressed: hasText ? _submitNow : () => _beginVoiceDictation(enableAutoPostOnPause: false),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: hasText
                              ? brandColor
                              : AppColors.ownPost.withValues(alpha: 0.85),
                          foregroundColor: effectiveLive24h && hasText
                              ? const Color(0xFF0B1326)
                              : Colors.white,
                          elevation: 6,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.78),
                              width: 1.3,
                            ),
                          ),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                hasText ? Icons.bolt_rounded : Icons.mic_rounded,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                hasText
                                    ? (_postType == 'balloon' ? 'Float Balloon' : 'Stick Note')
                                    : 'Tap to Speak Note',
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Glanceable single-column micro-viewport layout for smartwatches and glasses companion HUDs (<= 290px).
  Widget _buildWearableCompactHud({
    required Color brandColor,
    required bool hasText,
    required bool isCountingDown,
    required int secondsLeft,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF070B14),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: brandColor, width: 1.6),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${_formatLabel()} · ${_lifespanLabel()}',
            style: TextStyle(
              color: brandColor,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 10),
          Text(
            hasText
                ? _textCtrl.text
                : (_isListening ? 'Listening...' : 'Tap mic to speak'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              SizedBox(
                width: 56,
                height: 56,
                child: ElevatedButton(
                  onPressed: _isSubmitting ? null : _toggleVoiceButton,
                  style: ElevatedButton.styleFrom(
                    shape: const CircleBorder(),
                    padding: EdgeInsets.zero,
                    backgroundColor: _isListening ? Colors.redAccent : AppColors.ownPost,
                  ),
                  child: Icon(
                    _isListening ? Icons.stop_rounded : Icons.mic_rounded,
                    color: Colors.white,
                    size: 26,
                  ),
                ),
              ),
              if (hasText)
                SizedBox(
                  width: 56,
                  height: 56,
                  child: ElevatedButton(
                    onPressed: _isSubmitting ? null : _submitNow,
                    style: ElevatedButton.styleFrom(
                      shape: const CircleBorder(),
                      padding: EdgeInsets.zero,
                      backgroundColor: brandColor,
                    ),
                    child: isCountingDown
                        ? Text(
                            '${secondsLeft}s',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                            ),
                          )
                        : const Icon(Icons.check_rounded, color: Colors.white, size: 26),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMiniToggle({
    required String label,
    required bool selected,
    required Color activeColor,
    bool darkTextOnSelect = false,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? activeColor : Colors.black38,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected ? Colors.white70 : Colors.white12,
          ),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            style: TextStyle(
              color: selected
                  ? (darkTextOnSelect ? const Color(0xFF0B1326) : Colors.white)
                  : Colors.white70,
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}
