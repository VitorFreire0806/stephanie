import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../system/system_monitor.dart';
import '../features/features.dart';
import 'calendar_ics.dart';
import 'package:stephanie/i18n/i18n.dart';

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
    app.features.siteMonitor.addListener(checkSites);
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
            tr('O servidor {0} parou de responder ({1}).', [s.name, st.error ?? 'sem resposta']),
            AlertLevel.critical,
            cooldown: const Duration(minutes: 10));
      } else if (was == false && st.online) {
        fire('server-up:${s.id}', '${s.name} voltou',
            tr('O servidor {0} está no ar de novo.', [s.name]), AlertLevel.info,
            cooldown: const Duration(minutes: 10));
      }
      if (!st.online) continue;
      final disk = st.diskFraction, mem = st.memFraction, temp = st.temp;
      if (disk != null && disk >= diskLimit) {
        fire(
            'server-disk:${s.id}',
            tr('Disco quase cheio em {0}', [s.name]),
            tr('O disco de {0} está em {1}%.', [s.name, (disk * 100).round()]),
            AlertLevel.warning);
      }
      if (mem != null && mem >= memLimit) {
        fire(
            'server-mem:${s.id}',
            tr('Memória quase cheia em {0}', [s.name]),
            tr('A memória de {0} está em {1}%.', [s.name, (mem * 100).round()]),
            AlertLevel.warning);
      }
      if (temp != null && temp >= tempLimit) {
        fire(
            'server-temp:${s.id}',
            tr('{0} está quente', [s.name]),
            tr('A temperatura de {0} chegou a {1} °C.', [s.name, temp.round()]),
            AlertLevel.warning);
      }
    }
  }

  // ---- Sites (a cada verificação do monitor de sites)
  final _siteOnline = <String, bool>{};

  void checkSites() {
    final mon = app.features.siteMonitor;
    for (final s in app.features.sites) {
      final st = mon.statusOf(s.id);
      if (st == null) continue;
      final name = s.name.isEmpty ? s.host : s.name;
      final was = _siteOnline[s.id];
      _siteOnline[s.id] = st.online;
      if (was != false && !st.online) {
        fire('site-down:${s.id}', tr('{0} fora do ar', [name]),
            tr('O site {0} não abriu: {1}.', [s.host, st.error ?? 'sem resposta']),
            AlertLevel.critical,
            cooldown: const Duration(minutes: 30));
      } else if (was == false && st.online) {
        fire('site-up:${s.id}', '$name voltou', tr('O site {0} está no ar de novo.', [s.host]),
            AlertLevel.info,
            cooldown: const Duration(minutes: 10));
      }
      final ssl = st.sslDays;
      if (st.sslProblem != null) {
        fire('site-ssl-bad:${s.id}', tr('Certificado com problema em {0}', [name]),
            tr('O certificado de {0} está {1}.', [s.host, st.sslProblem]), AlertLevel.critical,
            cooldown: const Duration(hours: 12));
      } else if (ssl != null && ssl <= 14) {
        fire('site-ssl:${s.id}', tr('Certificado de {0} vence em {1} dias', [name, ssl]),
            tr('Renove o certificado SSL de {0}.', [s.host]),
            ssl <= 3 ? AlertLevel.critical : AlertLevel.warning,
            cooldown: const Duration(hours: 24));
      }
      final dom = st.domainDays;
      if (dom != null && dom <= 30) {
        fire('site-domain:${s.id}', tr('Domínio de {0} vence em {1} dias', [name, dom]),
            tr('Renove o domínio de {0} no registrador.', [s.host]),
            dom <= 7 ? AlertLevel.critical : AlertLevel.warning,
            cooldown: const Duration(hours: 24));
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
            tr('Disco do computador quase cheio'),
            tr('O disco {0} está em {1}%.', [s.diskLabel ?? '', (s.diskUsed! / s.diskTotal! * 100).round()]),
            AlertLevel.warning,
            cooldown: const Duration(hours: 6));
      }
      if (s.battery != null && s.battery! <= 15 && s.charging == false) {
        fire(
            'pc-battery',
            tr('Bateria baixa'),
            tr('A bateria está em {0}%. Ligue o carregador.', [s.battery]),
            AlertLevel.warning,
            cooldown: const Duration(minutes: 30));
      }
      if (s.tempC != null && s.tempC! >= 90) {
        fire(
            'pc-temp',
            tr('Computador muito quente'),
            tr('A temperatura chegou a {0} °C.', [s.tempC!.round()]),
            AlertLevel.warning);
      }
    } catch (_) {}
  }

  // ---- Agenda: compromisso em até 10 minutos
  Future<void> _checkAgenda() async {
    if (app.calendars.isEmpty && app.features.agenda.events.isEmpty) return;
    final now = DateTime.now();
    final stale = _eventsLoaded == null ||
        now.difference(_eventsLoaded!) > const Duration(minutes: 15) ||
        _eventsLoaded!.day != now.day;
    if (stale) {
      _todayEvents = await agendaForDay(app, now);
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
                ? tr('Começando agora: {0}', [e.title])
                : tr('Em {0} minutos: {1}', [mins, e.title]),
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
    app.features.siteMonitor.removeListener(checkSites);
    super.dispose();
  }
}
