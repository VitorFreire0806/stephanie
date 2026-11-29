import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

/// Grava o microfone em PCM 16 kHz mono e entrega cada fala completa
/// (do começo da voz até ~1 s de silêncio) como um arquivo WAV.
///
/// No Windows usa a API waveIn por FFI; no Linux, o `parec` (PulseAudio /
/// PipeWire) ou o `arecord` (ALSA). Não precisa de plugins.
class MicRecorder {
  MicRecorder({this.onUtterance, this.onError, this.onChunk});

  static bool get supported => Platform.isWindows || Platform.isLinux;

  static const sampleRate = 16000;
  static const _chunkMs = 100;
  static const _chunkBytes = sampleRate * 2 * _chunkMs ~/ 1000;
  static const _buffers = 6;

  /// Chamado com o WAV de cada fala detectada.
  final void Function(Uint8List wav)? onUtterance;
  final void Function(String message)? onError;

  /// Cada bloco de áudio cru (PCM 16 bits), antes da detecção de fala.
  final void Function(Uint8List pcm)? onChunk;

  /// Volume atual do microfone, 0 a 1.
  final level = ValueNotifier<double>(0);

  /// true enquanto a pessoa está falando.
  final speaking = ValueNotifier<bool>(false);

  /// Enquanto pausado, o áudio é descartado (ex.: enquanto a assistente fala).
  bool paused = false;

  _WaveIn? _dev;
  Timer? _poll;
  Process? _linux;
  final _pending = BytesBuilder();

  // Detecção de voz.
  double _noise = 300;
  final _preroll = <Uint8List>[];
  BytesBuilder? _speech;
  int _silentMs = 0;
  int _speechMs = 0;

  bool get isRunning => _dev != null || _linux != null;

  /// Abre o microfone. No Linux é assíncrono por baixo, mas erros de
  /// início chegam por [onError].
  void start() {
    if (isRunning) return;
    if (Platform.isWindows) {
      _dev = _WaveIn.open(sampleRate, _chunkBytes, _buffers);
      _poll = Timer.periodic(const Duration(milliseconds: 30), (_) => _drain());
    } else if (Platform.isLinux) {
      _startLinux();
    } else {
      throw UnsupportedError('Microfone ainda não disponível neste sistema.');
    }
  }

  /// Gravadores de linha de comando, em ordem de preferência.
  static const linuxRecorders = <(String, List<String>)>[
    (
      'parec',
      [
        '--raw',
        '--format=s16le',
        '--rate=16000',
        '--channels=1',
        '--latency-msec=50'
      ]
    ),
    ('arecord', ['-q', '-f', 'S16_LE', '-r', '16000', '-c', '1', '-t', 'raw']),
  ];

  Future<void> _startLinux() async {
    for (final (cmd, args) in linuxRecorders) {
      try {
        final p = await Process.start(cmd, args);
        _linux = p;
        p.stderr.drain<void>();
        p.stdout.listen((data) {
          _pending.add(data);
          while (_pending.length >= _chunkBytes) {
            final all = _pending.takeBytes();
            _process(Uint8List.fromList(all.sublist(0, _chunkBytes)));
            _pending.add(all.sublist(_chunkBytes));
          }
        });
        p.exitCode.then((code) {
          if (identical(_linux, p) && code != 0) {
            _linux = null;
            onError?.call(
                'O gravador "$cmd" parou (código $code). Confira o microfone.');
          }
        });
        return;
      } on ProcessException {
        continue; // programa não instalado: tenta o próximo
      }
    }
    onError?.call(
        'Instale o pulseaudio-utils (parec) ou o alsa-utils (arecord) para usar o microfone.');
  }

  void stop() {
    _poll?.cancel();
    _poll = null;
    _dev?.close();
    _dev = null;
    final linux = _linux;
    _linux = null;
    linux?.kill();
    _pending.clear();
    _resetSpeech();
    level.value = 0;
  }

  void dispose() {
    stop();
    level.dispose();
    speaking.dispose();
  }

  void _drain() {
    final dev = _dev;
    if (dev == null) return;
    try {
      for (final chunk in dev.takeReady()) {
        _process(chunk);
      }
    } catch (e) {
      stop();
      onError?.call('Falha no microfone: $e');
    }
  }

  void _process(Uint8List chunk) {
    onChunk?.call(chunk);
    final samples =
        chunk.buffer.asInt16List(chunk.offsetInBytes, chunk.lengthInBytes ~/ 2);
    var sum = 0.0;
    for (final s in samples) {
      sum += s * s;
    }
    final rms = samples.isEmpty ? 0.0 : math.sqrt(sum / samples.length);
    level.value = (rms / 6000).clamp(0.0, 1.0);

    if (paused) {
      _resetSpeech();
      return;
    }

    // Limiar acima do ruído de fundo, que se ajusta devagar.
    final threshold = math.max(_noise * 3.0, 450.0);
    final loud = rms > threshold;

    if (_speech == null) {
      if (!loud) _noise = _noise * 0.95 + rms * 0.05;
      _preroll.add(chunk);
      if (_preroll.length > 4) _preroll.removeAt(0);
      if (loud) {
        _speech = BytesBuilder();
        for (final c in _preroll) {
          _speech!.add(c);
        }
        _preroll.clear();
        _silentMs = 0;
        _speechMs = _chunkMs;
        speaking.value = true;
      }
      return;
    }

    _speech!.add(chunk);
    _speechMs += _chunkMs;
    _silentMs = loud ? 0 : _silentMs + _chunkMs;

    final ended = _silentMs >= 1000;
    final tooLong = _speechMs >= 30000;
    if (ended || tooLong) {
      final pcm = _speech!.takeBytes();
      final voiced = _speechMs - _silentMs;
      _resetSpeech();
      // Ignora estalos e ruídos curtos.
      if (voiced >= 400) onUtterance?.call(wavFromPcm16(pcm, sampleRate));
    }
  }

  void _resetSpeech() {
    _speech = null;
    _preroll.clear();
    _silentMs = 0;
    _speechMs = 0;
    if (speaking.value) speaking.value = false;
  }
}

/// Monta um WAV a partir de PCM 16 bits mono.
Uint8List wavFromPcm16(Uint8List pcm, int rate) {
  final h = ByteData(44);
  void str(int o, String s) {
    for (var i = 0; i < 4; i++) {
      h.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  h.setUint32(4, 36 + pcm.length, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little);
  h.setUint16(22, 1, Endian.little);
  h.setUint32(24, rate, Endian.little);
  h.setUint32(28, rate * 2, Endian.little);
  h.setUint16(32, 2, Endian.little);
  h.setUint16(34, 16, Endian.little);
  str(36, 'data');
  h.setUint32(40, pcm.length, Endian.little);
  return (BytesBuilder()
        ..add(h.buffer.asUint8List())
        ..add(pcm))
      .takeBytes();
}

// ---------------------------------------------------------------------------
// waveIn (winmm.dll)

@Packed(1)
final class _WaveFormatEx extends Struct {
  @Uint16()
  external int formatTag;
  @Uint16()
  external int channels;
  @Uint32()
  external int samplesPerSec;
  @Uint32()
  external int avgBytesPerSec;
  @Uint16()
  external int blockAlign;
  @Uint16()
  external int bitsPerSample;
  @Uint16()
  external int cbSize;
}

final class _WaveHdr extends Struct {
  external Pointer<Uint8> data;
  @Uint32()
  external int bufferLength;
  @Uint32()
  external int bytesRecorded;
  @IntPtr()
  external int user;
  @Uint32()
  external int flags;
  @Uint32()
  external int loops;
  external Pointer<Void> next;
  @IntPtr()
  external int reserved;
}

typedef _OpenC = Uint32 Function(
    Pointer<IntPtr>, Uint32, Pointer<_WaveFormatEx>, IntPtr, IntPtr, Uint32);
typedef _OpenD = int Function(
    Pointer<IntPtr>, int, Pointer<_WaveFormatEx>, int, int, int);
typedef _HdrC = Uint32 Function(IntPtr, Pointer<_WaveHdr>, Uint32);
typedef _HdrD = int Function(int, Pointer<_WaveHdr>, int);
typedef _DevC = Uint32 Function(IntPtr);
typedef _DevD = int Function(int);

class _WaveIn {
  _WaveIn._(this._handle, this._headers);

  static final _lib = DynamicLibrary.open('winmm.dll');
  static final _open = _lib.lookupFunction<_OpenC, _OpenD>('waveInOpen');
  static final _prepare =
      _lib.lookupFunction<_HdrC, _HdrD>('waveInPrepareHeader');
  static final _unprepare =
      _lib.lookupFunction<_HdrC, _HdrD>('waveInUnprepareHeader');
  static final _add = _lib.lookupFunction<_HdrC, _HdrD>('waveInAddBuffer');
  static final _start = _lib.lookupFunction<_DevC, _DevD>('waveInStart');
  static final _reset = _lib.lookupFunction<_DevC, _DevD>('waveInReset');
  static final _close = _lib.lookupFunction<_DevC, _DevD>('waveInClose');

  static const _waveMapper = 0xFFFFFFFF;
  static const _whdrDone = 0x1;

  final int _handle;
  final List<Pointer<_WaveHdr>> _headers;
  int _next = 0;

  static _WaveIn open(int rate, int chunkBytes, int count) {
    final fmt = calloc<_WaveFormatEx>()
      ..ref.formatTag = 1 // PCM
      ..ref.channels = 1
      ..ref.samplesPerSec = rate
      ..ref.avgBytesPerSec = rate * 2
      ..ref.blockAlign = 2
      ..ref.bitsPerSample = 16
      ..ref.cbSize = 0;
    final handle = calloc<IntPtr>();
    try {
      var r = _open(handle, _waveMapper, fmt, 0, 0, 0);
      if (r != 0) {
        // Às vezes o driver recusa na primeira tentativa: tenta mais uma vez.
        sleep(const Duration(milliseconds: 250));
        r = _open(handle, _waveMapper, fmt, 0, 0, 0);
      }
      if (r != 0) {
        throw StateError(switch (r) {
          2 || 6 => 'nenhum microfone encontrado',
          4 => 'o microfone está em uso por outro programa',
          32 =>
            'o Windows recusou o formato de áudio (código 32). Tente de novo.',
          _ => 'o Windows não liberou o microfone (código $r). Confira em '
              'Configurações do Windows > Privacidade > Microfone.',
        });
      }
      final h = handle.value;
      final headers = <Pointer<_WaveHdr>>[];
      for (var i = 0; i < count; i++) {
        final hdr = calloc<_WaveHdr>()
          ..ref.data = calloc<Uint8>(chunkBytes)
          ..ref.bufferLength = chunkBytes;
        _prepare(h, hdr, sizeOf<_WaveHdr>());
        _add(h, hdr, sizeOf<_WaveHdr>());
        headers.add(hdr);
      }
      _start(h);
      return _WaveIn._(h, headers);
    } finally {
      calloc.free(fmt);
      calloc.free(handle);
    }
  }

  /// Blocos já gravados, na ordem; cada um volta para a fila do driver.
  List<Uint8List> takeReady() {
    final out = <Uint8List>[];
    while (true) {
      final hdr = _headers[_next];
      if (hdr.ref.flags & _whdrDone == 0) break;
      final n = hdr.ref.bytesRecorded;
      out.add(Uint8List.fromList(hdr.ref.data.asTypedList(n)));
      hdr.ref.bytesRecorded = 0;
      hdr.ref.flags &= ~_whdrDone;
      _add(_handle, hdr, sizeOf<_WaveHdr>());
      _next = (_next + 1) % _headers.length;
    }
    return out;
  }

  void close() {
    _reset(_handle);
    for (final hdr in _headers) {
      _unprepare(_handle, hdr, sizeOf<_WaveHdr>());
      calloc.free(hdr.ref.data);
      calloc.free(hdr);
    }
    _close(_handle);
  }
}
