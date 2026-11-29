import 'dart:async';

import '../app_state.dart';

/// O que uma rotina faz.
enum RoutineAction { command, publish, backup, briefing, checkSites }

extension RoutineActionInfo on RoutineAction {
  String get label => switch (this) {
        RoutineAction.command => 'Comando no servidor',
        RoutineAction.publish => 'Publicar site (comando do servidor)',
        RoutineAction.backup => 'Fazer backup (comando do servidor)',
        RoutineAction.briefing => 'Resumo do dia',
        RoutineAction.checkSites => 'Verificar os sites',
      };

  bool get needsServer =>
      this == RoutineAction.command ||
      this == RoutineAction.publish ||
      this == RoutineAction.backup;
}

/// Uma tarefa que roda sozinha num horário (ex.: backup toda noite às 3h).
class Routine {
  Routine({
    required this.id,
    required this.name,
    required this.action,
    required this.hour,
    required this.minute,
    this.days = const [1, 2, 3, 4, 5, 6, 7],
    this.serverId = '',
    this.command = '',
    this.enabled = true,
    this.lastRun,
    this.lastOk,
    this.lastMessage = '',
  });

  final String id;
  final String name;
  final RoutineAction action;
  final int hour;
  final int minute;

  /// Dias da semana (1 = segunda … 7 = domingo).
  final List<int> days;
  final String serverId;

  /// Só para [RoutineAction.command].
  final String command;
  bool enabled;
  DateTime? lastRun;
  bool? lastOk;
  String lastMessage;

  String get time =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  String get daysLabel {
    final d = [...days]..sort();
    if (d.length == 7) return 'todos os dias';
    if (d.join() == '12345') return 'de segunda a sexta';
    if (d.join() == '67') return 'fins de semana';
    const n = ['seg', 'ter', 'qua', 'qui', 'sex', 'sáb', 'dom'];
    return d.map((x) => n[x - 1]).join(', ');
  }

  /// Próximo horário em que vai rodar (a partir de [from]).
  DateTime nextRun(DateTime from) {
    for (var i = 0; i < 8; i++) {
      final day = DateTime(from.year, from.month, from.day + i, hour, minute);
      if (days.contains(day.weekday) && day.isAfter(from)) return day;
    }
    return DateTime(from.year, from.month, from.day + 7, hour, minute);
  }

  /// Deve rodar agora? (no minuto certo, uma vez por dia).
  bool isDue(DateTime now) {
    if (!enabled || !days.contains(now.weekday)) return false;
    if (now.hour != hour || now.minute != minute) return false;
    final l = lastRun;
    return l == null ||
        !(l.year == now.year && l.month == now.month && l.day == now.day &&
            l.hour == hour && l.minute == minute);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'action': action.name,
        'hour': hour,
        'minute': minute,
        'days': days,
        'serverId': serverId,
        'command': command,
        'enabled': enabled,
        'lastRun': lastRun?.toIso8601String(),
        'lastOk': lastOk,
        'lastMessage': lastMessage,
      };

  factory Routine.fromJson(Map<String, dynamic> j) => Routine(
        id: j['id'] as String? ?? newId(),
        name: j['name'] as String? ?? 'Rotina',
        action: RoutineAction.values.firstWhere((a) => a.name == j['action'],
            orElse: () => RoutineAction.briefing),
        hour: j['hour'] as int? ?? 3,
        minute: j['minute'] as int? ?? 0,
        days: [for (final d in (j['days'] as List? ?? const [1, 2, 3, 4, 5, 6, 7])) d as int],
        serverId: j['serverId'] as String? ?? '',
        command: j['command'] as String? ?? '',
        enabled: j['enabled'] as bool? ?? true,
        lastRun: DateTime.tryParse(j['lastRun'] as String? ?? ''),
        lastOk: j['lastOk'] as bool?,
        lastMessage: j['lastMessage'] as String? ?? '',
      );
}

/// Relógio das rotinas: confere a cada 20 s se alguma deve rodar.
class RoutineScheduler {
  RoutineScheduler(this.routines, this.run);

  final List<Routine> Function() routines;

  /// Executa a rotina e devolve (deu certo, mensagem).
  final Future<(bool, String)> Function(Routine r) run;
  Timer? _timer;
  final _running = <String>{};

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => tick(DateTime.now()));
  }

  /// Roda o que estiver na hora. Devolve quantas começaram.
  int tick(DateTime now) {
    var n = 0;
    for (final r in routines()) {
      if (_running.contains(r.id) || !r.isDue(now)) continue;
      r.lastRun = now;
      n++;
      _running.add(r.id);
      run(r).whenComplete(() => _running.remove(r.id));
    }
    return n;
  }

  void dispose() => _timer?.cancel();
}
