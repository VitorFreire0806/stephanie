@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stephanie/voice/neural_voices.dart';

/// Teste real: só roda se o sherpa-onnx e o Kokoro estiverem nas pastas
/// indicadas por STEPHANIE_SHERPA_DLL e STEPHANIE_KOKORO_DIR.
void main() {
  final dll = Platform.environment['STEPHANIE_SHERPA_DLL'] ?? '';
  final dir = Platform.environment['STEPHANIE_KOKORO_DIR'] ?? '';
  final ready = File(dll).existsSync() && Directory(dir).existsSync();

  test('Kokoro fala português com acentos (Dora)', () async {
    final out = File('${Directory.systemTemp.path}/stephanie_dora_test.wav');
    final sw = Stopwatch()..start();
    await KokoroTts.synthesize(
        dll: dll,
        modelDir: dir,
        speaker: 42,
        text: 'Olá, eu sou a Stephanie, da Tech Lab. Você tem três tarefas.',
        out: out);
    final first = sw.elapsedMilliseconds;
    sw.reset();
    await KokoroTts.synthesize(
        dll: dll,
        modelDir: dir,
        speaker: 42,
        text: 'A segunda frase já sai mais rápido, porque o modelo está carregado.',
        out: out);
    // ignore: avoid_print
    print('Kokoro: 1ª frase $first ms, 2ª frase ${sw.elapsedMilliseconds} ms, '
        '${out.lengthSync()} bytes');
    expect(out.lengthSync(), greaterThan(40000));
    KokoroTts.shutdown();
  }, skip: ready ? false : 'Kokoro não instalado', timeout: const Timeout(Duration(minutes: 3)));
}
