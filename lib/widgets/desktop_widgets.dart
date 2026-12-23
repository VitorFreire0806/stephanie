import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../features/time_tools.dart';
import '../i18n/i18n.dart';
import '../theme.dart';

/// Widgets na área de trabalho (Windows): cards soltos sobre o papel de
/// parede, atrás dos programas.
///
/// Eles rodam num processo separado, sem acesso ao resto do app: a
/// janela principal manda uma "foto" dos dados em JSON ([WidgetBoardData]) e
/// recebe de volta as ações (mover, tirar, concluir tarefa…).
enum DesktopWidgetKind { clock, agenda, tasks, pc, focus }

extension DesktopWidgetInfo on DesktopWidgetKind {
  String get title => switch (this) {
        DesktopWidgetKind.clock => tr('Relógio'),
        DesktopWidgetKind.agenda => tr('Agenda de hoje'),
        DesktopWidgetKind.tasks => tr('Tarefas'),
        DesktopWidgetKind.pc => tr('Este computador'),
        DesktopWidgetKind.focus => tr('Foco'),
      };

  Size get size => switch (this) {
        DesktopWidgetKind.focus => const Size(164, 164),
        DesktopWidgetKind.tasks => const Size(344, 254),
        _ => const Size(344, 164),
      };
}

/// Espaço entre os widgets e passo da grade onde eles encaixam.
const kWidgetGap = 16.0;
const _grid = 10.0;

/// Coloca o widget dentro da tela e na grade.
Offset snapWidget(Offset at, Size size, Size screen) {
  double fit(double v, double max) => ((v / _grid).round() * _grid).clamp(0.0, math.max(0.0, max)).toDouble();
  return Offset(fit(at.dx, screen.width - size.width), fit(at.dy, screen.height - size.height));
}

/// Posição de cada widget: a escolhida pela pessoa ou, na falta dela, a
/// primeira vaga livre a partir do canto superior direito.
Map<DesktopWidgetKind, Offset> layoutWidgets(
    List<DesktopWidgetKind> kinds, Map<DesktopWidgetKind, Offset> saved, Size screen) {
  final out = <DesktopWidgetKind, Offset>{
    for (final k in kinds)
      if (saved[k] != null) k: snapWidget(saved[k]!, k.size, screen),
  };
  for (final k in kinds) {
    if (out.containsKey(k)) continue;
    Offset? spot;
    final s = k.size;
    for (var x = screen.width - 24 - s.width; x >= 0 && spot == null; x -= 180) {
      for (var y = 24.0; y + s.height <= screen.height; y += 10) {
        final r = (Offset(x, y) & s).inflate(kWidgetGap - 1);
        if (!out.entries.any((e) => r.overlaps(e.value & e.key.size))) {
          spot = Offset(x, y);
          break;
        }
      }
    }
    out[k] = spot ?? snapWidget(const Offset(24, 24), s, screen);
  }
  return out;
}

/// O que os widgets mostram.
class WidgetBoardData {
  WidgetBoardData(this.json);
  final Map<String, dynamic> json;

  static StephaniePalette _palette(Map<String, dynamic> j) {
    Color c(String k) => Color(j[k] as int);
    return StephaniePalette(
      brightness: j['dark'] == true ? Brightness.dark : Brightness.light,
      background: c('surface'),
      surface: c('surface'),
      border: c('border'),
      text: c('text'),
      mutedText: c('muted'),
      accent: c('accent'),
      networkBackground: c('surface'),
      point: c('accent'),
      line: c('accent'),
    );
  }

  static Map<String, dynamic> paletteJson(StephaniePalette p) => {
        'dark': p.brightness == Brightness.dark,
        'surface': p.surface.toARGB32(),
        'border': p.border.toARGB32(),
        'text': p.text.toARGB32(),
        'muted': p.mutedText.toARGB32(),
        'accent': p.accent.toARGB32(),
      };

  late final StephaniePalette palette = _palette(json['palette'] as Map<String, dynamic>);
  AppLanguage get language => AppLanguage.values.firstWhere((l) => l.name == json['lang'], orElse: () => AppLanguage.ptBR);

  Map<DesktopWidgetKind, Offset?> get items => {
        for (final i in (json['items'] as List? ?? const []))
          if (DesktopWidgetKind.values.any((k) => k.name == i['k']))
            DesktopWidgetKind.values.byName(i['k'] as String):
                i['x'] == null ? null : Offset((i['x'] as num).toDouble(), (i['y'] as num).toDouble()),
      };

  List<String> get zones => [for (final z in (json['zones'] as List? ?? const [])) '$z'];
  List<Map<String, dynamic>> get tasks => [for (final t in (json['tasks'] as List? ?? const [])) t as Map<String, dynamic>];
  List<Map<String, dynamic>> get agenda => [for (final t in (json['agenda'] as List? ?? const [])) t as Map<String, dynamic>];
  bool get hasCalendar => json['hasCalendar'] == true;
  Map<String, dynamic> get pc => json['pc'] as Map<String, dynamic>? ?? const {};
  Map<String, dynamic> get focus => json['focus'] as Map<String, dynamic>? ?? const {};
}

/// O quadro inteiro (transparente) com os widgets em cima.
class WidgetBoard extends StatefulWidget {
  const WidgetBoard({super.key, required this.data, required this.onAction, required this.onShape, this.clock});
  final WidgetBoardData data;
  final void Function(Map<String, dynamic> action) onAction;

  /// Onde estão os widgets: fora deles, os cliques vão para a área de trabalho.
  final void Function(List<Rect> rects) onShape;

  /// Só para testes e imagens.
  final DateTime Function()? clock;

  @override
  State<WidgetBoard> createState() => _WidgetBoardState();
}

class _WidgetBoardState extends State<WidgetBoard> {
  final _moved = <DesktopWidgetKind, Offset>{};
  DesktopWidgetKind? _dragging, _hover;
  Offset _dragAt = Offset.zero;
  List<Rect> _sent = const [];
  late final Timer _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  void _shape(List<Rect> r) {
    if (r.length == _sent.length && [for (var i = 0; i < r.length; i++) r[i] == _sent[i]].every((x) => x)) return;
    _sent = r;
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onShape(r));
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.data, p = d.palette;
    final now = (widget.clock ?? DateTime.now)();
    return LayoutBuilder(builder: (context, c) {
      final screen = c.biggest;
      final items = d.items;
      final at = layoutWidgets(items.keys.toList(), {
        for (final e in items.entries)
          if ((_moved[e.key] ?? e.value) != null) e.key: _moved[e.key] ?? e.value!,
      }, screen);
      // Arrastando, a janela inteira pega o mouse; parada, só os widgets.
      _shape(_dragging != null ? [Offset.zero & screen] : [for (final e in at.entries) e.value & e.key.size]);
      return Stack(children: [
        for (final e in at.entries)
          Positioned(
            key: ValueKey(e.key),
            left: _dragging == e.key ? _dragAt.dx : e.value.dx,
            top: _dragging == e.key ? _dragAt.dy : e.value.dy,
            width: e.key.size.width,
            height: e.key.size.height,
            child: MouseRegion(
              onEnter: (_) => setState(() => _hover = e.key),
              onExit: (_) => setState(() => _hover = _hover == e.key ? null : _hover),
              child: GestureDetector(
                onPanStart: (_) => setState(() {
                  _dragging = e.key;
                  _dragAt = e.value;
                }),
                onPanUpdate: (u) => setState(() => _dragAt += u.delta),
                onPanCancel: () => setState(() => _dragging = null),
                onPanEnd: (_) {
                  final to = snapWidget(_dragAt, e.key.size, screen);
                  setState(() {
                    // Todos ficam onde estão: mover um não empurra os outros.
                    _moved
                      ..addAll(at)
                      ..[e.key] = to;
                    _dragging = null;
                  });
                  widget.onAction({
                    'do': 'layout',
                    'items': [
                      for (final k in at.keys) {'k': k.name, 'x': _moved[k]!.dx, 'y': _moved[k]!.dy},
                    ],
                  });
                },
                child: Stack(children: [
                  Positioned.fill(child: _card(e.key, d, p, now)),
                  if (_hover == e.key && _dragging == null)
                    Positioned(
                      right: 10,
                      top: 10,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => widget.onAction({'do': 'remove', 'k': e.key.name}),
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(color: p.surface, shape: BoxShape.circle, border: Border.all(color: p.border)),
                          child: Icon(Icons.close_rounded, size: 14, color: p.mutedText, semanticLabel: tr('Remover')),
                        ),
                      ),
                    ),
                ]),
              ),
            ),
          ),
      ]);
    });
  }

  Widget _card(DesktopWidgetKind k, WidgetBoardData d, StephaniePalette p, DateTime now) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: p.surface.withValues(alpha: p.brightness == Brightness.dark ? 0.82 : 0.88),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: p.border),
        ),
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: switch (k) {
          DesktopWidgetKind.clock => _clock(d, p, now),
          DesktopWidgetKind.agenda => _agenda(d, p, now),
          DesktopWidgetKind.tasks => _tasks(d, p),
          DesktopWidgetKind.pc => _pc(d, p),
          DesktopWidgetKind.focus => _focus(d, p, now),
        },
      );

  static const _tab = [FontFeature.tabularFigures()];

  Widget _title(String t, StephaniePalette p, {String? right}) => Row(children: [
        Expanded(
          child: Text(t.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.accent, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
        ),
        if (right != null)
          Padding(
            padding: const EdgeInsets.only(right: 22),
            child: Text(right, style: TextStyle(color: p.mutedText, fontSize: 11.5, fontFeatures: _tab)),
          ),
      ]);

  Widget _clock(WidgetBoardData d, StephaniePalette p, DateTime now) {
    final zones = d.zones.take(3).toList();
    return Row(children: [
      Expanded(
        flex: 5,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
          FittedBox(
            child: Text('${two(now.hour)}:${two(now.minute)}',
                style: TextStyle(
                    color: p.text, fontSize: 62, height: 1.05, fontWeight: FontWeight.w600, letterSpacing: -1, fontFeatures: _tab)),
          ),
          const SizedBox(height: 4),
          Text('${shortWeekdays()[now.weekday - 1]}, ${now.day} ${shortMonths()[now.month - 1]}',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.accent, fontSize: 15, fontWeight: FontWeight.w500)),
        ]),
      ),
      if (zones.isNotEmpty) ...[
        const SizedBox(width: 16),
        Expanded(
          flex: 3,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (final z in zones)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(zoneCity(z),
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.mutedText, fontSize: 11, height: 1.2)),
                      Text(
                          switch (nowIn(z, at: now)) {
                            final t? => '${two(t.hour)}:${two(t.minute)}',
                            _ => '—',
                          },
                          style: TextStyle(color: p.text, fontSize: 15, height: 1.2, fontWeight: FontWeight.w600, fontFeatures: _tab)),
                    ]),
                  ),
                ]),
              ),
          ]),
        ),
      ],
    ]);
  }

  Widget _empty(String t, StephaniePalette p) =>
      Expanded(child: Align(alignment: Alignment.centerLeft, child: Text(t, style: TextStyle(color: p.mutedText, fontSize: 13, height: 1.35))));

  Widget _agenda(WidgetBoardData d, StephaniePalette p, DateTime now) {
    final all = d.agenda;
    // Some da lista uma hora depois de começar.
    final next = [
      for (final e in all)
        if (e['allDay'] == true ||
            DateTime.fromMillisecondsSinceEpoch(e['at'] as int).add(const Duration(hours: 1)).isAfter(now))
          e
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title(DesktopWidgetKind.agenda.title, p, right: next.length > 3 ? '+${next.length - 3}' : null),
      if (next.isEmpty)
        _empty(all.isEmpty && !d.hasCalendar ? tr('Conecte uma agenda em Configurações > Agendas.') : tr('Nada mais por hoje.'), p)
      else ...[
        const SizedBox(height: 10),
        for (final e in next.take(3))
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Row(children: [
              Container(
                  width: 3, height: 22, decoration: BoxDecoration(color: Color(e['color'] as int? ?? p.accent.toARGB32()), borderRadius: BorderRadius.circular(2))),
              const SizedBox(width: 9),
              SizedBox(
                width: 62,
                child: Text(
                    e['allDay'] == true
                        ? tr('dia todo')
                        : switch (DateTime.fromMillisecondsSinceEpoch(e['at'] as int)) { final t => '${two(t.hour)}:${two(t.minute)}' },
                    maxLines: 1,
                    style: TextStyle(color: p.mutedText, fontSize: 13, fontFeatures: _tab)),
              ),
              Expanded(
                child: Text('${e['title']}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontSize: 14, fontWeight: FontWeight.w500)),
              ),
            ]),
          ),
      ],
    ]);
  }

  Widget _tasks(WidgetBoardData d, StephaniePalette p) {
    final all = d.tasks;
    final done = all.where((t) => t['done'] == true).length;
    // As que faltam primeiro.
    final list = [...all.where((t) => t['done'] != true), ...all.where((t) => t['done'] == true)];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title(DesktopWidgetKind.tasks.title, p, right: all.isEmpty ? null : '$done/${all.length}'),
      if (all.isEmpty)
        _empty(tr('Nenhuma tarefa. Peça à assistente para anotar.'), p)
      else ...[
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
              value: done / all.length, minHeight: 4, color: p.accent, backgroundColor: p.text.withValues(alpha: 0.1)),
        ),
        const SizedBox(height: 6),
        for (final t in list.take(6))
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => widget.onAction({'do': 'task', 'id': t['id']}),
            child: SizedBox(
              height: 30,
              child: Row(children: [
                Icon(t['done'] == true ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    size: 19, color: t['done'] == true ? p.accent : p.mutedText),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('${t['text']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: t['done'] == true ? p.mutedText : p.text,
                          fontSize: 14,
                          decoration: t['done'] == true ? TextDecoration.lineThrough : null)),
                ),
              ]),
            ),
          ),
      ],
    ]);
  }

  Widget _pc(WidgetBoardData d, StephaniePalette p) {
    double? v(String k) => (d.pc[k] as num?)?.toDouble();
    final gauges = [
      ('CPU', v('cpu')),
      (tr('Memória'), v('mem')),
      (tr('Disco'), v('disk')),
      if (v('battery') != null) (tr('Bateria'), v('battery')),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title(DesktopWidgetKind.pc.title, p, right: v('temp') == null ? null : '${v('temp')!.round()} °C'),
      Expanded(
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          for (final (i, (name, value)) in gauges.indexed)
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                SizedBox(
                  width: 62,
                  height: 62,
                  child: CustomPaint(
                    painter: _Gauge(value, p, low: i == 3),
                    child: Center(
                        child: Text(value == null ? '—' : '${value.round()}',
                            style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w600, fontFeatures: _tab))),
                  ),
                ),
                const SizedBox(height: 5),
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.mutedText, fontSize: 11.5)),
              ]),
            ),
        ]),
      ),
    ]);
  }

  Widget _focus(WidgetBoardData d, StephaniePalette p, DateTime now) {
    final f = d.focus;
    final running = f['running'] == true;
    final length = f['length'] as int? ?? 1500000;
    var left = f['left'] as int? ?? length;
    if (running) left = math.max(0, (f['end'] as int? ?? 0) - now.millisecondsSinceEpoch);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title(DesktopWidgetKind.focus.title, p),
      const SizedBox(height: 6),
      Expanded(
        child: Center(
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => widget.onAction({'do': 'timer'}),
            child: SizedBox(
              width: 104,
              height: 104,
              child: CustomPaint(
                painter: _Gauge(length <= 0 ? 0 : left / length * 100, p, plain: true),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(formatDuration(Duration(milliseconds: left)),
                      style: TextStyle(
                          color: p.text, fontSize: left >= 3600000 ? 17 : 23, fontWeight: FontWeight.w600, fontFeatures: _tab)),
                  Icon(running ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 20, color: p.accent),
                ]),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}

class _Gauge extends CustomPainter {
  _Gauge(this.value, this.p, {this.plain = false, this.low = false});
  final double? value;
  final StephaniePalette p;

  /// Sem as cores de atenção (timer).
  final bool plain;

  /// Baixo é que é ruim (bateria).
  final bool low;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width * 0.085;
    final r = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - w / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, 2 * math.pi, false, paint..color = p.text.withValues(alpha: 0.1));
    final v = value;
    if (v == null || v <= 0) return;
    final risk = low ? 100 - v : v;
    final c = plain
        ? p.accent
        : risk >= 90
            ? StephaniePalette.bad
            : risk >= 80
                ? StephaniePalette.warn
                : p.accent;
    canvas.drawArc(r, -math.pi / 2, 2 * math.pi * (v / 100).clamp(0.0, 1.0), false, paint..color = c);
  }

  @override
  bool shouldRepaint(_Gauge o) => o.value != value || o.p != p;
}

/// O programa que roda na janela dos widgets.
class DesktopWidgetsApp extends StatefulWidget {
  const DesktopWidgetsApp({super.key});

  @override
  State<DesktopWidgetsApp> createState() => _DesktopWidgetsAppState();
}

class _DesktopWidgetsAppState extends State<DesktopWidgetsApp> {
  static const _channel = MethodChannel('stephanie/widgets');
  WidgetBoardData? _data;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'state') _set('${call.arguments}');
      return null;
    });
    _channel.invokeMethod<String>('ready').then((s) => _set(s ?? ''));
  }

  void _set(String s) {
    if (s.isEmpty || !mounted) return;
    final d = WidgetBoardData(jsonDecode(s) as Map<String, dynamic>);
    if (I18n.language != d.language || _data == null) I18n.set(d.language);
    setState(() => _data = d);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      color: Colors.transparent,
      theme: d?.palette.toThemeData(),
      home: Material(
        type: MaterialType.transparency,
        child: d == null
            ? const SizedBox.expand()
            : WidgetBoard(
                data: d,
                onAction: (a) => _channel.invokeMethod<void>('action', jsonEncode(a)),
                onShape: (rects) => _channel.invokeMethod<void>(
                    'shape',
                    Float64List.fromList([
                      for (final r in rects) ...[r.left, r.top, r.width, r.height],
                    ])),
              ),
      ),
    );
  }
}
