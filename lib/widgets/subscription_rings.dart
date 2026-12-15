import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../ai/subscriptions.dart';
import '../app_state.dart';
import '../i18n/i18n.dart';
import '../theme.dart';

/// No topo, ao lado do sininho: um anel para cada assinatura ligada, com o uso
/// do plano. O anel de fora é a janela de 5 horas; o de dentro, a semana.
/// Quando o programa não informa o uso, o anel fica vazio e o nome aparece dentro.
class SubscriptionRings extends StatefulWidget {
  const SubscriptionRings({super.key, this.onOpen});

  /// Abre Configurações > Modelos de IA.
  final VoidCallback? onOpen;

  @override
  State<SubscriptionRings> createState() => _SubscriptionRingsState();
}

class _SubscriptionRingsState extends State<SubscriptionRings> {
  Timer? _first, _every;

  @override
  void initState() {
    super.initState();
    // Primeira leitura pouco depois de abrir; depois a cada 10 minutos.
    _first = Timer(const Duration(seconds: 25), _refresh);
    _every = Timer.periodic(const Duration(minutes: 10), (_) => _refresh());
  }

  void _refresh() {
    if (!mounted) return;
    final app = AppScope.read(context);
    if (app.live) app.refreshSubscriptionUsage();
  }

  @override
  void dispose() {
    _first?.cancel();
    _every?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final tools = app.subscriptionTools;
    if (tools.isEmpty) return const SizedBox.shrink();
    return ValueListenableBuilder<Map<SubTool, PlanUsage>>(
      valueListenable: app.subscriptionUsage,
      builder: (context, usage, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final t in tools)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: UsageRing(
                tool: t,
                usage: usage[t],
                palette: app.palette,
                onTap: () {
                  app.refreshSubscriptionUsage();
                  widget.onOpen?.call();
                },
              ),
            ),
          const SizedBox(width: 6),
        ],
      ),
    );
  }
}

/// Sigla de cada assinatura dentro do anel.
String ringLabel(SubTool t) => switch (t) {
      SubTool.claude => 'CL',
      SubTool.codex => 'GPT',
      SubTool.gemini => 'GE',
      SubTool.copilot => 'CO',
    };

class UsageRing extends StatelessWidget {
  const UsageRing({super.key, required this.tool, required this.usage, required this.palette, this.onTap});

  final SubTool tool;
  final PlanUsage? usage;
  final StephaniePalette palette;
  final VoidCallback? onTap;

  static Color colorFor(double pct, StephaniePalette p) => pct >= 90
      ? StephaniePalette.bad
      : pct >= 75
          ? const Color(0xFFFFB547)
          : p.accent;

  String _tooltip() {
    String reset(DateTime d) {
      final now = DateTime.now();
      final hm = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
      if (d.year == now.year && d.month == now.month && d.day == now.day) return tr('zera às {0}', [hm]);
      return tr('zera em {0}/{1} às {2}',
          [d.day.toString().padLeft(2, '0'), d.month.toString().padLeft(2, '0'), hm]);
    }

    final u = usage;
    final lines = <String>[tr(tool.modelName)];
    if (u == null) {
      lines.add(tool == SubTool.codex
          ? tr('Uso do plano: ainda não lido.')
          : tr('O {0} não informa o uso do plano.', [tool.tool]));
    } else {
      if (u.fiveHour != null) lines.add('${tr('5 horas')}: ${u.fiveHour!.usedPct.round()}% · ${reset(u.fiveHour!.resetsAt)}');
      if (u.week != null) lines.add('${tr('Semana')}: ${u.week!.usedPct.round()}% · ${reset(u.week!.resetsAt)}');
    }
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final u = usage;
    final main = u?.fiveHour ?? u?.week;
    return Tooltip(
      message: _tooltip(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 34,
          height: 34,
          child: CustomPaint(
            painter: _RingPainter(
              outer: u?.fiveHour?.usedPct,
              inner: u?.week?.usedPct,
              track: p.text.withValues(alpha: 0.12),
              palette: p,
            ),
            child: Center(
              child: Text(
                main == null ? ringLabel(tool) : '${main.usedPct.round()}',
                style: TextStyle(
                  color: main == null ? p.mutedText : p.text,
                  fontSize: main == null ? 8.5 : 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.outer, required this.inner, required this.track, required this.palette});

  final double? outer, inner;
  final Color track;
  final StephaniePalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    void ring(double r, double width, double? pct) {
      final base = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = track;
      canvas.drawCircle(c, r, base);
      if (pct == null) return;
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..color = UsageRing.colorFor(pct, palette);
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2,
          2 * math.pi * (pct.clamp(0, 100) / 100), false, arc);
    }

    final r = size.shortestSide / 2;
    ring(r - 2, 3, outer);
    ring(r - 6.5, 2, inner);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.outer != outer || old.inner != inner || old.track != track || old.palette != palette;
}
