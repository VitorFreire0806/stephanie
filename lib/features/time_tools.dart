import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Relógios mundiais, cronômetro e timer do card "Tempo".
///
/// Os fusos vêm da base IANA (pacote timezone), então o horário de verão de
/// cada lugar já está certo.

bool _tzReady = false;
void ensureTimeZones() {
  if (_tzReady) return;
  tzdata.initializeTimeZones();
  _tzReady = true;
}

/// Cidades sugeridas no "Adicionar relógio" (a busca acha qualquer fuso).
const kSuggestedZones = [
  'America/Sao_Paulo', 'Europe/Lisbon', 'America/New_York', 'Europe/London', 'Europe/Paris',
  'Europe/Madrid', 'Europe/Berlin', 'Europe/Rome', 'Europe/Kyiv', 'Europe/Moscow', 'Asia/Tokyo',
  'Asia/Shanghai', 'Asia/Dubai', 'Asia/Kolkata', 'Asia/Singapore', 'Australia/Sydney',
  'America/Los_Angeles', 'America/Chicago', 'America/Mexico_City', 'America/Bogota',
  'America/Argentina/Buenos_Aires', 'America/Santiago', 'America/Manaus', 'Africa/Luanda',
  'Africa/Maputo', 'Africa/Johannesburg', 'Atlantic/Azores', 'Atlantic/Madeira', 'Pacific/Auckland',
];

const _accents = {
  'Sao Paulo': 'São Paulo',
  'Bogota': 'Bogotá',
  'Kyiv': 'Kyiv',
  'Mexico City': 'Mexico City',
};

/// "America/Sao_Paulo" -> "São Paulo".
String zoneCity(String zone) {
  final c = zone.split('/').last.replaceAll('_', ' ');
  return _accents[c] ?? c;
}

/// Hora de agora no fuso (null se o fuso não existir).
DateTime? nowIn(String zone, {DateTime? at}) {
  ensureTimeZones();
  try {
    final loc = tz.getLocation(zone);
    return tz.TZDateTime.from(at ?? DateTime.now(), loc);
  } catch (_) {
    return null;
  }
}

/// Diferença para a hora local: "+4 h", "−3 h", "+5h30" ou "" (mesma hora).
String offsetLabel(String zone, {DateTime? at}) {
  ensureTimeZones();
  final now = at ?? DateTime.now();
  try {
    final there = tz.TZDateTime.from(now, tz.getLocation(zone)).timeZoneOffset;
    final diff = there - now.timeZoneOffset;
    if (diff == Duration.zero) return '';
    final sign = diff.isNegative ? '−' : '+';
    final m = diff.inMinutes.abs();
    final h = m ~/ 60, r = m % 60;
    return r == 0 ? '$sign$h h' : '$sign${h}h${r.toString().padLeft(2, '0')}';
  } catch (_) {
    return '';
  }
}

/// Todos os fusos da base que combinam com a busca (pela cidade ou pelo nome).
List<String> searchZones(String query) {
  ensureTimeZones();
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return kSuggestedZones;
  final out = <String>[];
  for (final z in tz.timeZoneDatabase.locations.keys) {
    if (!z.contains('/') || z.startsWith('Etc/')) continue;
    if (zoneCity(z).toLowerCase().contains(q) || z.toLowerCase().contains(q)) out.add(z);
  }
  out.sort((a, b) => zoneCity(a).compareTo(zoneCity(b)));
  return out.take(60).toList();
}

String two(int v) => v.toString().padLeft(2, '0');

/// "01:02:03" ou "02:03" (sem as horas quando é menos de uma hora).
String formatDuration(Duration d, {bool tenths = false}) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  final base = h > 0 ? '${two(h)}:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  return tenths ? '$base.${(d.inMilliseconds % 1000) ~/ 100}' : base;
}

/// Cronômetro e timer. Ficam no app (não no card), então continuam contando
/// mesmo com o card escondido ou a janela no modo mini.
class FocusTimers extends ChangeNotifier {
  FocusTimers({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  final DateTime Function() _clock;

  /// Chamado quando o timer chega a zero.
  VoidCallback? onTimerDone;

  // ---- Cronômetro
  Duration _swBefore = Duration.zero;
  DateTime? _swStart;
  bool get stopwatchRunning => _swStart != null;
  Duration get stopwatch => _swBefore + (_swStart == null ? Duration.zero : _clock().difference(_swStart!));

  void toggleStopwatch() {
    if (_swStart == null) {
      _swStart = _clock();
    } else {
      _swBefore = stopwatch;
      _swStart = null;
    }
    _sync();
  }

  void resetStopwatch() {
    _swBefore = Duration.zero;
    _swStart = null;
    _sync();
  }

  // ---- Timer
  Duration timerLength = const Duration(minutes: 25);
  Duration _left = const Duration(minutes: 25);
  DateTime? _timerEnd;
  bool get timerRunning => _timerEnd != null;
  Duration get timerLeft {
    if (_timerEnd == null) return _left;
    final d = _timerEnd!.difference(_clock());
    return d.isNegative ? Duration.zero : d;
  }

  /// Escolhe a duração (só com o timer parado).
  void setTimer(Duration d) {
    if (timerRunning) return;
    timerLength = d;
    _left = d;
    notifyListeners();
  }

  void toggleTimer() {
    if (_timerEnd == null) {
      if (_left <= Duration.zero) _left = timerLength;
      _timerEnd = _clock().add(_left);
    } else {
      _left = timerLeft;
      _timerEnd = null;
    }
    _sync();
  }

  void resetTimer() {
    _timerEnd = null;
    _left = timerLength;
    _sync();
  }

  // ---- Tique-taque só enquanto algo está rodando
  Timer? _tick;
  void _sync() {
    final running = stopwatchRunning || timerRunning;
    if (running && _tick == null) {
      _tick = Timer.periodic(const Duration(milliseconds: 100), (_) => tick());
    } else if (!running) {
      _tick?.cancel();
      _tick = null;
    }
    notifyListeners();
  }

  /// Avança o relógio (o Timer chama sozinho; os testes chamam direto).
  void tick() {
    if (_timerEnd != null && !_clock().isBefore(_timerEnd!)) {
      _timerEnd = null;
      _left = Duration.zero;
      onTimerDone?.call();
      _sync();
      return;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }
}
