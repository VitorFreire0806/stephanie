import 'dart:async';
import 'dart:convert';

import '../app_state.dart';
import '../services/calendar_ics.dart';
import '../system/desktop_shell.dart';
import '../system/system_monitor.dart';
import '../widgets/desktop_widgets.dart';
import 'agenda.dart';

/// O lado do app: liga e desliga a janela dos widgets, manda os dados e
/// executa o que a pessoa faz neles.
class DesktopWidgetsHost {
  DesktopWidgetsHost(this.app);
  final AppController app;

  bool _running = false;
  SystemMonitor? _monitor;
  Timer? _pcTimer, _agendaTimer;
  PcSnapshot? _pc;
  List<AgendaEvent> _agenda = const [];
  String _sent = '', _calendars = '';
  bool _queued = false;
  int? _timerEnd;

  /// Confere se a janela deve estar aberta (depois de ligar, desligar ou abrir o app).
  Future<void> sync() async {
    if (!DesktopShell.supported || !app.live) return;
    final want = app.desktopWidgetsOn && app.desktopWidgets.isNotEmpty;
    if (want && !_running) {
      _running = true;
      _sent = '';
      DesktopShell.onWidgetAction = _action;
      app.addListener(_queue);
      app.focusTimers.addListener(_queue);
      _monitor = SystemMonitor();
      _pcTimer = Timer.periodic(const Duration(seconds: 3), (_) => _readPc());
      _agendaTimer = Timer.periodic(const Duration(minutes: 10), (_) => _readAgenda());
      _send();
      await DesktopShell.setWidgets(true);
      unawaited(_readPc());
      unawaited(_readAgenda());
    } else if (!want && _running) {
      stop();
      await DesktopShell.setWidgets(false);
    }
  }

  void stop() {
    if (!_running) return;
    _running = false;
    app.removeListener(_queue);
    app.focusTimers.removeListener(_queue);
    _pcTimer?.cancel();
    _agendaTimer?.cancel();
    _monitor?.dispose();
    _monitor = null;
  }

  Future<void> _readPc() async {
    if (!app.desktopWidgets.containsKey(DesktopWidgetKind.pc)) return;
    final s = await _monitor?.sample();
    if (!_running || s == null) return;
    _pc = s;
    _queue();
  }

  Future<void> _readAgenda() async {
    if (!app.desktopWidgets.containsKey(DesktopWidgetKind.agenda)) return;
    _calendars = _calendarKey();
    final list = await agendaForDay(app, DateTime.now());
    if (!_running) return;
    _agenda = list;
    _queue();
  }

  String _calendarKey() =>
      '${DateTime.now().day}|${app.desktopWidgets.containsKey(DesktopWidgetKind.agenda)}|${app.features.agenda.events.length}|${app.calendars.map((c) => '${c.id}${c.url}').join(';')}';

  // O timer avisa 10 vezes por segundo: junta tudo num envio só.
  void _queue() {
    if (_queued || !_running) return;
    _queued = true;
    Timer(const Duration(milliseconds: 120), () {
      _queued = false;
      if (!_running) return;
      if (_calendars.isNotEmpty && _calendars != _calendarKey()) _readAgenda();
      _send();
    });
  }

  void _send() {
    final s = jsonEncode(data());
    if (s == _sent) return;
    _sent = s;
    DesktopShell.sendWidgets(s);
  }

  Map<String, dynamic> data() {
    int? pct(int? a, int? b) => a == null || b == null || b == 0 ? null : (a / b * 100).round();
    final t = app.focusTimers;
    // A hora do fim só é calculada quando o timer começa, senão mudaria a cada envio.
    if (!t.timerRunning) {
      _timerEnd = null;
    } else {
      _timerEnd ??= DateTime.now().add(t.timerLeft).millisecondsSinceEpoch;
    }
    return {
      'lang': app.language.name,
      'palette': WidgetBoardData.paletteJson(app.palette),
      'items': [
        for (final e in app.desktopWidgets.entries)
          {'k': e.key.name, if (e.value != null) 'x': e.value!.dx, if (e.value != null) 'y': e.value!.dy},
      ],
      'zones': app.worldClocks,
      'tasks': [for (final t in app.tasks) t.toJson()],
      'hasCalendar': app.calendars.isNotEmpty,
      'agenda': [
        for (final e in _agenda) {'title': e.title, 'at': e.start.millisecondsSinceEpoch, 'allDay': e.allDay},
      ],
      'pc': {
        'cpu': _pc?.cpu?.round(),
        'mem': pct(_pc?.memUsed, _pc?.memTotal),
        'disk': pct(_pc?.diskUsed, _pc?.diskTotal),
        'battery': _pc?.battery,
        'temp': _pc?.tempC?.round(),
      },
      'focus': {
        'running': t.timerRunning,
        'length': t.timerLength.inMilliseconds,
        if (t.timerRunning) 'end': _timerEnd else 'left': t.timerLeft.inMilliseconds,
      },
    };
  }

  void _action(String s) {
    final Map<String, dynamic> a;
    try {
      a = jsonDecode(s) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    handle(a);
  }

  void handle(Map<String, dynamic> a) {
    switch (a['do']) {
      case 'layout':
        app.setDesktopWidgetLayout(WidgetBoardData(a).items);
      case 'remove':
        for (final k in DesktopWidgetKind.values) {
          if (k.name == a['k']) app.toggleDesktopWidget(k, false);
        }
      case 'task':
        app.toggleTask('${a['id']}');
      case 'timer':
        app.focusTimers.toggleTimer();
    }
  }
}
