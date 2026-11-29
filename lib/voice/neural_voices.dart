import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../system/downloads.dart';
import 'voices.dart';

/// Vozes neurais que rodam no próprio computador, sem internet.
///
/// * Kokoro (pelo sherpa-onnx): tem voz feminina em português do Brasil (Dora).
/// * Piper: vozes masculinas em pt-BR e pt-PT.
class NeuralVoice {
  const NeuralVoice(this.id, this.label, this.engine, this.detail,
      {this.speaker = 0, this.piperPath = ''});

  final String id;
  final String label;
  final VoiceProvider engine;
  final String detail;

  /// Número da voz dentro do modelo Kokoro.
  final int speaker;

  /// Caminho da voz no repositório de vozes do Piper.
  final String piperPath;
}

const kNeuralVoices = [
  NeuralVoice('kokoro-dora', 'Dora · feminina, pt-BR', VoiceProvider.kokoro,
      'Kokoro · 150 MB · recomendada para a assistente',
      speaker: 42),
  NeuralVoice('kokoro-alex', 'Alex · masculina, pt-BR', VoiceProvider.kokoro,
      'Kokoro · mesma instalação da Dora',
      speaker: 43),
  NeuralVoice('piper-faber', 'Faber · masculina, pt-BR', VoiceProvider.piper,
      'Piper · 85 MB · muito rápida',
      piperPath: 'pt/pt_BR/faber/medium/pt_BR-faber-medium'),
  NeuralVoice('piper-tugao', 'Tugão · masculina, pt-PT', VoiceProvider.piper,
      'Piper · 85 MB · português de Portugal',
      piperPath: 'pt/pt_PT/tugão/medium/pt_PT-tugão-medium'),
];

/// Baixa e instala as vozes neurais na pasta da Stephanie.
class NeuralVoiceInstaller extends ChangeNotifier {
  bool busy = false;
  String? status;
  double? progress;
  String? error;

  static const _sherpaVersion = 'v1.13.8';
  static const _sherpaUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/$_sherpaVersion/'
      'sherpa-onnx-$_sherpaVersion-win-x64-shared-MD-Release.tar.bz2';
  static const _kokoroUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/'
      'kokoro-int8-multi-lang-v1_0.tar.bz2';
  static const _piperUrl =
      'https://github.com/rhasspy/piper/releases/download/2023.11.14-2/piper_windows_amd64.zip';
  static const _piperVoices =
      'https://huggingface.co/rhasspy/piper-voices/resolve/v1.0.0/'; // o piper.exe de 2023 só lê o formato da v1.0.0

  static Directory get folder => Directory(
      '${AppController.settingsFile.parent.path}${Platform.pathSeparator}voices');

  static String _p(List<String> parts) =>
      [folder.path, ...parts].join(Platform.pathSeparator);

  /// Biblioteca do sherpa-onnx já instalada.
  static String? get sherpaDll =>
      findFileNamed(Directory(_p(['sherpa'])), 'sherpa-onnx-c-api.dll');

  /// Pasta do modelo Kokoro já instalado.
  static String? get kokoroDir {
    final d = Directory(_p(['kokoro-int8-multi-lang-v1_0']));
    return File('${d.path}${Platform.pathSeparator}model.int8.onnx')
            .existsSync()
        ? d.path
        : null;
  }

  static String? get piperExe =>
      findFileNamed(Directory(_p(['piper'])), 'piper.exe');

  static String _piperFile(NeuralVoice v) =>
      _p(['piper-voices', '${v.piperPath.split('/').last}.onnx']);

  static bool isInstalled(NeuralVoice v) => v.engine == VoiceProvider.kokoro
      ? sherpaDll != null && kokoroDir != null
      : piperExe != null && File(_piperFile(v)).existsSync();

  /// Configuração pronta para usar a voz (só se já estiver instalada).
  static VoiceConfig configFor(NeuralVoice v) => VoiceConfig(
        id: newId(),
        name: '${v.label.split(' · ').first} (voz neural local)',
        provider: v.engine,
        voice: v.engine == VoiceProvider.kokoro ? '${v.speaker}' : '',
        piperExe: v.engine == VoiceProvider.kokoro
            ? (sherpaDll ?? '')
            : (piperExe ?? ''),
        piperModel: v.engine == VoiceProvider.kokoro
            ? (kokoroDir ?? '')
            : _piperFile(v),
      );

  Future<VoiceConfig> install(NeuralVoice v) async {
    if (busy) throw StateError('Já está instalando.');
    if (!Platform.isWindows) {
      throw StateError(
          'A instalação automática é só para Windows. No Linux, instale o piper pelo gerenciador de pacotes.');
    }
    busy = true;
    error = null;
    notifyListeners();
    try {
      await folder.create(recursive: true);
      if (v.engine == VoiceProvider.kokoro) {
        if (sherpaDll == null) {
          await _fetch(_sherpaUrl, 'sherpa.tar.bz2', Directory(_p(['sherpa'])),
              'Baixando o motor de voz…');
        }
        if (kokoroDir == null) {
          await _fetch(_kokoroUrl, 'kokoro.tar.bz2', folder,
              'Baixando a voz Kokoro…');
        }
      } else {
        if (piperExe == null) {
          await _fetch(_piperUrl, 'piper.zip', Directory(_p(['piper'])),
              'Baixando o Piper…');
        }
        final onnx = File(_piperFile(v));
        if (!onnx.existsSync()) {
          await onnx.parent.create(recursive: true);
          final url = '$_piperVoices${Uri.encodeFull(v.piperPath)}.onnx';
          await downloadFile('$url.json', File('${onnx.path}.json'));
          await downloadFile(url, onnx,
              onProgress: (g, t) =>
                  _set(progressLabel('Baixando a voz…', g, t), t > 0 ? g / t : null));
        }
      }
      if (!isInstalled(v)) {
        throw StateError('A instalação terminou, mas faltam arquivos.');
      }
      _set('Instalada.', 1);
      return configFor(v);
    } catch (e) {
      error = e is StateError ? e.message : 'Falha na instalação: $e';
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _fetch(
      String url, String name, Directory into, String label) async {
    final tmp = File('${Directory.systemTemp.path}${Platform.pathSeparator}stephanie-$name');
    await downloadFile(url, tmp,
        onProgress: (g, t) => _set(progressLabel(label, g, t), t > 0 ? g / t : null));
    _set('Instalando…', null);
    await extractArchive(tmp, into);
    try {
      await tmp.delete();
    } catch (_) {}
  }

  void _set(String s, double? p) {
    status = s;
    progress = p;
    notifyListeners();
  }
}

// ---------------------------------------------------------------------------
// Kokoro pela biblioteca do sherpa-onnx (FFI, num isolate separado)
//
// A linha de comando do sherpa perde os acentos no Windows (lê o texto na
// página de código ANSI); pela biblioteca o texto vai em UTF-8.

class KokoroTts {
  static _KokoroWorker? _worker;

  /// Gera [text] em [out] (WAV). O modelo fica carregado entre as frases.
  static Future<void> synthesize(
      {required String dll,
      required String modelDir,
      required int speaker,
      required String text,
      required File out,
      String lang = 'pt-br',
      double speed = 1.0}) async {
    final w = _worker;
    if (w == null || w.dll != dll || w.modelDir != modelDir || w.lang != lang) {
      w?.close();
      _worker = await _KokoroWorker.start(dll, modelDir, lang);
    }
    final err = await _worker!.run(text, speaker, out.path, speed);
    if (err != null) throw StateError(err);
  }

  static void shutdown() {
    _worker?.close();
    _worker = null;
  }
}

class _KokoroWorker {
  _KokoroWorker(this.dll, this.modelDir, this.lang, this._isolate, this._send,
      this._replies);

  final String dll, modelDir, lang;
  final Isolate _isolate;
  final SendPort _send;
  final StreamIterator<dynamic> _replies;
  Future<void> _queue = Future.value();

  static Future<_KokoroWorker> start(String dll, String modelDir, String lang) async {
    final port = ReceivePort();
    final iso = await Isolate.spawn(_kokoroMain, [port.sendPort, dll, modelDir, lang]);
    final it = StreamIterator<dynamic>(port);
    await it.moveNext();
    final first = it.current;
    if (first is String) {
      port.close();
      iso.kill();
      throw StateError(first);
    }
    return _KokoroWorker(dll, modelDir, lang, iso, first as SendPort, it);
  }

  /// Uma frase por vez. Devolve a mensagem de erro, ou null.
  Future<String?> run(String text, int speaker, String out, double speed) {
    final done = Completer<String?>();
    _queue = _queue.then((_) async {
      _send.send([text, speaker, out, speed]);
      await _replies.moveNext();
      done.complete(_replies.current as String?);
    });
    return done.future;
  }

  void close() {
    _isolate.kill(priority: Isolate.immediate);
    _replies.cancel();
  }
}

/// Tamanhos e posições das estruturas do c-api.h do sherpa-onnx v1.13.8 (x64).
const _kModelConfigSize = 416, _kTtsConfigSize = 448;

void _kokoroMain(List<Object> args) {
  final reply = args[0] as SendPort;
  final dll = args[1] as String, dir = args[2] as String, lang = args[3] as String;
  final sep = Platform.pathSeparator;
  try {
    // Carrega antes o onnxruntime que está ao lado, para o Windows achá-lo.
    final libDir = File(dll).parent.path;
    for (final dep in ['onnxruntime.dll', 'onnxruntime_providers_shared.dll']) {
      if (File('$libDir$sep$dep').existsSync()) {
        DynamicLibrary.open('$libDir$sep$dep');
      }
    }
    final lib = DynamicLibrary.open(dll);
    final create = lib.lookupFunction<Pointer<Void> Function(Pointer<Uint8>),
        Pointer<Void> Function(Pointer<Uint8>)>('SherpaOnnxCreateOfflineTts');
    final generate = lib.lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, Int32, Float),
        Pointer<Void> Function(Pointer<Void>, Pointer<Utf8>, int,
            double)>('SherpaOnnxOfflineTtsGenerate');
    final destroyAudio = lib.lookupFunction<Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('SherpaOnnxDestroyOfflineTtsGeneratedAudio');
    final writeWave = lib.lookupFunction<
        Int32 Function(Pointer<Float>, Int32, Int32, Pointer<Utf8>),
        int Function(Pointer<Float>, int, int, Pointer<Utf8>)>('SherpaOnnxWriteWave');

    // As strings ficam vivas enquanto o isolate existir.
    Pointer<Utf8> s(String v) => v.toNativeUtf8();
    final cfg = calloc<Uint8>(_kTtsConfigSize);
    final data = cfg.cast<Uint8>();
    void ptr(int offset, Pointer p) =>
        Pointer<IntPtr>.fromAddress(data.address + offset).value = p.address;
    void i32(int offset, int v) =>
        Pointer<Int32>.fromAddress(data.address + offset).value = v;
    void f32(int offset, double v) =>
        Pointer<Float>.fromAddress(data.address + offset).value = v;

    final threads = (Platform.numberOfProcessors ~/ 2).clamp(1, 4);
    i32(56, threads < 1 ? 1 : threads); // model.num_threads
    i32(60, 0); // model.debug
    ptr(64, s('cpu')); // model.provider
    // model.kokoro começa em 128
    ptr(128, s('$dir${sep}model.int8.onnx'));
    ptr(136, s('$dir${sep}voices.bin'));
    ptr(144, s('$dir${sep}tokens.txt'));
    ptr(152, s('$dir${sep}espeak-ng-data'));
    f32(160, 1.0); // length_scale
    ptr(176, s('$dir${sep}lexicon-us-en.txt'));
    ptr(184, s(lang));
    assert(_kModelConfigSize == 416);
    i32(_kModelConfigSize + 8, 1); // max_num_sentences
    f32(_kModelConfigSize + 24, 0.2); // silence_scale

    final tts = create(cfg);
    if (tts.address == 0) {
      reply.send('O motor de voz não abriu o modelo Kokoro.');
      return;
    }
    final port = ReceivePort();
    reply.send(port.sendPort);
    port.listen((msg) {
      final m = msg as List;
      final text = m[0] as String, sid = m[1] as int, out = m[2] as String;
      final speed = (m[3] as num).toDouble();
      final t = text.toNativeUtf8(), o = out.toNativeUtf8();
      try {
        final audio = generate(tts, t, sid, speed);
        if (audio.address == 0) {
          reply.send('A voz Kokoro não gerou o áudio.');
          return;
        }
        final samples = Pointer<Pointer<Float>>.fromAddress(audio.address).value;
        final n = Pointer<Int32>.fromAddress(audio.address + 8).value;
        final rate = Pointer<Int32>.fromAddress(audio.address + 12).value;
        final ok = n > 0 && writeWave(samples, n, rate, o) != 0;
        destroyAudio(audio);
        reply.send(ok ? null : 'A voz Kokoro não gravou o áudio.');
      } catch (e) {
        reply.send('Erro na voz Kokoro: $e');
      } finally {
        calloc.free(t);
        calloc.free(o);
      }
    });
  } catch (e) {
    reply.send('Não consegui carregar o motor de voz: $e');
  }
}
