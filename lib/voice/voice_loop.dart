import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ai/chat_session.dart';
import '../ai/http_json.dart';
import 'mic_recorder.dart';
import 'speech_to_text.dart';

/// Liga o microfone à conversa: ouve, transcreve, envia e espera a resposta
/// (e a fala dela) antes de voltar a ouvir.
class VoiceLoop extends ChangeNotifier {
  VoiceLoop({
    required this.chat,
    required this.resolveEngine,
    required this.send,
  }) {
    chat.thinking.addListener(_updatePause);
    chat.speaking.addListener(_updatePause);
  }

  final ChatSession chat;
  final SttEngine? Function() resolveEngine;
  final Future<void> Function(String text) send;

  /// Volume do microfone, 0 a 1 (para o botão pulsar).
  final level = ValueNotifier<double>(0);

  /// O que está acontecendo, em palavras ("Ouvindo…", "Transcrevendo…").
  final status = ValueNotifier<String?>(null);

  MicRecorder? _rec;
  SttEngine? _engine;
  bool _transcribing = false;

  bool get listening => _rec?.isRunning ?? false;
  String? get engineName => _engine?.description;

  /// Liga o microfone. Devolve uma mensagem de erro se não for possível.
  String? start() {
    if (listening) return null;
    if (!MicRecorder.supported) {
      return 'O microfone ainda só funciona no Windows.';
    }
    final engine = resolveEngine();
    if (engine == null) {
      return 'Para usar o microfone, escolha como transcrever a fala em '
          'Configurações > Vozes > Reconhecimento de fala.';
    }
    _engine = engine;
    final rec = MicRecorder(onUtterance: _onUtterance, onError: _onError);
    rec.level.addListener(() => level.value = rec.level.value);
    rec.speaking.addListener(() {
      if (!_transcribing && !_busy) {
        status.value = rec.speaking.value ? 'Ouvindo você…' : 'Pode falar';
      }
    });
    try {
      rec.start();
    } catch (e) {
      rec.dispose();
      return 'Não consegui abrir o microfone: ${e is StateError ? e.message : e}';
    }
    _rec = rec;
    _updatePause();
    status.value = 'Pode falar';
    notifyListeners();
    return null;
  }

  void stop() {
    _rec?.dispose();
    _rec = null;
    level.value = 0;
    status.value = null;
    notifyListeners();
  }

  void toggle(void Function(String message) onError) {
    if (listening) {
      stop();
    } else {
      final err = start();
      if (err != null) onError(err);
    }
  }

  bool get _busy => chat.thinking.value || chat.speaking.value;

  void _updatePause() {
    final rec = _rec;
    if (rec == null) return;
    rec.paused = _transcribing || _busy;
    if (chat.speaking.value) {
      status.value = 'Respondendo…';
    } else if (!_transcribing && !chat.thinking.value) {
      status.value = 'Pode falar';
    }
  }

  Future<void> _onUtterance(Uint8List wav) async {
    final engine = _engine;
    if (engine == null || _transcribing || _busy) return;
    _transcribing = true;
    _updatePause();
    status.value = 'Transcrevendo…';
    try {
      final text = cleanTranscript(await engine.transcribe(wav));
      if (text.isNotEmpty && listening) {
        status.value = null;
        await send(text);
      }
    } catch (e) {
      _onError(e is HttpFailure ? e.message : 'Falha ao transcrever: $e');
    } finally {
      _transcribing = false;
      _updatePause();
    }
  }

  void _onError(String message) {
    status.value = message;
    Timer(const Duration(seconds: 5), () {
      if (status.value == message) {
        status.value = listening ? 'Pode falar' : null;
      }
    });
  }

  /// O Whisper às vezes devolve marcações como [BLANK_AUDIO] ou (música).
  static String cleanTranscript(String text) => text
      .replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  @override
  void dispose() {
    chat.thinking.removeListener(_updatePause);
    chat.speaking.removeListener(_updatePause);
    _rec?.dispose();
    level.dispose();
    status.dispose();
    super.dispose();
  }
}
