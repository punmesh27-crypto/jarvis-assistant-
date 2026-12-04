import 'dart:async';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';

class VoiceService {
  static final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();

  static bool _initialized = false;
  static VoiceService? _activeOwner;
  static Function(bool)? _activeListeningChanged;
  static Function(String)? _activeResult;
  static Function(String)? _activeFinalResult;
  static Function(String)? _activeStatusChanged;
  static Function(String)? _activeError;
  static DateTime? _ignoreTerminalStatusUntil;

  static int _listenGeneration = 0;
  static Future<void> _operationQueue = Future<void>.value();

  static Future<T> _runSerialized<T>(
    Future<T> Function() operation,
  ) {
    final result = _operationQueue.then<T>((_) => operation());

    _operationQueue = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );

    return result;
  }

  bool _isCurrentRequest(int generation) {
    return _activeOwner == this &&
        _listenGeneration == generation;
  }

  static void _notifyListeningChanged(
    Function(bool)? callback,
    bool value,
  ) {
    try {
      callback?.call(value);
    } catch (_) {
      // UI callback errors must not interrupt voice cleanup.
    }
  }

  static void _notifyText(
    Function(String)? callback,
    String value,
  ) {
    try {
      callback?.call(value);
    } catch (_) {
      // UI callback errors must not interrupt voice processing.
    }
  }

  Future<bool> _initializeInternal() async {
    if (_initialized) return true;

    final available = await _speech.initialize(
      onStatus: (status) {
        if (_activeOwner == null) return;
        final normalizedStatus = status.toLowerCase();
        final isTerminalStatus = normalizedStatus == "done" || normalizedStatus == "notlistening";
        if (isTerminalStatus && _ignoreTerminalStatusUntil != null && DateTime.now().isBefore(_ignoreTerminalStatusUntil!)) return;
        if (isTerminalStatus && _speech.isListening) return;
        _notifyListeningChanged(
          _activeListeningChanged,
          _speech.isListening,
        );
        _notifyText(_activeStatusChanged, status);
      },
      onError: (error) {
        if (_activeOwner == null) return;

        final listeningChanged = _activeListeningChanged;
        final errorCallback = _activeError;

        _activeOwner = null;
        _listenGeneration++;
        _activeListeningChanged = null;
        _activeResult = null;
        _activeFinalResult = null;
        _activeStatusChanged = null;
        _activeError = null;

        _notifyListeningChanged(listeningChanged, false);
        _notifyText(
          errorCallback,
          "${error.errorMsg} (permanent: ${error.permanent})",
        );
      },
    );

    _initialized = available;
    return available;
  }

  Future<bool> initialize({
    Function(bool)? onListeningChanged,
  }) {
    if (onListeningChanged != null && _activeOwner == this) {
      _activeListeningChanged = onListeningChanged;
    }

    return _runSerialized<bool>(_initializeInternal);
  }

  Future<void> startListening({
    String locale = 'en-US',
    required Function(String) onResult,
    required Function(bool) onListeningChanged,
    Function(String)? onFinalResult,
    Function(String)? onStatusChanged,
    Function(String)? onError,
  }) {
    final previousOwner = _activeOwner;
    final previousListeningChanged = _activeListeningChanged;
    final requestGeneration = ++_listenGeneration;

    _activeOwner = this;
    _activeListeningChanged = onListeningChanged;
    _activeResult = onResult;
    _activeFinalResult = onFinalResult;
    _activeStatusChanged = onStatusChanged;
    _activeError = onError;

    return _runSerialized<void>(() async {
      if (!_isCurrentRequest(requestGeneration)) return;

      if (previousOwner != null && previousOwner != this) {
        _notifyListeningChanged(previousListeningChanged, false);
      }

      if (!_isCurrentRequest(requestGeneration)) return;

      try {
        if (_speech.isListening) {
          await _speech.stop();
        }

        if (!_isCurrentRequest(requestGeneration)) return;

        final available = await _initializeInternal();

        if (!_isCurrentRequest(requestGeneration)) return;

        if (!available) {
          throw Exception('Speech recognition is not available.');
        }

        await _speech.listen(
          onResult: (result) {
            if (!_isCurrentRequest(requestGeneration)) return;

            _notifyText(_activeResult, result.recognizedWords);
            if (!_isCurrentRequest(requestGeneration)) return;

            if (result.finalResult) {
              _notifyText(_activeFinalResult, result.recognizedWords);
            }
          },
          localeId: locale,
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 3),
          partialResults: true,
        );

        if (!_isCurrentRequest(requestGeneration) &&
            _speech.isListening) {
          await _speech.stop();
        }
      } catch (error) {
        try {
          if (_speech.isListening) {
            await _speech.stop();
          }
        } catch (_) {
          // Preserve the original listening error.
        }

        if (_isCurrentRequest(requestGeneration)) {
          final listeningChanged = _activeListeningChanged;

          _activeOwner = null;
          _listenGeneration++;
          _activeListeningChanged = null;
          _activeResult = null;
          _activeFinalResult = null;
          _activeStatusChanged = null;
          _activeError = null;

          _notifyListeningChanged(listeningChanged, false);
        }

        rethrow;
      }
    });
  }

  Future<void> stopListening() {
    if (_activeOwner != this) {
      return Future<void>.value();
    }

    _ignoreTerminalStatusUntil = DateTime.now().add(const Duration(seconds: 1));
    final listeningChanged = _activeListeningChanged;

    _activeOwner = null;
    _listenGeneration++;
    _activeListeningChanged = null;
    _activeResult = null;
    _activeFinalResult = null;
    _activeStatusChanged = null;
    _activeError = null;

    _notifyListeningChanged(listeningChanged, false);

    return _runSerialized<void>(() async {
      if (_speech.isListening) {
        await _speech.stop();
      }
    });
  }

  Future<void> speak(
    String text, {
    String locale = 'en-US',
  }) async {
    if (text.trim().isEmpty) return;

    await _tts.awaitSpeakCompletion(true);
    await _tts.setLanguage(locale);
    await _tts.setSpeechRate(0.48);
    await _tts.setPitch(1.0);
    await _tts.speak(text);
  }

  Future<void> stopSpeaking() async {
    await _tts.stop();
  }

  bool get isListening =>
      _activeOwner == this && _speech.isListening;
}
