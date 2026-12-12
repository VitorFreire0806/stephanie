import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../features/time_tools.dart';
import '../i18n/i18n.dart';
import '../theme.dart';

/// Card "Tempo": o relógio local, os relógios mundiais escolhidos e, embaixo,
/// um cronômetro ao lado de um timer (para ajudar a manter o foco).
class TimeCard extends StatefulWidget {
  const TimeCard({super.key});

  @override
  State<TimeCard> createState() => _TimeCardState();
}

class _TimeCardState extends State<TimeCard> {
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    // Os relógios andam de segundo em segundo.
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final now = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Relógio local, sempre em cima.
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.bottomLeft,
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text('${two(now.hour)}:${two(now.minute)}',
                      style: TextStyle(color: p.text, fontSize: 28, fontWeight: FontWeight.w600, height: 1)),
                  Padding(
                    padding: const EdgeInsets.only(left: 3, bottom: 2),
                    child: Text(two(now.second), style: TextStyle(color: p.mutedText, fontSize: 13)),
                  ),
                ]),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(tr('Hora local'),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.accent, fontSize: 11, fontWeight: FontWeight.w600)),
                  Text('${two(now.day)}/${two(now.month)}/${now.year}',
                      overflow: TextOverflow.ellipsis, style: TextStyle(color: p.mutedText, fontSize: 11)),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (final z in app.worldClocks) _WorldClockRow(zone: z, palette: p, now: now),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4), visualDensity: VisualDensity.compact),
            onPressed: () => _addClock(context, app),
            icon: Icon(Icons.add_rounded, size: 16, color: p.mutedText),
            label: Text(tr('Adicionar relógio'), style: TextStyle(color: p.mutedText, fontSize: 12.5)),
          ),
        ),
        Divider(color: p.border, height: 12),
        ListenableBuilder(
          listenable: app.focusTimers,
          builder: (context, _) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _StopwatchPanel(t: app.focusTimers, palette: p)),
              Container(width: 1, height: 74, color: p.border, margin: const EdgeInsets.symmetric(horizontal: 8)),
              Expanded(child: _TimerPanel(t: app.focusTimers, palette: p)),
            ],
          ),
        ),
      ],
    );
  }
}

class _WorldClockRow extends StatefulWidget {
  const _WorldClockRow({required this.zone, required this.palette, required this.now});
  final String zone;
  final StephaniePalette palette;
  final DateTime now;

  @override
  State<_WorldClockRow> createState() => _WorldClockRowState();
}

class _WorldClockRowState extends State<_WorldClockRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final t = nowIn(widget.zone, at: widget.now);
    if (t == null) return const SizedBox.shrink();
    final off = offsetLabel(widget.zone, at: widget.now);
    final otherDay = t.day != widget.now.day;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: zoneCity(widget.zone), style: TextStyle(color: p.text, fontSize: 13)),
                  if (off.isNotEmpty)
                    TextSpan(text: '  $off', style: TextStyle(color: p.mutedText, fontSize: 11)),
                ]),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (otherDay)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Text('${two(t.day)}/${two(t.month)}', style: TextStyle(color: p.mutedText, fontSize: 11)),
              ),
            Text('${two(t.hour)}:${two(t.minute)}',
                style: TextStyle(color: p.text, fontSize: 14, fontWeight: FontWeight.w600)),
            SizedBox(
              width: 26,
              child: _hover
                  ? IconButton(
                      tooltip: tr('Remover relógio'),
                      padding: EdgeInsets.zero,
                      iconSize: 15,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => AppScope.read(context).removeWorldClock(widget.zone),
                      icon: Icon(Icons.close_rounded, color: p.mutedText),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

Widget _roundButton(StephaniePalette p, IconData icon, String label, VoidCallback onTap, {bool primary = false}) =>
    Tooltip(
      message: label,
      child: Material(
        color: primary ? p.accent.withValues(alpha: 0.18) : Colors.transparent,
        shape: CircleBorder(side: BorderSide(color: primary ? p.accent.withValues(alpha: 0.6) : p.border)),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
              width: 28,
              height: 28,
              child: Icon(icon, size: 16, color: primary ? p.accent : p.mutedText, semanticLabel: label)),
        ),
      ),
    );

class _StopwatchPanel extends StatelessWidget {
  const _StopwatchPanel({required this.t, required this.palette});
  final FocusTimers t;
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Cronômetro'), style: TextStyle(color: p.mutedText, fontSize: 11, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(formatDuration(t.stopwatch, tenths: true),
              style: TextStyle(
                  color: p.text,
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ),
        const SizedBox(height: 6),
        Row(children: [
          _roundButton(p, t.stopwatchRunning ? Icons.pause_rounded : Icons.play_arrow_rounded,
              t.stopwatchRunning ? tr('Pausar') : tr('Iniciar'), t.toggleStopwatch,
              primary: true),
          const SizedBox(width: 6),
          _roundButton(p, Icons.replay_rounded, tr('Zerar'), t.resetStopwatch),
        ]),
      ],
    );
  }
}

class _TimerPanel extends StatelessWidget {
  const _TimerPanel({required this.t, required this.palette});
  final FocusTimers t;
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final left = t.timerLeft;
    final idle = !t.timerRunning && left == t.timerLength;
    final frac = t.timerLength.inMilliseconds == 0 ? 0.0 : 1 - left.inMilliseconds / t.timerLength.inMilliseconds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('Timer'), style: TextStyle(color: p.mutedText, fontSize: 11, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(formatDuration(left),
              style: TextStyle(
                  color: left == Duration.zero ? StephaniePalette.ok : p.text,
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ),
        if (idle)
          // Atalhos de duração (25 min = um "pomodoro").
          Wrap(spacing: 4, children: [
            for (final m in const [5, 15, 25])
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => t.setTimer(Duration(minutes: m)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  child: Text("$m'",
                      style: TextStyle(
                          color: t.timerLength.inMinutes == m ? p.accent : p.mutedText,
                          fontSize: 12,
                          fontWeight: t.timerLength.inMinutes == m ? FontWeight.w700 : FontWeight.w400)),
                ),
              ),
          ])
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: LinearProgressIndicator(
                value: frac.clamp(0.0, 1.0), minHeight: 3, color: p.accent, backgroundColor: p.border),
          ),
        const SizedBox(height: 4),
        Row(children: [
          _roundButton(p, t.timerRunning ? Icons.pause_rounded : Icons.play_arrow_rounded,
              t.timerRunning ? tr('Pausar') : tr('Iniciar'), t.toggleTimer,
              primary: true),
          const SizedBox(width: 6),
          _roundButton(p, Icons.replay_rounded, tr('Zerar'), t.resetTimer),
        ]),
      ],
    );
  }
}

/// Escolher a cidade de um relógio novo: sugestões e busca em todos os fusos.
Future<void> _addClock(BuildContext context, AppController app) async {
  final p = app.palette;
  final zone = await showDialog<String>(
    context: context,
    builder: (ctx) {
      var query = '';
      return StatefulBuilder(builder: (ctx, setState) {
        final found = searchZones(query).where((z) => !app.worldClocks.contains(z)).toList();
        return AlertDialog(
          backgroundColor: p.surface,
          title: Text(tr('Adicionar relógio'), style: TextStyle(color: p.text)),
          content: SizedBox(
            width: 380,
            height: 380,
            child: Column(children: [
              TextField(
                autofocus: true,
                style: TextStyle(color: p.text),
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.search_rounded, color: p.mutedText, size: 18),
                  hintText: tr('Procurar cidade'),
                  hintStyle: TextStyle(color: p.mutedText),
                ),
                onChanged: (v) => setState(() => query = v),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(children: [
                  for (final z in found)
                    ListTile(
                      dense: true,
                      title: Text(zoneCity(z), style: TextStyle(color: p.text)),
                      subtitle: Text(z, style: TextStyle(color: p.mutedText, fontSize: 11)),
                      trailing: Text(
                          () {
                            final t = nowIn(z);
                            return t == null ? '' : '${two(t.hour)}:${two(t.minute)}';
                          }(),
                          style: TextStyle(color: p.text, fontWeight: FontWeight.w600)),
                      onTap: () => Navigator.pop(ctx, z),
                    ),
                ]),
              ),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr('Cancelar'), style: TextStyle(color: p.mutedText))),
          ],
        );
      });
    },
  );
  if (zone != null) app.addWorldClock(zone);
}
