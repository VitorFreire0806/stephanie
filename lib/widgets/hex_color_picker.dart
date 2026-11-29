import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../i18n/i18n.dart';

/// Cores da paleta em favo de mel (linhas de 3, 4, 5, 4 e 3 hexágonos).
const kHexPalette = <List<int>>[
  [0xFFD9DCE3, 0xFFF5F5F2, 0xFF9AA0AA],
  [0xFF4A4F58, 0xFF2F6BFF, 0xFF233A66, 0xFF167E86],
  [0xFF1F5E3B, 0xFFE0313B, 0xFF0B0C0F, 0xFF7A1F35, 0xFF6A35C9],
  [0xFFF2762E, 0xFFF4C430, 0xFF6F9B2E, 0xFFC9B79C],
  [0xFF8A5A3C, 0xFF9FD3F2, 0xFFFF4FA3],
];

/// Rosa padrão do tema personalizável.
const kDefaultCustomColor = Color(0xFFFF4FA3);

/// Escolher a cor do tema: hexágonos como no menu de cores, mais um campo
/// para digitar qualquer cor (#RRGGBB).
Future<Color?> showHexColorPicker(BuildContext context, Color current,
    {required Color surface, required Color text}) {
  return showDialog<Color>(
    context: context,
    builder: (ctx) => _HexDialog(current: current, surface: surface, text: text),
  );
}

class _HexDialog extends StatefulWidget {
  const _HexDialog({required this.current, required this.surface, required this.text});

  final Color current;
  final Color surface;
  final Color text;

  @override
  State<_HexDialog> createState() => _HexDialogState();
}

class _HexDialogState extends State<_HexDialog> {
  late Color _picked = widget.current;
  late final _hex = TextEditingController(text: _toHex(widget.current));

  static String _toHex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  static Color? _parse(String s) {
    final h = s.trim().replaceAll('#', '');
    if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(h)) return null;
    return Color(0xFF000000 | int.parse(h, radix: 16));
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: widget.surface,
      title: Text(tr('Cor do tema'), style: TextStyle(color: widget.text)),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HexPalette(
              selected: _picked,
              onPick: (c) => setState(() {
                _picked = c;
                _hex.text = _toHex(c);
              }),
            ),
            const SizedBox(height: 16),
            Row(children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: _picked, borderRadius: BorderRadius.circular(8)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _hex,
                  style: TextStyle(color: widget.text, fontFamily: 'Consolas'),
                  decoration: InputDecoration(isDense: true, labelText: tr('Cor (#RRGGBB)')),
                  onChanged: (v) {
                    final c = _parse(v);
                    if (c != null) setState(() => _picked = c);
                  },
                ),
              ),
            ]),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancelar'))),
        FilledButton(
          style: FilledButton.styleFrom(
              backgroundColor: _picked,
              foregroundColor: _picked.computeLuminance() > 0.5 ? Colors.black : Colors.white),
          onPressed: () => Navigator.pop(context, _picked),
          child: Text(tr('Usar esta cor')),
        ),
      ],
    );
  }
}

/// Os hexágonos de cor (o selecionado fica com borda e um pouco maior).
class HexPalette extends StatelessWidget {
  const HexPalette({super.key, required this.selected, required this.onPick, this.size = 34});

  final Color selected;
  final ValueChanged<Color> onPick;
  final double size;

  @override
  Widget build(BuildContext context) {
    final rowStep = size * 0.86;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in kHexPalette)
          SizedBox(
            height: rowStep,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final v in row)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1.5),
                    child: _Hex(
                      color: Color(v),
                      size: size,
                      selected: selected.toARGB32() == v,
                      onTap: () => onPick(Color(v)),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Hex extends StatefulWidget {
  const _Hex({required this.color, required this.size, required this.selected, required this.onTap});

  final Color color;
  final double size;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_Hex> createState() => _HexState();
}

class _HexState extends State<_Hex> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: widget.selected ? 1.08 : (_hover ? 1.05 : 1),
          duration: const Duration(milliseconds: 120),
          child: CustomPaint(
            size: Size(widget.size, widget.size),
            painter: _HexPainter(widget.color, widget.selected),
          ),
        ),
      ),
    );
  }
}

class _HexPainter extends CustomPainter {
  _HexPainter(this.color, this.selected);

  final Color color;
  final bool selected;

  Path _hexPath(Size s, double inset) {
    final c = Offset(s.width / 2, s.height / 2);
    final r = s.width / 2 - inset;
    final p = Path();
    for (var i = 0; i < 6; i++) {
      final a = math.pi / 6 + i * math.pi / 3; // vértice em cima
      final pt = c + Offset(math.cos(a) * r, math.sin(a) * r);
      i == 0 ? p.moveTo(pt.dx, pt.dy) : p.lineTo(pt.dx, pt.dy);
    }
    return p..close();
  }

  @override
  void paint(Canvas canvas, Size s) {
    final path = _hexPath(s, 2);
    // Brilho de cima para baixo, como uma pastilha.
    final shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color.lerp(color, Colors.white, 0.22)!, color, Color.lerp(color, Colors.black, 0.25)!],
    ).createShader(Offset.zero & s);
    canvas.drawPath(path, Paint()..shader = shader);
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 2.4 : 0.8
          ..color = selected ? const Color(0xFFC5FF3D) : Colors.black.withValues(alpha: 0.35));
  }

  @override
  bool shouldRepaint(_HexPainter old) => old.color != color || old.selected != selected;
}

/// A bolinha do tema personalizável: sempre colorida (arco-íris), com a cor
/// escolhida no meio.
class RainbowDot extends StatelessWidget {
  const RainbowDot({super.key, required this.center, this.size = 14});

  final Color center;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: SweepGradient(colors: [
          Color(0xFFFF3B30), Color(0xFFFF9500), Color(0xFFFFCC00), Color(0xFF34C759),
          Color(0xFF00C7BE), Color(0xFF007AFF), Color(0xFFAF52DE), Color(0xFFFF2D55), Color(0xFFFF3B30),
        ]),
      ),
      alignment: Alignment.center,
      child: Container(
        width: size * 0.45,
        height: size * 0.45,
        decoration: BoxDecoration(color: center, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 1)),
      ),
    );
  }
}
