import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../system/system_monitor.dart';
import 'calendar_ics.dart';

enum AlertLevel { info, warning, critical }

class AppAlert {
  AppAlert(this.key, this.title, this.detail, this.level)
      : time = DateTime.now();

  /// Identifica o tipo + alvo (ex.: "server-down:abc"), para não repetir.
  final String key;
  final String title;
  final String detail;
  final AlertLevel level;
  final DateTime time;
}

/// Avisa sem a pessoa perguntar: servidor caiu ou voltou, disco cheio,
/// temperatura alta, bateria baixa e compromisso chegando.
class AlertCenter extends ChangeNotifier {
  AlertCenter(this.app);

  final AppController app;

  /// Mais recentes primeiro (até 50).
  final alerts = <AppAlert>[];
  int unread = 0;

  /// Chamado a cada alerta novo (a tela mostra e, se ligado, fala).
  void Function(AppAlert alert)? onAlert;

  final _lastFired = <String, DateTime>{};
  final _serverOnline = <String, bool>{};
  final _announcedEvents = <String>{};
  List<AgendaEvent> _todayEvents = [];
  DateTime? _eventsLoaded;
  Timer? _timer;
  SystemMonitor? _pc;

  static const diskLimit = 0.90;
  static const memLimit = 0.95;
  static const tempLimit = 80.0;

  void start() {
    if (_timer != null) return;
    app.serverMonitor.addListener(checkServers);
    _pc = SystemMonitor();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _tick());
    Future<void>.delayed(const Duration(seconds: 20), _tick);
  }

  Future<void> _tick() async {
    if (!app.alertsEnabled) return;
    await _checkPc();
    await _checkAgenda();
  }

  /// Dispara um alerta, respeitando o intervalo mínimo entre repetições.
  void fire(String key, String title, String detail, AlertLevel level,
      {Duration cooldown = const Duration(hours: 1)}) {
    if (!app.alertsEnabled) return;
    final last = _lastFired[key];
    if (last != null && DateTime.now().difference(last) < cooldown) return;
    _lastFired[key] = DateTime.now();
    final a = AppAlert(key, title, detail, level);
    alerts.insert(0, a);
    if (alerts.length > 50) alerts.removeLast();
    unread++;
    notifyListeners();
    onAlert?.call(a);
  }

  void markRead() {
    unread = 0;
    notifyListeners();
  }

  void clearAll() {
    alerts.clear();
    unread = 0;
    notifyListeners();
  }

  // ---- Servidores (a cada leitura do monitor)
  void checkServers() {
    final mon = app.serverMonitor;
    for (final s in app.servers) {
      final st = mon.statusOf(s.id);
      if (st == null) continue;
      final was = _serverOnline[s.id];
      _serverOnline[s.id] = st.online;
      if (was == true && !st.online) {
        fire(
            'server-down:${s.id}',
            '${s.name} caiu',
            'O servidor ${s.name} parou de responder (${st.error ?? 'sem resposta'}).',
            AlertLevel.critical,
            cooldown: const Duration(minutes: 10));
      } else if (was == false && st.online) {
        fire('server-up:${s.id}', '${s.name} voltou',
            'O servidor ${s.name} está no ar de novo.', AlertLevel.info,
            cooldown: const Duration(minutes: 10));
      }
      if (!st.online) continue;
      final disk = st.diskFraction, mem = st.memFraction, temp = st.temp;
      if (disk != null && disk >= diskLimit) {
        fire(
            'server-disk:${s.id}',
            'Disco quase cheio em ${s.name}',
            'O disco de ${s.name} está em ${(disk * 100).round()}%.',
            AlertLevel.warning);
      }
      if (mem != null && mem >= memLimit) {
        fire(
            'server-mem:${s.id}',
            'Memória quase cheia em ${s.name}',
            'A memória de ${s.name} está em ${(mem * 100).round()}%.',
            AlertLevel.warning);
      }
      if (temp != null && temp >= tempLimit) {
        fire(
            'server-temp:${s.id}',
            '${s.name} está quente',
            'A temperatura de ${s.name} chegou a ${temp.round()} °C.',
            AlertLevel.warning);
      }
    }
  }

  // ---- Este computador
  Future<void> _checkPc() async {
    final pc = _pc;
    if (pc == null) return;
    try {
      final s = await pc.sample();
      if (s.diskTotal != null &&
          s.diskUsed != null &&
          s.diskUsed! / s.diskTotal! >= diskLimit) {
        fire(
            'pc-disk',
            'Disco do computador quase cheio',
            'O disco ${s.diskLabel ?? ''} está em ${(s.diskUsed! / s.diskTotal! * 100).round()}%.',
            AlertLevel.warning,
            cooldown: const Duration(hours: 6));
      }
      if (s.battery != null && s.battery! <= 15 && s.charging == false) {
        fire(
            'pc-battery',
            'Bateria baixa',
            'A bateria está em ${s.battery}%. Ligue o carregador.',
            AlertLevel.warning,
            cooldown: const Duration(minutes: 30));
      }
      if (s.tempC != null && s.tempC! >= 90) {
        fire(
            'pc-temp',
            'Computador muito quente',
            'A temperatura chegou a ${s.tempC!.round()} °C.',
            AlertLevel.warning);
      }
    } catch (_) {}
  }

  // ---- Agenda: compromisso em até 10 minutos
  Future<void> _checkAgenda() async {
    if (app.calendars.isEmpty) return;
    final now = DateTime.now();
    final stale = _eventsLoaded == null ||
        now.difference(_eventsLoaded!) > const Duration(minutes: 15) ||
        _eventsLoaded!.day != now.day;
    if (stale) {
      final all = <AgendaEvent>[];
      for (final c in app.calendars) {
        try {
          all.addAll(await fetchEventsForDay(c, now));
        } catch (_) {}
      }
      _todayEvents = all;
      _eventsLoaded = now;
    }
    for (final e in _todayEvents) {
      if (e.allDay) continue;
      final mins = e.start.difference(now).inMinutes;
      final id = '${e.title}@${e.start.toIso8601String()}';
      if (mins >= 0 && mins <= 10 && _announcedEvents.add(id)) {
        String two(int v) => v.toString().padLeft(2, '0');
        fire(
            'event:$id',
            mins <= 1
                ? 'Começando agora: ${e.title}'
                : 'Em $mins minutos: ${e.title}',
            '${e.title} às ${two(e.start.hour)}:${two(e.start.minute)} (${e.calendar.name}).',
            AlertLevel.info,
            cooldown: const Duration(days: 1));
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    app.serverMonitor.removeListener(checkServers);
    super.dispose();
  }
}
