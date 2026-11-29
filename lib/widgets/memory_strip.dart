import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../i18n/i18n.dart';

/// Faixa "MEMÓRIA" no canto superior esquerdo: a memória da própria
/// Stephanie (TL) e os conectores (Obsidian, Graphiti, Code Graph). Ligado =
/// colorido; desligado = apagado. Clicar abre Configurações > Memória.
class MemoryStrip extends StatelessWidget {
  const MemoryStrip({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final f = app.features;
    final items = <(Widget, String, bool)>[
      (_TlMark(color: p.accent), tr('Memória local: {0} fato(s) guardado(s)', [f.memory.facts.length]), f.memory.enabled),
      (const _ObsidianMark(), f.connectors.obsidian.configured ? tr('Obsidian conectado') : tr('Obsidian: não conectado'),
          f.connectors.obsidian.configured),
      (Icon(Icons.hub_rounded, size: 16, color: const Color(0xFFE85D75)),
          f.connectors.graphiti.configured ? tr('Graphiti conectado') : tr('Graphiti: não conectado'),
          f.connectors.graphiti.configured),
      (Icon(Icons.account_tree_rounded, size: 16, color: const Color(0xFF36C5A0)),
          f.connectors.codeGraph.configured ? tr('Code Graph conectado') : tr('Code Graph: não conectado'),
          f.connectors.codeGraph.configured),
      // Os conectores extras só aparecem quando ligados.
      if (f.connectors.logseq.configured)
        (const Icon(Icons.account_tree_outlined, size: 16, color: Color(0xFF4F9DDE)), tr('Logseq conectado'), true),
      if (f.connectors.mem0.configured)
        (const Icon(Icons.memory_rounded, size: 16, color: Color(0xFF9B87F5)), tr('Mem0 conectado'), true),
      if (f.connectors.notion.configured)
        (Icon(Icons.article_outlined, size: 16, color: p.text), tr('Notion conectado'), true),
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(tr('MEMÓRIA'),
            style: TextStyle(color: p.mutedText, fontSize: 11, letterSpacing: 1.6, fontWeight: FontWeight.w600)),
        const SizedBox(width: 10),
        Container(width: 1, height: 20, color: p.border),
        const SizedBox(width: 6),
        for (final (icon, tip, on) in items)
          Tooltip(
            message: tip,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: onOpen,
              child: Container(
                width: 32,
                height: 32,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: on ? p.border : Colors.transparent),
                  color: on ? p.text.withValues(alpha: 0.04) : Colors.transparent,
                ),
                child: Opacity(opacity: on ? 1 : 0.35, child: icon),
              ),
            ),
          ),
      ],
    );
  }
}

class _TlMark extends StatelessWidget {
  const _TlMark({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Text('TL',
      style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: -0.5));
}

/// Cristal roxo (lembra o Obsidian, sem copiar o logotipo).
class _ObsidianMark extends StatelessWidget {
  const _ObsidianMark();

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size(14, 16), painter: _GemPainter());
}

class _GemPainter extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height;
    final outline = Path()
      ..moveTo(w * 0.5, 0)
      ..lineTo(w, h * 0.38)
      ..lineTo(w * 0.72, h)
      ..lineTo(w * 0.22, h * 0.9)
      ..lineTo(0, h * 0.42)
      ..close();
    c.drawPath(
        outline,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFA88BFA), Color(0xFF6C3FD1)],
          ).createShader(Offset.zero & s));
    c.drawLine(Offset(w * 0.5, 0), Offset(w * 0.42, h * 0.62),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.35)
          ..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(_GemPainter old) => false;
}
