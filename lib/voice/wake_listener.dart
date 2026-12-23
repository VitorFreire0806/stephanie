import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import 'clap_detector.dart';
import 'mic_recorder.dart';
import 'speech_to_text.dart';
import 'voice_loop.dart';
import 'voices.dart';

/// Modo de espera: o microfone fica ouvindo para acordar a assistente com
/// "Ei, Stephanie", duas palmas ou dois estalos de dedo.
///
/// Palmas e estalos são detectados no próprio computador (nada é gravado).
/// A palavra de ativação usa só a transcrição local (whisper.cpp): o áudio
/// de espera nunca vai para a internet.
class WakeListener extends ChangeNotifier {
  WakeListener(this.app);

  final AppController app;
  MicRecorder? _rec;
  late final ClapDetector _clap =
      ClapDetector(onEvent: _onTransient, onDouble: _onDouble);
  bool _checkingWord = false;

  /// Último som curto detectado (para a tela de calibração).
  final lastEvent = ValueNotifier<TransientEvent?>(null);

  /// Chamado quando acorda (a tela mostra um aviso).
  void Function(String how)? onWake;
  void Function(String message)? onError;

  bool get running => _rec?.isRunning ?? false;

  bool get wanted => app.wakeWord || app.wakeClaps || app.wakeSnaps;

  /// Motor local para a palavra de ativação (null se o whisper.cpp não estiver instalado).
  SttEngine? get localEngine {
    final e = SttEngine.resolve(
        app.stt.copyWith(provider: SttProvider.whisperLocal), app.models);
    return e?.provider == SttProvider.whisperLocal ? e : null;
  }

  /// Liga ou desliga conforme as opções.
  void sync() {
    _clap
      ..acceptClaps = app.wakeClaps
      ..acceptSnaps = app.wakeSnaps
      ..sensitivity = app.wakeSensitivity;
    final should = app.live && wanted && MicRecorder.supported;
    if (should && !running) {
      _start();
    } else if (!should && running) {
      stop();
    }
    notifyListeners();
  }

  void _start() {
    final rec = MicRecorder(
      onChunk: _onChunk,
      onUtterance: _onUtterance,
      onError: (m) {
        stop();
        onError?.call('Modo de espera parou: $m');
      },
    );
    try {
      rec.start();
    } catch (e) {
      rec.dispose();
      onError?.call('Modo de espera: não consegui abrir o microfone ($e).');
      return;
    }
    _rec = rec;
    _clap.reset();
  }

  void stop() {
    _rec?.dispose();
    _rec = null;
    notifyListeners();
  }

  /// Ocupada: conversa em andamento ou microfone de conversa ligado.
  bool get _busy =>
      app.dictation.active || app.voice.listening || app.chat.thinking.value || app.chat.speaking.value;

  void _onChunk(Uint8List pcm) {
    if (_busy) {
      _clap.reset();
      _rec?.paused = true;
      return;
    }
    _rec?.paused = !app.wakeWord || _checkingWord;
    if (app.wakeClaps || app.wakeSnaps) {
      _clap.feed(
          pcm.buffer.asInt16List(pcm.offsetInBytes, pcm.lengthInBytes ~/ 2));
    }
  }

  void _onTransient(TransientEvent e) => lastEvent.value = e;

  void _onDouble(TransientKind kind) {
    if (_busy) return;
    _wake(kind == TransientKind.clap ? 'duas palmas' : 'dois estalos');
  }

  /// Falas curtas: confere se é o nome da assistente.
  Future<void> _onUtterance(Uint8List wav) async {
    if (!app.wakeWord || _busy || _checkingWord) return;
    // Mais de 5 s de fala não é um chamado.
    if (wav.length > 44 + MicRecorder.sampleRate * 2 * 5) return;
    final engine = localEngine;
    if (engine == null) return;
    _checkingWord = true;
    try {
      final text = VoiceLoop.cleanTranscript(await engine.transcribe(wav));
      final rest = afterWakeWord(text, app.assistantName);
      if (rest == null) return;
      if (rest.length > 3) {
        // "Ei Stephanie, como está o servidor?" → já responde.
        _chime();
        onWake?.call('ouvi o seu pedido');
        await app.sendMessage(rest);
      } else {
        _wake('ouvi o meu nome');
      }
    } catch (_) {
      // Falha pontual na transcrição: segue esperando.
    } finally {
      _checkingWord = false;
    }
  }

  void _wake(String how) {
    _chime();
    onWake?.call(how);
    final err = app.voice.listenOnce();
    if (err != null) onError?.call(err);
  }

  void _chime() => VoiceEngine.playWavBytes(chimeWav()).catchError((_) {});

  @override
  void dispose() {
    stop();
    lastEvent.dispose();
    super.dispose();
  }

  // -------------------------------------------------------------------------

  /// Se [text] começa chamando a assistente, devolve o que vem depois
  /// (pode ser vazio). Se não a chama, devolve null.
  static String? afterWakeWord(String text, String name) {
    String norm(String s) => s
        .toLowerCase()
        .replaceAll(RegExp('[áàâã]'), 'a')
        .replaceAll(RegExp('[éèê]'), 'e')
        .replaceAll(RegExp('[íì]'), 'i')
        .replaceAll(RegExp('[óòôõ]'), 'o')
        .replaceAll(RegExp('[úù]'), 'u')
        .replaceAll('ç', 'c');
    final t = norm(text);
    final n = norm(name.trim());
    // Variações comuns da transcrição para "Stephanie".
    final names = <String>{
      n,
      if (n == 'stephanie') ...[
        'stefani',
        'stefanie',
        'stephani',
        'estefani',
        'estefanie',
        'stefany',
        'estefany',
        'stephany'
      ],
    };
    final pattern = RegExp(r'^\W*(?:(?:ei|hey|oi|ola|e ai|ok)\W+)?(' +
        names.map(RegExp.escape).join('|') +
        r')\b[\s,.!?:;-]*');
    final m = pattern.firstMatch(t);
    if (m == null) return null;
    // Devolve o resto no texto original (com acentos).
    return text.substring(math.min(m.end, text.length)).trim();
  }

  /// Sinal curto de duas notas (WAV 16 kHz).
  static Uint8List chimeWav() {
    const rate = 16000;
    final samples = <int>[];
    for (final (freq, ms) in const [(880.0, 110), (1320.0, 140)]) {
      final n = rate * ms ~/ 1000;
      for (var i = 0; i < n; i++) {
        final env = math.min(1.0, math.min(i / 160, (n - i) / 400));
        samples.add(
            (math.sin(2 * math.pi * freq * i / rate) * 9000 * env).round());
      }
    }
    final pcm = Int16List.fromList(samples).buffer.asUint8List();
    return wavFromPcm16(pcm, rate);
  }
}
