@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/ai/chat_session.dart';
import 'package:stephanie/voice/mic_recorder.dart';
import 'package:stephanie/voice/voice_loop.dart';
import 'package:stephanie/voice/voices.dart';

/// Eco real (STEPHANIE_LIVE=eco): toca a voz da Dora nos alto-falantes com o
/// microfone aberto e confere se o próprio som dela interromperia a fala.
void main() {
  final on = (Platform.environment['STEPHANIE_LIVE'] ?? '').split(',').contains('eco');

  test('a voz dela no alto-falante não interrompe a própria fala', () async {
    final wav = File('${Directory.systemTemp.path}/stephanie_live/dora.wav');
    if (!wav.existsSync()) return markTestSkipped('rode antes o teste da voz (STEPHANIE_LIVE=voz)');
    final chat = ChatSession();
    final loop = VoiceLoop(chat: chat, resolveEngine: () => null, send: (_) async {});
    var interrupted = 0;
    loop.onBargeIn = () => interrupted++;
    final levels = <double>[];
    final rec = MicRecorder(onUtterance: (_) async {}, onError: (_) {});
    rec.level.addListener(() {
      levels.add(rec.level.value);
      loop.watchBargeIn(rec.level.value);
    });
    rec.start();
    rec.paused = true; // como no app: enquanto ela fala, o microfone só mede
    await Future<void>.delayed(const Duration(milliseconds: 600));
    chat.speaking.value = true;
    final copy = File('${Directory.systemTemp.path}/stephanie_live/eco.wav')..writeAsBytesSync(wav.readAsBytesSync());
    await VoiceEngine.playFile(copy);
    chat.speaking.value = false;
    rec.dispose();
    levels.sort();
    final p95 = levels.isEmpty ? 0 : levels[(levels.length * 0.95).floor().clamp(0, levels.length - 1)];
    stdout.writeln('    → ${levels.length} medições; nível máximo ${levels.isEmpty ? 0 : levels.last.toStringAsFixed(2)}, '
        '95% abaixo de ${p95.toStringAsFixed(2)}; interrupções falsas: $interrupted');
    expect(interrupted, 0);
  }, skip: !on, timeout: const Timeout(Duration(minutes: 1)));
}
