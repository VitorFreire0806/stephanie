import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'i18n.dart';

/// Bandeira do idioma, desenhada (no Windows as bandeiras em emoji viram
/// letras, então não dá para usar 🇧🇷).
class FlagIcon extends StatelessWidget {
  const FlagIcon(this.language, {super.key, this.width = 22});

  final AppLanguage language;
  final double width;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: SizedBox(
        width: width,
        height: width * 2 / 3,
        child: CustomPaint(painter: _FlagPainter(language)),
      ),
    );
  }
}

class _FlagPainter extends CustomPainter {
  _FlagPainter(this.l);

  final AppLanguage l;

  static const _green = Color(0xFF009B3A),
      _yellow = Color(0xFFFEDF00),
      _blue = Color(0xFF002776),
      _ptGreen = Color(0xFF006600),
      _ptRed = Color(0xFFFF0000),
      _ukBlue = Color(0xFF012169),
      _ukRed = Color(0xFFC8102E),
      _esRed = Color(0xFFAA151B),
      _esYellow = Color(0xFFF1BF00),
      _frBlue = Color(0xFF002654),
      _frRed = Color(0xFFCE1126),
      _itGreen = Color(0xFF009246),
      _itRed = Color(0xFFCE2B37),
      _deRed = Color(0xFFDD0000),
      _deGold = Color(0xFFFFCE00),
      _uaBlue = Color(0xFF0057B7),
      _uaYellow = Color(0xFFFFD700),
      _ruBlue = Color(0xFF0039A6),
      _ruRed = Color(0xFFD52B1E),
      _jpRed = Color(0xFFBC002D),
      _cnRed = Color(0xFFDE2910),
      _cnYellow = Color(0xFFFFDE00);

  void _rect(Canvas c, Rect r, Color color) => c.drawRect(r, Paint()..color = color);

  void _hStripes(Canvas c, Size s, List<Color> colors) {
    final h = s.height / colors.length;
    for (var i = 0; i < colors.length; i++) {
      _rect(c, Rect.fromLTWH(0, h * i, s.width, h + 0.5), colors[i]);
    }
  }

  void _vStripes(Canvas c, Size s, List<Color> colors) {
    final w = s.width / colors.length;
    for (var i = 0; i < colors.length; i++) {
      _rect(c, Rect.fromLTWH(w * i, 0, w + 0.5, s.height), colors[i]);
    }
  }

  void _star(Canvas c, Offset center, double r, Color color, [double rotation = 0]) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final rad = i.isEven ? r : r * 0.4;
      final a = -math.pi / 2 + rotation + i * math.pi / 5;
      final p = center + Offset(math.cos(a) * rad, math.sin(a) * rad);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    c.drawPath(path..close(), Paint()..color = color);
  }

  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height;
    switch (l) {
      case AppLanguage.ptBR:
        _rect(c, Offset.zero & s, _green);
        c.drawPath(
            Path()
              ..moveTo(w * 0.5, h * 0.12)
              ..lineTo(w * 0.92, h * 0.5)
              ..lineTo(w * 0.5, h * 0.88)
              ..lineTo(w * 0.08, h * 0.5)
              ..close(),
            Paint()..color = _yellow);
        c.drawCircle(Offset(w * 0.5, h * 0.5), h * 0.24, Paint()..color = _blue);
        c.drawLine(Offset(w * 0.36, h * 0.46), Offset(w * 0.64, h * 0.54),
            Paint()
              ..color = Colors.white
              ..strokeWidth = h * 0.05);
      case AppLanguage.ptPT:
        _rect(c, Rect.fromLTWH(0, 0, w * 0.4, h), _ptGreen);
        _rect(c, Rect.fromLTWH(w * 0.4, 0, w * 0.6, h), _ptRed);
        c.drawCircle(Offset(w * 0.4, h * 0.5), h * 0.22, Paint()..color = _yellow);
        c.drawCircle(Offset(w * 0.4, h * 0.5), h * 0.13, Paint()..color = _ptRed);
        c.drawCircle(Offset(w * 0.4, h * 0.5), h * 0.08, Paint()..color = Colors.white);
      case AppLanguage.en:
        _rect(c, Offset.zero & s, _ukBlue);
        final diag = Paint()
          ..color = Colors.white
          ..strokeWidth = h * 0.2;
        c.drawLine(Offset.zero, Offset(w, h), diag);
        c.drawLine(Offset(w, 0), Offset(0, h), diag);
        final diagRed = Paint()
          ..color = _ukRed
          ..strokeWidth = h * 0.07;
        c.drawLine(Offset.zero, Offset(w, h), diagRed);
        c.drawLine(Offset(w, 0), Offset(0, h), diagRed);
        _rect(c, Rect.fromLTWH(0, h * 0.35, w, h * 0.3), Colors.white);
        _rect(c, Rect.fromLTWH(w * 0.4, 0, w * 0.2, h), Colors.white);
        _rect(c, Rect.fromLTWH(0, h * 0.4, w, h * 0.2), _ukRed);
        _rect(c, Rect.fromLTWH(w * 0.44, 0, w * 0.12, h), _ukRed);
      case AppLanguage.es:
        _rect(c, Offset.zero & s, _esRed);
        _rect(c, Rect.fromLTWH(0, h * 0.25, w, h * 0.5), _esYellow);
        _rect(c, Rect.fromLTWH(w * 0.22, h * 0.36, w * 0.12, h * 0.28), _esRed.withValues(alpha: 0.75));
      case AppLanguage.fr:
        _vStripes(c, s, [_frBlue, Colors.white, _frRed]);
      case AppLanguage.it:
        _vStripes(c, s, [_itGreen, Colors.white, _itRed]);
      case AppLanguage.de:
        _hStripes(c, s, [Colors.black, _deRed, _deGold]);
      case AppLanguage.uk:
        _hStripes(c, s, [_uaBlue, _uaYellow]);
      case AppLanguage.ru:
        _hStripes(c, s, [Colors.white, _ruBlue, _ruRed]);
      case AppLanguage.ja:
        _rect(c, Offset.zero & s, Colors.white);
        c.drawCircle(Offset(w * 0.5, h * 0.5), h * 0.3, Paint()..color = _jpRed);
      case AppLanguage.zh:
        _rect(c, Offset.zero & s, _cnRed);
        _star(c, Offset(w * 0.17, h * 0.27), h * 0.17, _cnYellow);
        for (final (x, y) in const [(0.34, 0.1), (0.4, 0.2), (0.4, 0.35), (0.34, 0.45)]) {
          _star(c, Offset(w * x, h * y), h * 0.055, _cnYellow);
        }
    }
    // Contorno fino: a bandeira branca do Japão não some no fundo claro.
    c.drawRect(
        Offset.zero & s,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = Colors.black.withValues(alpha: 0.15));
  }

  @override
  bool shouldRepaint(_FlagPainter old) => old.l != l;
}

/// Botão de idioma no estilo do menu: bandeira + código ("BR ▴") que abre a
/// lista com bandeira, nome do idioma e ✓ no atual.
class LanguagePicker extends StatelessWidget {
  const LanguagePicker({super.key, required this.current, required this.onChanged, this.textColor, this.surface});

  final AppLanguage current;
  final ValueChanged<AppLanguage> onChanged;
  final Color? textColor;
  final Color? surface;

  @override
  Widget build(BuildContext context) {
    final color = textColor ?? Colors.white;
    return PopupMenuButton<AppLanguage>(
      tooltip: current.nativeName,
      color: surface,
      position: PopupMenuPosition.under,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final l in AppLanguage.values)
          PopupMenuItem(
            value: l,
            child: Row(children: [
              FlagIcon(l),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(l.nativeName,
                      style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 14))),
              if (l == current) Icon(Icons.check_rounded, size: 18, color: color),
            ]),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.15)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          FlagIcon(current, width: 20),
          const SizedBox(width: 8),
          Text(current.short, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 13)),
          Icon(Icons.arrow_drop_down_rounded, size: 18, color: color.withValues(alpha: 0.7)),
        ]),
      ),
    );
  }
}
