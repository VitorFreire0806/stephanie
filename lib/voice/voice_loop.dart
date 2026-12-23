import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../ai/chat_session.dart';
import '../ai/http_json.dart';
import '../i18n/i18n.dart';
import 'mic_recorder.dart';
import 'speech_to_text.dart';
import 'windows_dictation.dart';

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

  /// Último erro, para a tela mostrar um aviso (o microfone desliga junto).
  final error = ValueNotifier<String?>(null);

  /// Falar por cima interrompe a assistente (no modo conversa).
  bool bargeIn = true;

  /// Chamado quando a pessoa fala por cima da resposta.
  void Function()? onBargeIn;
  int _loud = 0;
  double _echo = 0;

  /// Decide, a cada pedaço de áudio, se a pessoa começou a falar por cima.
  /// O som da própria assistente também chega ao microfone, então a voz da
  /// pessoa precisa ficar bem acima do nível médio do eco por ~300 ms.
  @visibleForTesting
  bool watchBargeIn(double v) {
    if (!bargeIn || !chat.speaking.value) {
      _loud = 0;
      _echo = 0;
      return false;
    }
    _echo = _echo == 0 ? v : _echo * 0.96 + v * 0.04;
    // Medido neste notebook: o eco da própria voz chega a ~0,03 e a fala
    // normal passa de 0,075 (limiar de fala do gravador). 0,15 dá folga.
    final limit = math.max(0.15, _echo * 2.4);
    if (v > limit) {
      if (++_loud >= 4) {
        _loud = 0;
        _echo = 0;
        status.value = 'Pode falar';
        onBargeIn?.call();
        return true;
      }
    } else {
      _loud = 0;
    }
    return false;
  }

  MicRecorder? _rec;
  WindowsDictation? _dictation;
  SttEngine? _engine;
  bool _transcribing = false;

  /// Ouve um pedido só e desliga (usado depois de acordar).
  bool _once = false;
  Timer? _onceTimeout;

  /// Liga o microfone para um único pedido. Se nada for dito em 8 s, desliga.
  String? listenOnce() {
    if (listening) return null;
    final err = start();
    if (err != null) return err;
    _once = true;
    _onceTimeout?.cancel();
    _onceTimeout = Timer(const Duration(seconds: 8), () {
      if (_once && !_transcribing && !_busy) stop();
    });
    return null;
  }

  void _finishOnce() {
    if (!_once) return;
    _once = false;
    _onceTimeout?.cancel();
    stop();
  }

  bool get listening => (_rec?.isRunning ?? false) || _dictation != null;
  String? get engineName => _engine?.description;

  /// Liga o microfone. Devolve uma mensagem de erro se não for possível.
  String? start() {
    if (listening) return null;
    final engine = resolveEngine();
    if (engine == null) {
      return 'Para usar o microfone, escolha como transcrever a fala em '
          'Configurações > Vozes > Reconhecimento de fala.';
    }
    _engine = engine;
    if (engine.listensDirectly) return _startDictation(engine);
    if (!MicRecorder.supported) {
      return 'Não há gravador de áudio disponível neste sistema.';
    }
    final rec = MicRecorder(onUtterance: _onUtterance, onError: _onError);
    rec.level.addListener(() {
      level.value = rec.level.value;
      watchBargeIn(rec.level.value);
    });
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

  /// Fala do Windows: o próprio Windows ouve e devolve o texto pronto.
  String? _startDictation(SttEngine engine) {
    if (!WindowsDictation.onlineSpeechAccepted()) {
      _engine = null;
      return WindowsDictation.privacyMessage;
    }
    final d = WindowsDictation(
      language: engine.language,
      onListening: () {
        if (!_busy) status.value = 'Pode falar';
      },
      onText: (text) {
        // Enquanto ela pensa ou fala, o que for ouvido é descartado.
        if (_busy || _transcribing) return;
        final t = cleanTranscript(text);
        if (t.isEmpty) return;
        _transcribing = true;
        _onceTimeout?.cancel();
        send(t).whenComplete(() {
          _finishOnce();
          _transcribing = false;
          _updatePause();
        });
      },
      onError: (m) {
        _dictation = null;
        status.value = null;
        error.value = m;
        notifyListeners();
      },
    );
    _dictation = d;
    status.value = 'Preparando a fala do Windows…';
    d.start().catchError((Object e) {
      _dictation = null;
      status.value = null;
      error.value = 'Não consegui iniciar a fala do Windows: $e';
      notifyListeners();
    });
    notifyListeners();
    return null;
  }

  void stop() {
    _once = false;
    _onceTimeout?.cancel();
    _dictation?.stop();
    _dictation = null;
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

  /// O ditado está usando o microfone: a conversa espera.
  bool _held = false;
  void hold(bool on) {
    _held = on;
    _updatePause();
  }

  bool get _busy => _held || chat.thinking.value || chat.speaking.value;

  void _updatePause() {
    if (_dictation != null) {
      status.value = chat.speaking.value
          ? 'Respondendo…'
          : (chat.thinking.value ? null : 'Pode falar');
      return;
    }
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
      final t0 = DateTime.now();
      final text = cleanTranscript(await engine.transcribe(wav));
      chat.trace.add(TraceKind.voice,
          tr('transcrito em {0} ms ({1}): "{2}"', [DateTime.now().difference(t0).inMilliseconds, engine.description, text]));
      if (text.isNotEmpty && listening) {
        status.value = null;
        _onceTimeout?.cancel();
        await send(text);
        _finishOnce();
      }
    } catch (e) {
      _onError(e is HttpFailure ? e.message : 'Falha ao transcrever: $e');
    } finally {
      _transcribing = false;
      _updatePause();
    }
  }

  void _onError(String message) {
    error.value = message;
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
    _dictation?.stop();
    level.dispose();
    status.dispose();
    error.dispose();
    super.dispose();
  }
}
