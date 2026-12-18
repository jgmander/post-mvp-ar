import 'dart:async';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class VoiceIntentDraft {
  final String cleanCaption;
  final String? inferredPostType; // 'pin' | 'balloon' | null
  final bool? inferredPermanent; // true | false | null

  const VoiceIntentDraft({
    required this.cleanCaption,
    this.inferredPostType,
    this.inferredPermanent,
  });

  static final RegExp _prefixCommand = RegExp(
    r'^(?:(?:um+|uh+|hey\s+post|okay\s+post|ok\s+post|post\s+this|please)[,\s]+)*'
    r'(?:(?:put|drop|stick|leave|add|make|create|post)\s+'
    r'(?:a\s+|an\s+)?'
    r'(?:permanent\s+|forever\s+|today\s+|24[- ]hour\s+)?'
    r'(?:building\s+sticker|sticker|sky\s+balloon|balloon|ground\s+pin|pin|note|post|message)'
    r'(?:\s+(?:here|on\s+this\s+(?:wall|building|spot)))?'
    r'(?:\s+(?:forever|permanently|for\s+today|just\s+for\s+today|today))?'
    r'(?:\s+(?:saying|that\s+says|that|to\s+say))?\s*[,:]?\s*)',
    caseSensitive: false,
  );

  static final RegExp _trailingMeta = RegExp(
    r'[,.]?\s*(?:make\s+it\s+(?:a\s+)?(?:sky\s+balloon|balloon|building\s+sticker|sticker)|'
    r'pin\s+it\s+forever|keep\s+it\s+forever|just\s+for\s+today|for\s+today\s+only)\s*$',
    caseSensitive: false,
  );

  static VoiceIntentDraft parseLocal(String rawTranscript) {
    final collapsed = rawTranscript.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.isEmpty) {
      return const VoiceIntentDraft(cleanCaption: '');
    }
    final lower = collapsed.toLowerCase();

    String? postType;
    if (lower.contains('sky balloon') ||
        lower.contains('balloon') ||
        lower.contains('parked') ||
        lower.contains('tailgate')) {
      postType = 'balloon';
    } else if (lower.contains('building sticker') ||
        lower.contains('sticker') ||
        lower.contains('on this wall') ||
        lower.contains('on the wall')) {
      postType = 'pin';
    }

    bool? isPerm;
    if (lower.contains('for today') ||
        lower.contains('just today') ||
        lower.contains('today only') ||
        lower.contains('24 hours') ||
        lower.contains('tonight') ||
        lower.contains('parked') ||
        lower.contains('tailgate')) {
      isPerm = false;
    } else if (lower.contains('forever') ||
        lower.contains('permanent') ||
        lower.contains('permanently')) {
      isPerm = true;
    }

    var cleaned = collapsed.replaceFirst(_prefixCommand, '').trim();
    cleaned = cleaned.replaceFirst(_trailingMeta, '').trim();
    cleaned = cleaned.replaceAll(RegExp(r'^[,\-:\s]+|[,\-:\s]+$'), '');
    if (cleaned.isEmpty) {
      cleaned = collapsed;
    }
    if (cleaned.length > 52) {
      final sub = cleaned.substring(0, 52);
      final lastSpace = sub.lastIndexOf(' ');
      cleaned = lastSpace >= 22 ? sub.substring(0, lastSpace).trim() : sub.trim();
    }

    return VoiceIntentDraft(
      cleanCaption: cleaned,
      inferredPostType: postType,
      inferredPermanent: isPerm,
    );
  }
}

class VoiceDictationService {
  static const MethodChannel _channel = MethodChannel('com.postspatial.voice/dictation');
  static const String _autoPostPrefKey = 'voice_auto_post_enabled';

  static final VoiceDictationService _instance = VoiceDictationService._internal();
  factory VoiceDictationService() => _instance;

  VoiceDictationService._internal() {
    _channel.setMethodCallHandler(_onNativeEvent);
  }

  bool _isListening = false;
  bool _wearableMicActive = false;
  double _soundLevel = 0.0;
  String _latestTranscript = '';
  Timer? _silenceTimer;

  ValueChanged<String>? _onTranscript;
  ValueChanged<double>? _onSoundLevel;
  VoidCallback? _onSilencePause;
  ValueChanged<String>? _onError;

  bool get isListening => _isListening;
  bool get wearableMicActive => _wearableMicActive;
  double get soundLevel => _soundLevel;
  String get latestTranscript => _latestTranscript;

  static Future<bool> isHandsFreeAutoPostEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_autoPostPrefKey) ?? true;
  }

  static Future<void> setHandsFreeAutoPostEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoPostPrefKey, enabled);
  }

  Future<bool> startListening({
    required ValueChanged<String> onTranscript,
    ValueChanged<double>? onSoundLevel,
    VoidCallback? onSilencePause,
    ValueChanged<String>? onError,
    Duration silenceWindow = const Duration(milliseconds: 1650),
  }) async {
    _silenceTimer?.cancel();
    _onTranscript = onTranscript;
    _onSoundLevel = onSoundLevel;
    _onSilencePause = onSilencePause;
    _onError = onError;
    _latestTranscript = '';
    _soundLevel = 0.0;

    try {
      final resp = await _channel.invokeMethod<dynamic>('start');
      if (resp is Map) {
        _isListening = resp['started'] == true;
        _wearableMicActive = resp['wearable'] == true;
      } else {
        _isListening = resp == true;
      }
      if (_isListening && onSilencePause != null) {
        _armSilenceWindow(silenceWindow);
      }
      return _isListening;
    } on MissingPluginException {
      _isListening = false;
      onError?.call('Voice dictation requires an iOS or Android device.');
      return false;
    } on PlatformException catch (e) {
      _isListening = false;
      onError?.call(e.message ?? 'Microphone permission is needed for voice dictation.');
      return false;
    } catch (e) {
      _isListening = false;
      onError?.call('Could not start voice dictation.');
      return false;
    }
  }

  void _armSilenceWindow(Duration window) {
    _silenceTimer?.cancel();
    _silenceTimer = Timer(window, () {
      if (_isListening && _latestTranscript.trim().isNotEmpty) {
        final cb = _onSilencePause;
        stopListening();
        cb?.call();
      }
    });
  }

  Future<void> stopListening() async {
    _silenceTimer?.cancel();
    final wasListening = _isListening;
    _isListening = false;
    _soundLevel = 0.0;
    if (!wasListening) return;
    try {
      await _channel
          .invokeMethod<void>('stop')
          .timeout(const Duration(milliseconds: 500));
    } catch (_) {}
  }

  Future<dynamic> _onNativeEvent(MethodCall call) async {
    switch (call.method) {
      case 'onTranscript':
        final args = call.arguments;
        String text = '';
        bool isFinal = false;
        if (args is Map) {
          text = (args['text'] as String?) ?? '';
          isFinal = args['isFinal'] == true;
          if (args['wearable'] is bool) {
            _wearableMicActive = args['wearable'] == true;
          }
        } else if (args is String) {
          text = args;
        }
        if (text.trim().isNotEmpty) {
          _latestTranscript = text.trim();
          _onTranscript?.call(_latestTranscript);
          if (_onSilencePause != null) {
            _armSilenceWindow(const Duration(milliseconds: 1650));
          }
        }
        if (isFinal && _latestTranscript.isNotEmpty) {
          _silenceTimer?.cancel();
          _isListening = false;
          final cb = _onSilencePause;
          cb?.call();
        }
        break;
      case 'onLevel':
        final lvl = (call.arguments as num?)?.toDouble() ?? 0.0;
        _soundLevel = lvl.clamp(0.0, 1.0);
        _onSoundLevel?.call(_soundLevel);
        break;
      case 'onError':
        _silenceTimer?.cancel();
        _isListening = false;
        final msg = (call.arguments as String?) ?? 'Could not hear speech clearly.';
        _onError?.call(msg);
        break;
    }
  }
}
