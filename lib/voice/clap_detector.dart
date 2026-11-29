import 'dart:math' as math;
import 'dart:typed_data';

enum TransientKind { clap, snap }

/// Um som curto e forte detectado (palma ou estalo de dedo).
class TransientEvent {
  const TransientEvent(this.kind, this.timeMs, this.level, this.brightness);

  final TransientKind kind;

  /// Momento, em ms desde o início da escuta.
  final int timeMs;

  /// Volume do pico (RMS, 0 a 32767).
  final double level;

  /// Quanto da energia está nos agudos (estalo ≈ alto, palma ≈ médio).
  final double brightness;
}

/// Detecta palmas e estalos de dedo no áudio do microfone (16 kHz, mono)
/// e avisa quando aparecem dois seguidos — o sinal para acordar a assistente.
///
/// Um transiente é um pico que sobe de repente (muito acima do ruído e do
/// quadro anterior) e some em menos de ~80 ms. Fala e música duram mais e
/// são descartadas. A "brilho" (energia da derivada / energia do sinal)
/// separa o estalo, mais agudo, da palma.
class ClapDetector {
  ClapDetector({
    this.sampleRate = 16000,
    this.sensitivity = 0.5,
    this.acceptClaps = true,
    this.acceptSnaps = true,
    this.onEvent,
    this.onDouble,
  });

  final int sampleRate;

  /// 0 = pouco sensível (só sons fortes), 1 = muito sensível.
  double sensitivity;
  bool acceptClaps;
  bool acceptSnaps;

  /// Cada palma/estalo detectado (útil para calibrar).
  void Function(TransientEvent e)? onEvent;

  /// Dois seguidos do tipo aceito.
  void Function(TransientKind kind)? onDouble;

  static const _frameMs = 10;
  static const snapBrightness = 1.15;
  static const _minGapMs = 150, _maxGapMs = 900, _refractoryMs = 1500;

  int get _frame => sampleRate * _frameMs ~/ 1000;

  double _noise = 200;
  double _prevRms = 0;
  int _timeMs = 0;
  int _lastDoubleMs = -100000;

  // Transiente em andamento.
  bool _inPeak = false;
  int _peakStartMs = 0;
  double _peak = 0;
  double _peakBright = 0;
  int _loudFrames = 0;

  TransientEvent? _pending;
  final _carry = <int>[];

  void reset() {
    _inPeak = false;
    _pending = null;
    _carry.clear();
  }

  /// Entrega mais amostras do microfone.
  void feed(Int16List samples) {
    var i = 0;
    // Completa um quadro que sobrou da chamada anterior.
    if (_carry.isNotEmpty) {
      while (_carry.length < _frame && i < samples.length) {
        _carry.add(samples[i++]);
      }
      if (_carry.length == _frame) {
        _processFrame(Int16List.fromList(_carry));
        _carry.clear();
      }
    }
    while (i + _frame <= samples.length) {
      _processFrame(Int16List.sublistView(samples, i, i + _frame));
      i += _frame;
    }
    while (i < samples.length) {
      _carry.add(samples[i++]);
    }
  }

  void _processFrame(Int16List f) {
    var energy = 0.0, diff = 0.0;
    for (var k = 0; k < f.length; k++) {
      final x = f[k].toDouble();
      energy += x * x;
      if (k > 0) {
        final d = x - f[k - 1];
        diff += d * d;
      }
    }
    final rms = math.sqrt(energy / f.length);
    final bright = energy == 0 ? 0.0 : diff / energy;
    _timeMs += _frameMs;

    // Sensibilidade: limiar entre 3x e 12x o ruído de fundo.
    final factor = 12 - 9 * sensitivity.clamp(0.0, 1.0);
    final threshold = math.max(_noise * factor, 900 + 2600 * (1 - sensitivity));

    if (!_inPeak) {
      if (rms > threshold && rms > _prevRms * 2.5) {
        _inPeak = true;
        _peakStartMs = _timeMs;
        _peak = rms;
        _peakBright = bright;
        _loudFrames = 1;
      } else {
        // Ruído de fundo se adapta devagar (só em quadros calmos).
        if (rms < threshold) _noise = _noise * 0.97 + rms * 0.03;
      }
    } else {
      if (rms > _peak) {
        _peak = rms;
        _peakBright = math.max(_peakBright, bright);
      }
      if (rms > _peak * 0.3) _loudFrames++;
      final dur = _timeMs - _peakStartMs;
      if (rms < _peak * 0.3 || dur > 120) {
        _inPeak = false;
        // Curto = palma/estalo; longo = fala, música, batida contínua.
        if (_loudFrames <= 8) {
          final kind = _peakBright >= snapBrightness
              ? TransientKind.snap
              : TransientKind.clap;
          _emit(TransientEvent(kind, _peakStartMs, _peak, _peakBright));
        }
      }
    }
    _prevRms = rms;
  }

  bool _accepts(TransientKind k) =>
      k == TransientKind.clap ? acceptClaps : acceptSnaps;

  void _emit(TransientEvent e) {
    onEvent?.call(e);
    if (!_accepts(e.kind)) {
      _pending = null;
      return;
    }
    final p = _pending;
    if (p != null && p.kind == e.kind) {
      final gap = e.timeMs - p.timeMs;
      if (gap >= _minGapMs &&
          gap <= _maxGapMs &&
          e.timeMs - _lastDoubleMs > _refractoryMs) {
        _lastDoubleMs = e.timeMs;
        _pending = null;
        onDouble?.call(e.kind);
        return;
      }
    }
    _pending = e;
  }
}
