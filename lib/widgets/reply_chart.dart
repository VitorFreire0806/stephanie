import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

enum ChartKind { bars, line, pie }

bool isChartLanguage(String l) => const {'grafico', 'gráfico', 'chart'}.contains(l);

/// Um gráfico escrito em texto simples, que qualquer modelo consegue fazer e
/// que continua legível onde não dá para desenhar:
///
/// ```grafico
/// tipo: barras        (barras, linha ou pizza)
/// titulo: Vendas
/// unidade: €
/// series: 2025; 2026  (só com mais de uma)
/// Jan: 120; 150
/// Fev: 98; 170
/// ```
class ChartSpec {
  const ChartSpec({required this.kind, required this.title, required this.unit, required this.series, required this.labels, required this.values});

  final ChartKind kind;
  final String title, unit;
  final List<String> series, labels;

  /// values[ponto][série].
  final List<List<double>> values;

  static ChartSpec? parse(String text) {
    var kind = ChartKind.bars;
    var title = '', unit = '';
    var series = <String>[];
    final labels = <String>[], values = <List<double>>[];
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      final at = line.lastIndexOf(':');
      final first = line.indexOf(':');
      if (first <= 0) continue;
      final key = line.substring(0, first).trim().toLowerCase(), rest = line.substring(first + 1).trim();
      switch (key) {
        case 'tipo' || 'type':
          final t = rest.toLowerCase();
          kind = t.startsWith('lin')
              ? ChartKind.line
              : t.startsWith('pi') || t.startsWith('rosca') || t.startsWith('do')
                  ? ChartKind.pie
                  : ChartKind.bars;
        case 'titulo' || 'título' || 'title':
          title = rest;
        case 'unidade' || 'unit':
          unit = rest;
        case 'series' || 'séries' || 'série' || 'serie':
          series = [for (final s in rest.split(';')) if (s.trim().isNotEmpty) s.trim()];
        default:
          // O rótulo pode ter ":" (08:00: 12).
          final nums = [for (final v in line.substring(at + 1).split(';')) parseNumber(v)];
          if (nums.isEmpty || nums.contains(null)) continue;
          labels.add(line.substring(0, at).trim());
          values.add([for (final n in nums) n!]);
      }
    }
    if (labels.isEmpty || labels.length > 60) return null;
    final n = values.map((v) => v.length).reduce(math.min).clamp(1, 6);
    if (kind == ChartKind.pie && values.any((v) => v.first < 0)) kind = ChartKind.bars;
    if (kind == ChartKind.pie && values.fold<double>(0, (a, v) => a + v.first) <= 0) kind = ChartKind.bars;
    return ChartSpec(
        kind: kind,
        title: title,
        unit: unit,
        series: [for (var i = 0; i < n; i++) i < series.length ? series[i] : (n > 1 ? '${i + 1}' : '')],
        labels: labels,
        values: [for (final v in values) v.sublist(0, n)]);
  }

  /// "1.234,5", "1,234.5", "1200", "R$ 12,50" e "45%" viram número.
  static double? parseNumber(String s) {
    var t = s.replaceAll(RegExp(r'[^\d,.\-]'), '');
    if (!t.contains(RegExp(r'\d'))) return null;
    final dot = t.lastIndexOf('.'), comma = t.lastIndexOf(',');
    if (dot >= 0 && comma >= 0) {
      t = dot > comma ? t.replaceAll(',', '') : t.replaceAll('.', '').replaceAll(',', '.');
    } else if (comma >= 0) {
      t = t.indexOf(',') != comma ? t.replaceAll(',', '') : t.replaceAll(',', '.');
    } else if (dot >= 0 && (t.indexOf('.') != dot || RegExp(r'^-?[1-9]\d{0,2}\.\d{3}$').hasMatch(t))) {
      t = t.replaceAll('.', '');
    }
    final n = double.tryParse(t);
    return n != null && n.isFinite ? n : null;
  }

  String format(double v) {
    final whole = v == v.roundToDouble();
    final parts = v.abs().toStringAsFixed(whole ? 0 : (v.abs() < 10 ? 2 : 1)).split('.');
    final n = parts[0].replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}.');
    final s = '${v < 0 ? '-' : ''}$n${parts.length > 1 ? ',${parts[1]}' : ''}';
    if (unit.isEmpty) return s;
    return const {r'$', r'R$', r'US$', '£'}.contains(unit) ? '$unit $s' : (unit == '%' ? '$s%' : '$s $unit');
  }
}

/// Cores das séries: a do tema primeiro, depois um conjunto fixo.
List<Color> chartColors(StephaniePalette p) {
  final dark = p.brightness == Brightness.dark;
  final hue = HSLColor.fromColor(p.accent).hue;
  final rest = dark
      ? const [Color(0xFF5B9BFF), Color(0xFFFF8A5B), Color(0xFFB08CFF), Color(0xFF2EC4B6), Color(0xFFFFC94D), Color(0xFFFF6FA5)]
      : const [Color(0xFF2563C9), Color(0xFFC9541C), Color(0xFF7443C4), Color(0xFF0F8A7E), Color(0xFFA87400), Color(0xFFC2336D)];
  double far(Color c) {
    final d = (HSLColor.fromColor(c).hue - hue).abs();
    return math.min(d, 360 - d);
  }

  return [p.accent, ...rest.where((c) => far(c) > 22)];
}

class ReplyChart extends StatefulWidget {
  const ReplyChart({super.key, required this.spec, required this.palette});
  final ChartSpec spec;
  final StephaniePalette palette;

  @override
  State<ReplyChart> createState() => _ReplyChartState();
}

class _ReplyChartState extends State<ReplyChart> {
  int? _hover;

  @override
  Widget build(BuildContext context) {
    final s = widget.spec, p = widget.palette;
    final colors = chartColors(p);
    final hover = _hover != null && _hover! < s.labels.length ? _hover : null;
    final muted = TextStyle(color: p.mutedText, fontSize: 11.5);
    Widget key(Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 9, height: 9, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 6),
          Flexible(child: Text(t, overflow: TextOverflow.ellipsis, style: muted.copyWith(color: p.text))),
        ]);
    return Semantics(
      label: '${s.title}. ${[for (var i = 0; i < s.labels.length; i++) '${s.labels[i]}: ${s.values[i].map(s.format).join('; ')}'].join(', ')}',
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: p.text.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.border),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (s.title.isNotEmpty)
            Text(s.title, style: TextStyle(color: p.text, fontSize: 14, fontWeight: FontWeight.w700)),
          if (s.kind != ChartKind.pie) ...[
            const SizedBox(height: 4),
            // Com o mouse em cima, os valores do ponto; sem ele, a legenda.
            SizedBox(
              height: 18,
              child: hover != null
                  ? Text(
                      '${s.labels[hover]} · ${[for (var k = 0; k < s.series.length; k++) '${s.series[k].isEmpty ? '' : '${s.series[k]}: '}${s.format(s.values[hover][k])}'].join(' · ')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muted.copyWith(color: p.text))
                  : s.series.length > 1
                      ? Row(children: [
                          for (var k = 0; k < s.series.length; k++)
                            Flexible(
                                child: Padding(
                                    padding: const EdgeInsets.only(right: 14),
                                    child: key(colors[k % colors.length], s.series[k]))),
                        ])
                      : null,
            ),
          ],
          const SizedBox(height: 8),
          if (s.kind == ChartKind.pie)
            Row(children: [
              SizedBox(width: 150, height: 150, child: CustomPaint(painter: _PiePainter(s, p, colors, DefaultTextStyle.of(context).style.fontFamily))),
              const SizedBox(width: 20),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final (i, l) in s.labels.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(children: [
                        Expanded(child: key(_sliceColor(colors, i), l)),
                        Text(s.format(s.values[i].first),
                            style: muted.copyWith(color: p.text, fontWeight: FontWeight.w700)),
                      ]),
                    ),
                ]),
              ),
            ])
          else
            LayoutBuilder(builder: (context, c) {
              final size = Size(c.maxWidth, 190);
              final painter = _AxisPainter(s, p, colors, hover, DefaultTextStyle.of(context).style.fontFamily);
              return MouseRegion(
                onHover: (e) {
                  final i = painter.indexAt(e.localPosition.dx, size);
                  if (i != _hover) setState(() => _hover = i);
                },
                onExit: (_) => setState(() => _hover = null),
                child: CustomPaint(size: size, painter: painter),
              );
            }),
        ]),
      ),
    );
  }
}

Color _sliceColor(List<Color> c, int i) => c[i % c.length].withValues(alpha: i < c.length ? 1 : 0.5);

class _PiePainter extends CustomPainter {
  _PiePainter(this.s, this.p, this.colors, this.font);
  final String? font;
  final ChartSpec s;
  final StephaniePalette p;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final total = s.values.fold<double>(0, (a, v) => a + v.first);
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.shortestSide / 2 - 14);
    var a = -math.pi / 2;
    final gap = s.labels.length > 1 ? 0.035 : 0.0;
    for (var i = 0; i < s.labels.length; i++) {
      final sweep = s.values[i].first / total * 2 * math.pi;
      if (sweep > gap) {
        canvas.drawArc(
            rect,
            a + gap / 2,
            sweep - gap,
            false,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 24
              ..color = _sliceColor(colors, i));
      }
      a += sweep;
    }
    // No meio, a maior fatia.
    var top = 0;
    for (var i = 1; i < s.labels.length; i++) {
      if (s.values[i].first > s.values[top].first) top = i;
    }
    final t = TextPainter(
        text: TextSpan(
            text: '${(s.values[top].first / total * 100).round()}%',
            style: TextStyle(color: p.text, fontSize: 22, fontWeight: FontWeight.w700, fontFamily: font)),
        textDirection: TextDirection.ltr)
      ..layout();
    t.paint(canvas, size.center(Offset(-t.width / 2, -t.height / 2)));
    t.dispose();
  }

  @override
  bool shouldRepaint(_PiePainter o) => o.s != s || o.p != p;
}

class _AxisPainter extends CustomPainter {
  _AxisPainter(this.s, this.p, this.colors, this.hover, this.font) {
    var lo = 0.0, hi = 0.0;
    for (final v in s.values.expand((v) => v)) {
      lo = math.min(lo, v);
      hi = math.max(hi, v);
    }
    if (hi == lo) hi = lo + 1;
    // Passo redondo: 1, 2 ou 5 vezes uma potência de 10.
    final raw = (hi - lo) / 4;
    final pow = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    step = [1, 2, 5, 10].map((m) => m * pow).firstWhere((v) => v >= raw * 0.999, orElse: () => 10 * pow);
    min = (lo / step).floor() * step;
    max = (hi / step).ceil() * step;
  }

  final ChartSpec s;
  final StephaniePalette p;
  final List<Color> colors;
  final int? hover;
  final String? font;
  late final double min, max, step;

  static const _left = 52.0, _bottom = 22.0, _top = 14.0;

  int indexAt(double x, Size size) =>
      ((x - _left) / ((size.width - _left) / s.labels.length)).floor().clamp(0, s.labels.length - 1);

  TextPainter _text(String t, Color c, {double size = 10.5, FontWeight? w, double max = double.infinity}) => TextPainter(
      text: TextSpan(text: t, style: TextStyle(color: c, fontSize: size, fontWeight: w, fontFamily: font)),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr)
    ..layout(maxWidth: max);

  @override
  void paint(Canvas canvas, Size size) {
    final plot = Rect.fromLTRB(_left, _top, size.width, size.height - _bottom);
    double y(double v) => plot.bottom - (v - min) / (max - min) * plot.height;
    final lines = ((max - min) / step).round();
    for (var i = 0; i <= lines; i++) {
      final v = min + i * step;
      final zero = v.abs() < step / 1000;
      canvas.drawLine(Offset(plot.left, y(v)), Offset(plot.right, y(v)),
          Paint()..color = p.text.withValues(alpha: zero ? 0.28 : 0.08));
      final t = _text(s.format(zero ? 0 : v), p.mutedText, max: _left - 6);
      t.paint(canvas, Offset(_left - 8 - t.width, y(v) - t.height / 2));
      t.dispose();
    }
    final n = s.labels.length, slot = plot.width / n;
    double cx(int i) => plot.left + slot * (i + 0.5);
    if (hover != null) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(plot.left + slot * hover!, plot.top - 6, slot, plot.height + 6), const Radius.circular(6)),
          Paint()..color = p.text.withValues(alpha: 0.05));
    }
    // Rótulos de baixo: pula alguns quando não cabem todos.
    final every = math.max(1, (n * 34 / plot.width).ceil());
    for (var i = 0; i < n; i += every) {
      final t = _text(s.labels[i], p.mutedText, max: slot * every - 4);
      t.paint(canvas, Offset(cx(i) - t.width / 2, plot.bottom + 6));
      t.dispose();
    }
    final k = s.series.length;
    if (s.kind == ChartKind.bars) {
      final w = math.min(34.0, (slot * 0.72 - 2 * (k - 1)) / k).clamp(1.0, 34.0);
      final group = w * k + 2 * (k - 1);
      for (var i = 0; i < n; i++) {
        for (var j = 0; j < k; j++) {
          final v = s.values[i][j], x = cx(i) - group / 2 + j * (w + 2);
          final r = Radius.circular(math.min(4, w / 2));
          final rect = Rect.fromLTRB(x, math.min(y(v), y(0)), x + w, math.max(y(v), y(0)));
          canvas.drawRRect(
              RRect.fromRectAndCorners(rect,
                  topLeft: v >= 0 ? r : Radius.zero,
                  topRight: v >= 0 ? r : Radius.zero,
                  bottomLeft: v < 0 ? r : Radius.zero,
                  bottomRight: v < 0 ? r : Radius.zero),
              Paint()..color = colors[j % colors.length].withValues(alpha: hover == null || hover == i ? 1 : 0.45));
          // Com uma série só e espaço, o valor vai em cima da barra.
          if (k == 1 && v >= 0 && slot > 38) {
            final t = _text(s.format(v), p.text, w: FontWeight.w600, max: slot);
            t.paint(canvas, Offset(cx(i) - t.width / 2, y(v) - t.height - 2));
            t.dispose();
          }
        }
      }
      return;
    }
    for (var j = 0; j < k; j++) {
      final c = colors[j % colors.length];
      final path = Path();
      for (var i = 0; i < n; i++) {
        final o = Offset(cx(i), y(s.values[i][j]));
        i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
      }
      if (k == 1) {
        final area = Path.from(path)
          ..lineTo(cx(n - 1), y(0))
          ..lineTo(cx(0), y(0))
          ..close();
        canvas.drawPath(area, Paint()..color = c.withValues(alpha: 0.12));
      }
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..color = c);
      for (var i = 0; i < n; i++) {
        if (n > 14 && i != hover && i != n - 1) continue;
        canvas.drawCircle(Offset(cx(i), y(s.values[i][j])), i == hover ? 4.5 : 3, Paint()..color = c);
      }
    }
  }

  @override
  bool shouldRepaint(_AxisPainter o) => o.s != s || o.hover != hover || o.p != p;
}
