import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../ai/http_json.dart';
import '../i18n/i18n.dart';
import '../system/desktop_shell.dart';
import 'mic_recorder.dart';
import 'speech_to_text.dart';
import 'voice_loop.dart';

/// Tecla que se segura para ditar.
class DictationKey {
  const DictationKey(this.id, this.label, this.key, {this.swallow = false});
  final String id;
  final String label;

  /// Código de tecla virtual do Windows.
  final int key;

  /// A tecla deixa de chegar aos outros programas (F8, F9). O Ctrl direito
  /// continua valendo para os atalhos normais (Ctrl+C…).
  final bool swallow;
}

const kDictationKeys = [
  DictationKey('rctrl', 'Ctrl direito', 0xA3),
  DictationKey('f8', 'F8', 0x77, swallow: true),
  DictationKey('f9', 'F9', 0x78, swallow: true),
];

DictationKey dictationKeyById(String id) =>
    kDictationKeys.firstWhere((k) => k.id == id, orElse: () => kDictationKeys.first);

enum DictationState { idle, listening, writing }

/// Ditado em qualquer programa: enquanto a tecla está segurada, grava; ao
/// soltar, transcreve e escreve o texto onde está o cursor.
///
/// O áudio só existe na memória durante a frase. Se a pessoa trocar de
/// programa antes de o texto ficar pronto, ele vai para a área de
/// transferência em vez de ser escrito no lugar errado.
class Dictation extends ChangeNotifier {
  Dictation({
    required this.resolveEngine,
    this.onHold,
    MicRecorder Function(void Function(Uint8List) onChunk, void Function(String) onError)? recorder,
    Future<String> Function(SttEngine engine, Uint8List wav)? transcribe,
    Future<String> Function(String text, String target)? typeText,
    this.tail = const Duration(milliseconds: 180),
  })  : _recorder = recorder ?? ((c, e) => MicRecorder(onChunk: c, onError: e)),
        _transcribe = transcribe ?? ((e, w) => e.transcribe(w)),
        _type = typeText ?? DesktopShell.typeText;

  static const needsWhisper =
      'O ditado precisa da transcrição local. Instale em Configurações > Vozes.';
  static const maxLength = Duration(minutes: 2);

  final SttEngine? Function() resolveEngine;

  /// Avisa quando o microfone é do ditado (a conversa por voz espera).
  final void Function(bool on)? onHold;
  final MicRecorder Function(void Function(Uint8List), void Function(String)) _recorder;
  final Future<String> Function(SttEngine, Uint8List) _transcribe;
  final Future<String> Function(String, String) _type;

  /// Espera depois de soltar, para o fim da última palavra não ser cortado.
  final Duration tail;

  /// Recado para a pessoa (erro, nada ouvido, texto copiado).
  void Function(String message)? onMessage;

  /// Volume do microfone, 0 a 1.
  final level = ValueNotifier<double>(0);

  DictationState _state = DictationState.idle;
  DictationState get state => _state;
  bool get active => _state != DictationState.idle;

  /// Só para testes de tela.
  @visibleForTesting
  set debugState(DictationState s) => _set(s);

  MicRecorder? _rec;
  SttEngine? _engine;
  BytesBuilder _pcm = BytesBuilder();
  double _peak = 0;
  String _target = '';
  Timer? _limit;
  bool _releasing = false;
  bool _disposed = false;

  void _set(DictationState s) {
    if (_disposed || s == _state) return;
    _state = s;
    notifyListeners();
  }

  /// A tecla foi segurada; [target] é a janela que estava na frente.
  void keyDown(String target) {
    if (active) return;
    final engine = resolveEngine();
    // A fala do Windows ouve sozinha e não aceita uma gravação.
    if (engine == null || engine.listensDirectly) {
      onMessage?.call(tr(needsWhisper));
      return;
    }
    _pcm = BytesBuilder();
    _peak = 0;
    _releasing = false;
    _target = target;
    _engine = engine;
    onHold?.call(true);
    final rec = _recorder(_onChunk, (m) {
      _abort();
      onMessage?.call(m);
    });
    rec.paused = true; // sem detecção de fala: quem manda é a tecla
    try {
      rec.start();
    } catch (e) {
      rec.dispose();
      onHold?.call(false);
      onMessage?.call(tr('Não consegui abrir o microfone.'));
      return;
    }
    _rec = rec;
    _limit = Timer(maxLength, keyUp);
    _set(DictationState.listening);
  }

  void _onChunk(Uint8List chunk) {
    _pcm.add(chunk);
    final data = ByteData.sublistView(chunk);
    final n = chunk.lengthInBytes ~/ 2;
    if (n == 0) return;
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      final s = data.getInt16(i * 2, Endian.little);
      sum += s * s;
    }
    final rms = math.sqrt(sum / n);
    _peak = math.max(_peak, rms);
    if (!_disposed) level.value = (rms / 6000).clamp(0.0, 1.0);
  }

  void _closeMic() {
    _limit?.cancel();
    final r = _rec;
    _rec = null;
    r?.dispose();
    if (!_disposed) level.value = 0;
    onHold?.call(false);
  }

  void _abort() {
    if (_state != DictationState.listening) return;
    _closeMic();
    _pcm = BytesBuilder();
    _set(DictationState.idle);
  }

  /// Outra tecla foi apertada junto (era um atalho): descarta.
  void cancel() => _abort();

  /// Soltou a tecla: transcreve e escreve.
  Future<void> keyUp() async {
    if (_state != DictationState.listening || _releasing) return;
    _releasing = true;
    await Future<void>.delayed(tail);
    if (_disposed || _state != DictationState.listening) return;
    final engine = _engine!;
    _closeMic();
    final pcm = _pcm.takeBytes();
    final seconds = pcm.length / (MicRecorder.sampleRate * 2);
    if (seconds < 0.4) return _set(DictationState.idle); // só um toque
    // Silêncio: nem transcreve (o Whisper inventa frases quando não há voz).
    if (_peak < 200) {
      _set(DictationState.idle);
      onMessage?.call(tr('Não ouvi nada. Confira o microfone.'));
      return;
    }
    _set(DictationState.writing);
    String? message;
    try {
      final text = VoiceLoop.cleanTranscript(await _transcribe(engine, wavFromPcm16(pcm, MicRecorder.sampleRate)));
      if (_disposed) return;
      if (text.isEmpty) {
        message = tr('Não entendi. Tente falar de novo.');
      } else {
        // O espaço no fim separa da próxima frase ditada.
        switch (await _type('$text ', _target)) {
          case 'typed':
            break;
          case 'copied':
            message = tr('O programa mudou. Copiei o texto: cole com Ctrl+V.');
          default:
            message = tr('Não consegui escrever nesse programa.');
        }
      }
    } catch (e) {
      message = e is HttpFailure ? e.message : tr('Não consegui transcrever.');
    }
    if (_disposed) return;
    _set(DictationState.idle);
    if (message != null) onMessage?.call(message);
  }

  @override
  void dispose() {
    _disposed = true;
    _limit?.cancel();
    _rec?.dispose();
    _rec = null;
    level.dispose();
    super.dispose();
  }
}
