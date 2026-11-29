@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/actions/video.dart';
import 'package:stephanie/voice/neural_voices.dart';

/// Vídeo de verdade (STEPHANIE_LIVE=video): instala o ffmpeg pelo app e
/// gera um MP4 narrado pela Dora. Arquivo separado porque precisa do
/// "binding" do Flutter (o logo vem dos assets do app).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final on = (Platform.environment['STEPHANIE_LIVE'] ?? '').split(',').contains('video');
  void log(String s) => stdout.writeln('    → $s');
  test('Vídeo MP4 narrado pela Dora (instala o ffmpeg pelo app)', () async {
    final err = findFfmpeg() == null ? await installFfmpeg() : null;
    expect(err, isNull);
    log('ffmpeg: ${findFfmpeg()}');
    final dora = NeuralVoiceInstaller.configFor(kNeuralVoices.firstWhere((v) => v.id == 'kokoro-dora'));
    final sw = Stopwatch()..start();
    final steps = <String>[];
    final mp4 = await makeVideo(
        title: 'Teste da Stephanie 1.1',
        script: 'Este é um teste do vídeo narrado. A Tech Lab cria sites, lojas e sistemas sob medida.',
        voice: dora,
        assistantName: 'Stephanie',
        onStatus: steps.add);
    log('${sw.elapsed.inSeconds} s · ${(mp4.lengthSync() / 1024).round()} KB · ${mp4.path}');
    log('etapas: ${steps.join(' → ')}');
    final probe = await Process.run(findFfmpeg()!, ['-i', mp4.path, '-hide_banner']);
    final info = '${probe.stderr}';
    log(RegExp(r'Duration: [^,]+|Video: [^,]+, [^,]+, \d+x\d+|Audio: [^,]+').allMatches(info).map((m) => m[0]).join(' | '));
    expect(info, contains('1920x1080'));
    KokoroTts.shutdown();
  }, skip: !on, timeout: const Timeout(Duration(minutes: 20)));
}