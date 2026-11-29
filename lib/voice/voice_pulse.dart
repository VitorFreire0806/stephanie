import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Volume da voz para a rede pulsar (0 a 1).
///
/// Quando a pessoa fala, usa o nível do microfone. Quando a assistente fala,
/// gera um ritmo de sílabas (o áudio sai pelo player do sistema, que não
/// informa o volume).
class VoicePulse extends ValueNotifier<double> {
  VoicePulse({required this.micLevel, required this.listening, required this.speaking}) : super(0) {
    micLevel.addListener(_update);
    speaking.addListener(_onSpeaking);
  }

  final ValueListenable<double> micLevel;
  final bool Function() listening;
  final ValueListenable<bool> speaking;

  Timer? _timer;
  final _rnd = math.Random();
  double _t = 0;

  void _update() {
    if (speaking.value) return;
    value = listening() ? (micLevel.value * 3.5).clamp(0.0, 1.0) : 0;
  }

  void _onSpeaking() {
    _timer?.cancel();
    if (!speaking.value) {
      value = 0;
      return;
    }
    _timer = Timer.periodic(const Duration(milliseconds: 70), (_) {
      _t += 0.07;
      // Sílabas de ~4 por segundo, com pausas curtas de vez em quando.
      final syllable = math.pow(math.sin(_t * math.pi * 4).abs(), 0.6).toDouble();
      final pause = math.sin(_t * 0.9) > 0.85 ? 0.25 : 1.0;
      value = (0.25 + 0.6 * syllable * pause + 0.15 * _rnd.nextDouble()).clamp(0.0, 1.0);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    micLevel.removeListener(_update);
    speaking.removeListener(_onSpeaking);
    super.dispose();
  }
}
