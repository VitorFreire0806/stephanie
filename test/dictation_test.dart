import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/voice/dictation.dart';
import 'package:stephanie/voice/mic_recorder.dart';
import 'package:stephanie/voice/speech_to_text.dart';

class _FakeMic extends MicRecorder {
  _FakeMic(this.chunk, {super.onError});
  final void Function(Uint8List) chunk;
  @override
  void start() {}
  void feed(int ms, int amplitude) {
    final s = Int16List(16 * ms);
    for (var i = 0; i < s.length; i++) {
      s[i] = i.isEven ? amplitude : -amplitude;
    }
    chunk(s.buffer.asUint8List());
  }
}

void main() {
  const whisper = SttEngine(provider: SttProvider.whisperLocal, description: 'teste');
  late _FakeMic mic;
  late List<String> typed, messages;
  late List<bool> hold;
  late int transcribed;

  Dictation make({SttEngine? engine = whisper, String heard = 'Olá, tudo bem?', String result = 'typed', Completer<String>? wait}) {
    typed = [];
    messages = [];
    hold = [];
    transcribed = 0;
    final d = Dictation(
      resolveEngine: () => engine,
      onHold: hold.add,
      recorder: (c, e) => mic = _FakeMic(c, onError: e),
      transcribe: (_, wav) {
        transcribed++;
        return wait?.future ?? Future.value(heard);
      },
      typeText: (t, target) async {
        typed.add('$target|$t');
        return result;
      },
      tail: Duration.zero,
    )..onMessage = messages.add;
    addTearDown(d.dispose);
    return d;
  }

  test('segura, fala e solta: o texto vai para a janela que estava na frente', () async {
    final d = make();
    d.keyDown('123');
    expect(d.state, DictationState.listening);
    mic.feed(1000, 4000);
    expect(d.level.value, greaterThan(0));
    await d.keyUp();
    expect(typed, ['123|Olá, tudo bem? ']);
    expect(messages, isEmpty);
    expect(hold, [true, false]); // devolve o microfone para a conversa
    expect(d.state, DictationState.idle);
  });

  test('um toque rápido não faz nada', () async {
    final d = make();
    d.keyDown('1');
    mic.feed(200, 4000);
    await d.keyUp();
    expect(transcribed, 0);
    expect(messages, isEmpty);
  });

  test('silêncio não é transcrito (o Whisper inventaria uma frase)', () async {
    final d = make();
    d.keyDown('1');
    mic.feed(1500, 20);
    await d.keyUp();
    expect(transcribed, 0);
    expect(messages.single, contains('Não ouvi nada'));
  });

  test('era um atalho (Ctrl+C): descarta o áudio', () async {
    final d = make();
    d.keyDown('1');
    mic.feed(1000, 4000);
    d.cancel();
    await d.keyUp();
    expect(transcribed, 0);
    expect(typed, isEmpty);
    expect(d.active, isFalse);
  });

  test('marcações do Whisper não são escritas', () async {
    final d = make(heard: '[BLANK_AUDIO]');
    d.keyDown('1');
    mic.feed(1000, 4000);
    await d.keyUp();
    expect(typed, isEmpty);
    expect(messages.single, contains('Não entendi'));
  });

  test('trocou de programa: avisa que copiou', () async {
    final d = make(result: 'copied');
    d.keyDown('1');
    mic.feed(1000, 4000);
    await d.keyUp();
    expect(messages.single, contains('Ctrl+V'));
  });

  test('sem transcrição que aceite gravação, explica e não abre o microfone', () {
    for (final e in [null, const SttEngine(provider: SttProvider.windows, description: 'w')]) {
      final d = make(engine: e);
      d.keyDown('1');
      expect(d.active, isFalse);
      expect(hold, isEmpty);
      expect(messages, hasLength(1));
    }
  });

  test('segurar de novo enquanto escreve é ignorado', () async {
    final wait = Completer<String>();
    final d = make(wait: wait);
    d.keyDown('1');
    mic.feed(1000, 4000);
    final up = d.keyUp();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(d.state, DictationState.writing);
    d.keyDown('2');
    expect(d.state, DictationState.writing);
    wait.complete('oi');
    await up;
    expect(typed, ['1|oi ']);
  });
}
