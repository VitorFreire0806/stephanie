import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../actions/quick_actions.dart';
import '../app_state.dart';
import '../services/calendar_ics.dart';
import '../services/server_probe.dart';
import '../settings/settings_dialog.dart';
import '../system/system_monitor.dart';
import '../theme.dart';
import '../widgets/panels.dart';
import 'feature_cards.dart';
import 'time_card.dart';
import 'package:stephanie/i18n/i18n.dart';

/// Conteúdo de cada card (o cabeçalho e a moldura ficam no DashboardCard).
Widget buildCardBody(CardKind kind) => switch (kind) {
      CardKind.status => StatusCard(),
      CardKind.pc => PcCard(),
      CardKind.server => ServerCard(),
      CardKind.agenda => AgendaCard(),
      CardKind.tasks => TasksCard(),
      CardKind.actions => const ActionsCard(),
      CardKind.sites => const SitesCard(),
      CardKind.email => const EmailCard(),
      CardKind.time => const TimeCard(),
    };

// ---------------------------------------------------------------------------
// 1. Status da Stephanie

class StatusCard extends StatefulWidget {
  const StatusCard({super.key});

  @override
  State<StatusCard> createState() => _StatusCardState();
}

class _StatusCardState extends State<StatusCard> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer =
        Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final model = app.activeModel, voice = app.activeVoice;
    final (pillText, pillTone) = model == null
        ? (tr('IA não conectada'), PillTone.warn)
        : switch (model.lastOk) {
            true => (tr('IA conectada'), PillTone.ok),
            false => (tr('IA com erro'), PillTone.bad),
            null => (tr('IA não testada'), PillTone.neutral),
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(tr('Pronta'),
                style: TextStyle(
                    color: p.text, fontSize: 22, fontWeight: FontWeight.w600)),
            StatusPill(pillText, tone: pillTone, palette: p),
          ],
        ),
        const SizedBox(height: 8),
        // O modelo principal (o que comanda os projetos) se escolhe aqui.
        PopupMenuButton<String>(
          tooltip:
              tr('Escolher o modelo principal da {0}', [app.assistantName]),
          enabled: app.models.isNotEmpty,
          onSelected: app.setActiveModel,
          itemBuilder: (_) => [
            for (final m in app.models)
              CheckedPopupMenuItem(
                  value: m.id,
                  checked: m.id == app.activeModelId,
                  child: Text(m.name)),
          ],
          child: KeyValue(tr('Modelo'), '',
              palette: p,
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(
                  child: Text(model?.model ?? 'nenhum',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.text, fontSize: 13)),
                ),
                Icon(Icons.arrow_drop_down_rounded,
                    size: 18, color: p.mutedText),
              ])),
        ),
        KeyValue(
            tr('Papel'),
            app.features.coordinatorMode
                ? tr('coordena e delega')
                : tr('faz tudo'),
            palette: p),
        ListenableBuilder(
          listenable: Listenable.merge([app.chat, app.chat.working]),
          builder: (context, _) {
            final busy = app.chat.working.value;
            if (app.chat.projects.isEmpty) return const SizedBox.shrink();
            return Tooltip(
              message: busy.isEmpty
                  ? tr('Nenhum projeto trabalhando agora')
                  : busy.entries.map((e) => '${e.key} · ${e.value}').join('\n'),
              child: KeyValue(tr('Projetos'), '',
                  palette: p,
                  trailing: busy.isEmpty
                      ? StatusPill(tr('{0} parados', [app.chat.projects.length]),
                          tone: PillTone.neutral, palette: p)
                      : StatusPill(tr('{0} trabalhando', [busy.length]),
                          tone: PillTone.ok, palette: p)),
            );
          },
        ),
        KeyValue(
            tr('Voz'),
            voice == null
                ? 'nenhuma'
                : (voice.summary.isEmpty ? voice.name : voice.summary),
            palette: p),
        ListenableBuilder(
          listenable: app.voice,
          builder: (context, _) => KeyValue(tr('Microfone'), '',
              palette: p,
              trailing: app.voice.listening
                  ? StatusPill(tr('ligado'), tone: PillTone.ok, palette: p)
                  : StatusPill(tr('desligado'),
                      tone: PillTone.neutral, palette: p)),
        ),
        KeyValue(tr('Resposta falada'), '',
            palette: p,
            trailing: app.voiceConversation
                ? StatusPill(tr('ligada'), tone: PillTone.ok, palette: p)
                : StatusPill(tr('desligada'),
                    tone: PillTone.neutral, palette: p)),
        KeyValue(tr('Sessão'),
            formatDuration(DateTime.now().difference(app.startedAt)),
            palette: p),
        KeyValue(tr('Versão'), 'v$kAppVersion', palette: p),
        const SizedBox(height: 8),
        _Wave(color: p.accent),
      ],
    );
  }
}

class _Wave extends StatelessWidget {
  const _Wave({required this.color});

  final Color color;
  static const _h = [
    .3,
    .55,
    .8,
    .45,
    .7,
    .35,
    .85,
    .5,
    .25,
    .65,
    .4,
    .9,
    .5,
    .3,
    .6,
    .2
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 22,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (final h in _h)
            Container(
              width: 3,
              height: 22 * h,
              margin: const EdgeInsets.only(right: 3),
              decoration: BoxDecoration(
                // Ondas apagadas: ela ainda não está ouvindo nem falando.
                color: color.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 2. Este computador (qualquer PC onde a Stephanie estiver rodando)

class PcCard extends StatefulWidget {
  const PcCard({super.key});

  @override
  State<PcCard> createState() => _PcCardState();
}

class _PcCardState extends State<PcCard> {
  SystemMonitor? _monitor;
  Timer? _timer;
  PcSnapshot? _snap;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_monitor == null && AppScope.read(context).live) {
      _monitor = SystemMonitor();
      _poll();
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    }
  }

  Future<void> _poll() async {
    final s = await _monitor!.sample();
    if (mounted) setState(() => _snap = s);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _monitor?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    final s = _snap;
    double? frac(int? a, int? b) =>
        (a == null || b == null || b == 0) ? null : a / b;
    final sub = [s?.machine, s?.os].whereType<String>().join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(sub.isEmpty ? tr('Lendo sensores…') : sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: p.text, fontSize: 13, fontWeight: FontWeight.w600)),
        if (s?.cpuName != null)
          Text(s!.cpuName!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.mutedText, fontSize: 11)),
        const SizedBox(height: 8),
        MetricBar(
          label: tr('CPU'),
          value: s?.cpu == null ? '—' : '${s!.cpu!.round()}%',
          fraction: s?.cpu == null ? null : s!.cpu! / 100,
          palette: p,
        ),
        MetricBar(
          label: tr('Memória'),
          value: s?.memTotal == null
              ? '—'
              : '${formatBytes(s!.memUsed)} / ${formatBytes(s.memTotal)}',
          fraction: frac(s?.memUsed, s?.memTotal),
          palette: p,
        ),
        MetricBar(
          label: tr('Disco {0}', [s?.diskLabel ?? '']).trim(),
          value: s?.diskTotal == null
              ? '—'
              : '${formatBytes(s!.diskUsed)} / ${formatBytes(s.diskTotal)}',
          fraction: frac(s?.diskUsed, s?.diskTotal),
          palette: p,
        ),
        KeyValue(
            tr('Temperatura'),
            s?.tempC == null
                ? tr('indisponível')
                : '${s!.tempC!.toStringAsFixed(0)} °C',
            palette: p),
        if (s?.battery != null)
          KeyValue(tr('Bateria'),
              '${s!.battery}%${s.charging == true ? ' · carregando' : ''}',
              palette: p),
        KeyValue(tr('Ligado há'), formatDuration(s?.uptime), palette: p),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 3. Servidores (Raspberry, VPS ou NAS de cada pessoa)

class ServerCard extends StatefulWidget {
  const ServerCard({super.key});

  @override
  State<ServerCard> createState() => _ServerCardState();
}

class _ServerCardState extends State<ServerCard> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (app.live) {
      app.serverMonitor.focusId = app.selectedServer?.id;
      // Fora do build: o primeiro teste avisa a tela assim que começa.
      scheduleMicrotask(app.serverMonitor.start);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final selected = app.selectedServer;
    if (selected == null) {
      return EmptyHint(
        tr('Acompanhe os seus servidores: Raspberry, VPS ou NAS, por SSH.'),
        action: tr('Adicionar servidor'),
        onAction: () => showSettings(context, tab: SettingsTab.servidores),
        palette: p,
      );
    }
    return ListenableBuilder(
      listenable: app.serverMonitor,
      builder: (context, _) {
        final mon = app.serverMonitor;
        final st = mon.statusOf(selected.id);
        final testing = mon.isTesting(selected.id);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _switcher(app, p, selected),
            const SizedBox(height: 6),
            Row(
              children: [
                _pill(st, testing, p),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    [
                      if (selected.isSsh) tr('SSH'),
                      if (st?.latencyMs != null) '${st!.latencyMs} ms',
                    ].join(' · '),
                    style: TextStyle(color: p.mutedText, fontSize: 11),
                  ),
                ),
                SizedBox(
                  width: 28,
                  height: 28,
                  child: testing
                      ? Padding(
                          padding: const EdgeInsets.all(6),
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: p.accent),
                        )
                      : IconButton(
                          tooltip: tr('Reconectar agora'),
                          padding: EdgeInsets.zero,
                          iconSize: 18,
                          onPressed: () => mon.check(selected),
                          icon: Icon(Icons.refresh_rounded, color: p.mutedText),
                        ),
                ),
              ],
            ),
            if (st?.hostKeyChanged == true) ...[
              const SizedBox(height: 6),
              Text(
                tr('A chave deste servidor mudou desde a primeira conexão. Se você reinstalou o servidor, remova e adicione de novo em Configurações; senão, não confie nele.'),
                style: const TextStyle(
                    color: StephaniePalette.bad, fontSize: 11, height: 1.35),
              ),
            ],
            if (st?.metrics != null) ..._metrics(st!, p),
            if (app.servers.length > 1) ...[
              const SizedBox(height: 8),
              Text(
                tr('{0} servidores salvos · {1} no ar',
                    [app.servers.length, mon.onlineCount]),
                style: TextStyle(color: p.mutedText, fontSize: 11),
              ),
            ],
          ],
        );
      },
    );
  }

  /// Nome do servidor mostrado; com vários, vira um menu para trocar.
  Widget _switcher(
      AppController app, StephaniePalette p, ServerConfig selected) {
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(selected.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: p.text, fontSize: 14, fontWeight: FontWeight.w600)),
        Text(selected.address,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.mutedText, fontSize: 11)),
      ],
    );
    if (app.servers.length < 2) return title;
    final mon = app.serverMonitor;
    return PopupMenuButton<String>(
      tooltip: tr('Escolher servidor'),
      onSelected: app.selectServer,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (final s in app.servers)
          PopupMenuItem(
            value: s.id,
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: switch (mon.statusOf(s.id)?.online) {
                      true => StephaniePalette.ok,
                      false => StephaniePalette.bad,
                      null => p.mutedText,
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(s.name,
                      style: TextStyle(
                          fontWeight:
                              s.id == selected.id ? FontWeight.w700 : null)),
                ),
                if (s.id == selected.id)
                  const Icon(Icons.check_rounded, size: 16),
              ],
            ),
          ),
      ],
      child: Row(
        children: [
          Expanded(child: title),
          Icon(Icons.unfold_more_rounded, size: 18, color: p.mutedText),
        ],
      ),
    );
  }

  Widget _pill(ServerStatus? st, bool testing, StephaniePalette p) {
    if (st == null) {
      return StatusPill(testing ? tr('conectando…') : 'aguardando',
          tone: PillTone.neutral, palette: p);
    }
    return st.online
        ? StatusPill('no ar', tone: PillTone.ok, palette: p)
        : StatusPill(st.error ?? tr('fora do ar'),
            tone: PillTone.bad, palette: p);
  }

  List<Widget> _metrics(ServerStatus st, StephaniePalette p) {
    final m = st.metrics!;
    final up = (m['uptime'] as num?)?.toInt();
    return [
      const SizedBox(height: 8),
      if (st.os != null || m['hostname'] != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            [if (m['hostname'] != null) m['hostname'], if (st.os != null) st.os]
                .join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.mutedText, fontSize: 11),
          ),
        ),
      MetricBar(
          label: tr('CPU'),
          value: st.cpu == null ? '—' : '${st.cpu!.round()}%',
          fraction: st.cpu == null ? null : st.cpu! / 100,
          palette: p),
      MetricBar(
          label: tr('Memória'),
          value: st.memFraction == null
              ? '—'
              : '${formatBytes(m['mem_used'] as num?)} / ${formatBytes(m['mem_total'] as num?)}',
          fraction: st.memFraction,
          palette: p),
      MetricBar(
          label: tr('Disco'),
          value: st.diskFraction == null
              ? '—'
              : '${formatBytes(m['disk_used'] as num?)} / ${formatBytes(m['disk_total'] as num?)}',
          fraction: st.diskFraction,
          palette: p),
      if (st.temp != null)
        KeyValue(tr('Temperatura'), '${st.temp!.round()} °C', palette: p),
      if (up != null)
        KeyValue(tr('Ligado há'), formatDuration(Duration(seconds: up)),
            palette: p),
    ];
  }
}

// ---------------------------------------------------------------------------
// 4. Agenda de hoje (Google, Outlook, iCloud ou qualquer link .ics)

class AgendaCard extends StatefulWidget {
  const AgendaCard({super.key});

  @override
  State<AgendaCard> createState() => _AgendaCardState();
}

class _AgendaCardState extends State<AgendaCard> {
  List<AgendaEvent> _events = [];
  final _errors = <String>[];
  bool _loading = false;
  String _signature = '';
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final sig = app.calendars.map((c) => '${c.id}|${c.url}').join(';');
    if (sig != _signature && app.live) {
      _signature = sig;
      scheduleMicrotask(_load);
      _timer ??= Timer.periodic(const Duration(minutes: 15), (_) => _load());
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    final cals = [...AppScope.read(context).calendars];
    if (cals.isEmpty) {
      setState(() => _events = []);
      return;
    }
    setState(() => _loading = true);
    final today = DateTime.now();
    final all = <AgendaEvent>[];
    final errors = <String>[];
    await Future.wait(cals.map((c) async {
      try {
        all.addAll(await fetchEventsForDay(c, today));
      } catch (_) {
        errors.add(c.name);
      }
    }));
    all.sort((a, b) {
      if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
      return a.start.compareTo(b.start);
    });
    if (!mounted) return;
    setState(() {
      _events = all;
      _errors
        ..clear()
        ..addAll(errors);
      _loading = false;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static List<String> get _dias => shortWeekdays();
  static List<String> get _meses => shortMonths();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final now = DateTime.now();
    final today =
        '${_dias[now.weekday - 1]}, ${now.day} ${_meses[now.month - 1]}';
    if (app.calendars.isEmpty) {
      return EmptyHint(
        tr('Conecte Google Agenda, Outlook, iCloud ou qualquer agenda com link .ics.'),
        action: tr('Conectar agenda'),
        onAction: () => showSettings(context, tab: SettingsTab.agendas),
        palette: p,
      );
    }
    String two(int v) => v.toString().padLeft(2, '0');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(today, style: TextStyle(color: p.mutedText, fontSize: 12)),
        const SizedBox(height: 6),
        if (_loading && _events.isEmpty)
          Text(tr('Carregando…'),
              style: TextStyle(color: p.mutedText, fontSize: 13))
        else if (_events.isEmpty)
          Text(tr('Nenhum compromisso hoje.'),
              style: TextStyle(color: p.mutedText, fontSize: 13)),
        for (final e in _events)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 48,
                  child: Text(
                      e.allDay
                          ? 'dia'
                          : '${two(e.start.hour)}:${two(e.start.minute)}',
                      style: TextStyle(
                          color: p.mutedText,
                          fontSize: 13,
                          fontFeatures: const [FontFeature.tabularFigures()])),
                ),
                Container(
                  width: 6,
                  height: 6,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                      color: Color(e.calendar.color), shape: BoxShape.circle),
                ),
                Expanded(
                  child: Text(e.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.text, fontSize: 13)),
                ),
              ],
            ),
          ),
        if (_errors.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(tr('Não consegui ler: {0}', [_errors.join(', ')]),
                style:
                    const TextStyle(color: StephaniePalette.bad, fontSize: 11)),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 5. Tarefas

class TasksCard extends StatefulWidget {
  const TasksCard({super.key});

  @override
  State<TasksCard> createState() => _TasksCardState();
}

class _TasksCardState extends State<TasksCard> {
  final _input = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _add() {
    AppScope.read(context).addTask(_input.text);
    _input.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final done = app.tasks.where((t) => t.done).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (app.tasks.isNotEmpty)
          Text(tr('{0} de {1} feitas', [done, app.tasks.length]),
              style: TextStyle(color: p.mutedText, fontSize: 12)),
        for (final t in app.tasks) _TaskRow(task: t, palette: p),
        const SizedBox(height: 6),
        Row(
          children: [
            Icon(Icons.add_rounded, size: 16, color: p.mutedText),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _input,
                focusNode: _focus,
                onSubmitted: (_) => _add(),
                style: TextStyle(color: p.text, fontSize: 13),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: tr('Nova tarefa'),
                  hintStyle: TextStyle(color: p.mutedText, fontSize: 13),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _TaskRow extends StatefulWidget {
  const _TaskRow({required this.task, required this.palette});

  final TaskItem task;
  final StephaniePalette palette;

  @override
  State<_TaskRow> createState() => _TaskRowState();
}

class _TaskRowState extends State<_TaskRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette, t = widget.task;
    final app = AppScope.read(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            GestureDetector(
              onTap: () => app.toggleTask(t.id),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Container(
                  width: 15,
                  height: 15,
                  decoration: BoxDecoration(
                    color: t.done ? p.accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                        color:
                            t.done ? p.accent : p.text.withValues(alpha: 0.3),
                        width: 1.5),
                  ),
                  child: t.done
                      ? Icon(Icons.check_rounded,
                          size: 11, color: p.networkBackground)
                      : null,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                t.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: t.done ? p.mutedText : p.text,
                  decoration: t.done ? TextDecoration.lineThrough : null,
                  decorationColor: p.mutedText,
                ),
              ),
            ),
            AnimatedOpacity(
              opacity: _hover ? 1 : 0,
              duration: Duration(milliseconds: 120),
              child: InkWell(
                onTap: () => app.removeTask(t.id),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: EdgeInsets.all(2),
                  child:
                      Icon(Icons.close_rounded, size: 14, color: p.mutedText),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 6. Ações rápidas

class ActionsCard extends StatelessWidget {
  const ActionsCard({super.key});

  static List<(IconData, String, QuickAction)> get _actions => [
        (Icons.play_arrow_rounded, tr('Gerar vídeo'), QuickAction.video),
        (Icons.publish_rounded, tr('Publicar site'), QuickAction.publish),
        (Icons.backup_outlined, tr('Fazer backup'), QuickAction.backup),
      ];

  /// Altura fixa dos botões: todos ficam iguais, em qualquer tamanho de janela
  /// (os três juntos ocupam o mesmo espaço das duas fileiras de antes).
  static const _tileHeight = 40.0;

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    // Um embaixo do outro, na largura toda do card, todos do mesmo tamanho.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < _actions.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          SizedBox(
            height: _tileHeight,
            child: _ActionTile(
              icon: _actions[i].$1,
              label: _actions[i].$2,
              action: _actions[i].$3,
              allLabels: [for (final x in _actions) x.$2],
              palette: p,
            ),
          ),
        ],
      ],
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.action,
    required this.allLabels,
    required this.palette,
  });

  final IconData icon;
  final String label;
  final QuickAction action;

  /// Todos os rótulos: cada botão reserva o espaço do maior, então todos
  /// encolhem na mesma proporção e o texto fica do mesmo tamanho em todos.
  final List<String> allLabels;
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final style = TextStyle(color: p.text, fontSize: 13);
    return Material(
      color: p.text.withValues(alpha: 0.04),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: p.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => runQuickAction(context, action),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Icon(icon, size: 18, color: p.accent),
              const SizedBox(width: 12),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      for (final other in allLabels)
                        if (other != label)
                          Visibility(
                            visible: false,
                            maintainSize: true,
                            maintainAnimation: true,
                            maintainState: true,
                            child: Text(other, maxLines: 1, style: style),
                          ),
                      Text(label, maxLines: 1, style: style),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
