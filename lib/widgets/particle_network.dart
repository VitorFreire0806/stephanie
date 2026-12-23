import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../theme.dart';
import 'package:stephanie/i18n/i18n.dart';

/// Rede de partículas 3D: 500 pontos soltos num cubo invisível de 800 unidades,
/// ligados quando ficam a menos de 150 unidades um do outro.
class ParticleNetwork extends StatefulWidget {
  const ParticleNetwork(
      {super.key,
      required this.palette,
      this.excited,
      this.pulse,
      this.overlay,
      this.actions = const [],
      this.leftActions = const []});

  final StephaniePalette palette;

  /// Enquanto for true (a assistente pensando), a rede acelera e brilha mais.
  final ValueListenable<bool>? excited;

  /// Volume da voz agora (0 a 1): a rede pulsa junto, quando você fala e
  /// quando ela fala.
  final ValueListenable<double>? pulse;

  /// Conteúdo desenhado por cima da rede (a conversa).
  final Widget? overlay;

  /// Botões extras no canto, à esquerda do pausar.
  final List<Widget> actions;

  /// Botões no canto superior esquerdo (bastidores, projetos).
  final List<Widget> leftActions;

  /// Quantas vezes mais rápido a rede gira e se move enquanto pensa.
  static const thinkingSpeed = 3.5;

  @override
  State<ParticleNetwork> createState() => _ParticleNetworkState();
}

class _ParticleNetworkState extends State<ParticleNetwork>
    with WidgetsBindingObserver {
  final _sim = _Simulation();
  final _frame = _FrameNotifier();

  /// Instante do último quadro; null quando a rede acabou de (re)começar.
  Duration? _last;
  bool _running = false;
  int? _frameId;
  Timer? _wait;

  /// Espera entre os quadros quando a rede está calma. Com o quadro seguinte
  /// da tela, dá cerca de 30 por segundo, metade do trabalho de 60.
  static const _calmWait = Duration(milliseconds: 20);

  /// Fora da tela (outra aba por cima, por exemplo).
  bool _muted = false;

  /// Velocidade atual (1 = normal). Muda aos poucos até o alvo.
  double _speed = 1;

  /// Pausa pedida pelo botão.
  bool _userPaused = false;

  /// Janela minimizada ou fora de foco total.
  bool _appHidden = false;

  /// Preferência do sistema por movimento reduzido.
  bool _reduceMotion = false;

  /// Com movimento reduzido a rede começa parada; o botão ainda permite tocar.
  bool _playedDespiteReducedMotion = false;

  bool get _shouldRun =>
      !_userPaused &&
      !_appHidden &&
      !_muted &&
      (!_reduceMotion || _playedDespiteReducedMotion);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _muted = !TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appHidden = state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    _sync();
  }

  void _sync() {
    if (_shouldRun == _running) return;
    _running = _shouldRun;
    if (_running) {
      _last = null;
      _requestFrame();
    } else {
      _cancelFrame();
    }
  }

  void _requestFrame() =>
      _frameId = SchedulerBinding.instance.scheduleFrameCallback(_onFrame);

  void _cancelFrame() {
    _wait?.cancel();
    if (_frameId != null) SchedulerBinding.instance.cancelFrameCallbackWithId(_frameId!);
    _frameId = null;
  }

  void _onFrame(Duration now) {
    _frameId = null;
    _advance(now - (_last ?? now));
    _last = now;
    // Pensando ou falando, a rede é rápida e usa todos os quadros da tela.
    final lively = (widget.excited?.value ?? false) || _speed > 1.05 || _sim.pulse > 0.01;
    if (lively) {
      _requestFrame();
    } else {
      _wait = Timer(_calmWait, _requestFrame);
    }
  }

  void _advance(Duration elapsed) {
    // Movimento pelo tempo real decorrido, não pela taxa de quadros.
    final dt = elapsed.inMicroseconds / 1e6;
    final step = dt.clamp(0.0, 0.05);
    // Aproximação exponencial: acelera e desacelera de forma suave,
    // sem depender da taxa de quadros.
    final thinking = widget.excited?.value ?? false;
    final target = thinking ? ParticleNetwork.thinkingSpeed : 1.0;
    _speed += (target - _speed) * (1 - math.exp(-step * 2.5));
    _sim.energy =
        ((_speed - 1) / (ParticleNetwork.thinkingSpeed - 1)).clamp(0.0, 1.0);
    // Pulso: sobe rápido com a voz e desce devagar.
    final level = (widget.pulse?.value ?? 0).clamp(0.0, 1.0);
    final rate = level > _sim.pulse ? 18.0 : 4.0;
    _sim.pulse += (level - _sim.pulse) * (1 - math.exp(-step * rate));
    _sim.step(step * _speed);
    _frame.tick();
  }

  void _togglePause() {
    setState(() {
      if (_reduceMotion && !_playedDespiteReducedMotion && !_userPaused) {
        _playedDespiteReducedMotion = true;
      } else {
        _userPaused = !_userPaused;
      }
    });
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelFrame();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final running = _shouldRun;
    return LayoutBuilder(builder: (context, box) => _build(p, running, box.maxWidth));
  }

  Widget _build(StephaniePalette p, bool running, double width) {
    // Sem espaço para todos os botões numa linha (rede estreita), os da
    // esquerda ficam em coluna, para não encostar nos da direita.
    const button = 44.0;
    final needed = 28 + (widget.leftActions.length + widget.actions.length + 1) * (button + 8) + 16;
    final vertical = width < needed;
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.networkBackground,
          border: Border.all(color: p.border),
          borderRadius: BorderRadius.circular(28),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Só a rede é redesenhada a cada quadro.
            RepaintBoundary(
              child: CustomPaint(
                painter: _NetworkPainter(_sim, _frame, p, MediaQuery.devicePixelRatioOf(context)),
                isComplex: true,
                willChange: true,
              ),
            ),
            if (widget.overlay != null) widget.overlay!,
            if (widget.leftActions.isNotEmpty)
              Positioned(
                left: 14,
                top: 14,
                child: Flex(
                  direction: vertical ? Axis.vertical : Axis.horizontal,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < widget.leftActions.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8, height: 8),
                      widget.leftActions[i],
                    ],
                  ],
                ),
              ),
            Positioned(
              right: 14,
              top: 14,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final a in widget.actions) ...[
                    a,
                    const SizedBox(width: 8)
                  ],
                  NetworkButton(
                    icon: running
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    label: running ? tr('Pausar animação') : tr('Retomar animação'),
                    palette: p,
                    onPressed: _togglePause,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FrameNotifier extends ChangeNotifier {
  void tick() => notifyListeners();
}

/// Botão redondo pequeno usado no canto da rede (pausar, histórico…).
class NetworkButton extends StatelessWidget {
  const NetworkButton({
    super.key,
    required this.icon,
    required this.label,
    required this.palette,
    required this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final StephaniePalette palette;
  final VoidCallback onPressed;

  /// Destacado quando o que ele controla está aberto.
  final bool active;

  @override
  Widget build(BuildContext context) {
    final dark = palette.brightness == Brightness.dark;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        toggled: active,
        label: label,
        child: Material(
          color: active
              ? palette.accent.withValues(alpha: 0.18)
              : (dark ? Colors.white : Colors.black).withValues(alpha: 0.06),
          shape: CircleBorder(
            side: BorderSide(
                color: active
                    ? palette.accent.withValues(alpha: 0.5)
                    : Colors.transparent),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 32,
              height: 32,
              child: Icon(
                icon,
                size: 18,
                color: dark && !active
                    ? palette.accent.withValues(alpha: 0.8)
                    : palette.accent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Estado das partículas, em unidades do mundo.
class _Simulation {
  _Simulation() {
    final rnd = math.Random();
    for (var i = 0; i < count * 3; i++) {
      pos[i] = (rnd.nextDouble() * 2 - 1) * half;
      vel[i] = (rnd.nextDouble() * 2 - 1) * maxSpeed;
    }
  }

  static const count = 500;
  static const half = 400.0; // cubo de 800 unidades
  static const maxSpeed = 60.0; // unidades por segundo
  static const linkDistance = 150.0;
  static const spin = 0.1; // rad/s no eixo vertical

  final pos = Float64List(count * 3);
  final vel = Float64List(count * 3);
  double angle = 0;

  /// 0 = calma, 1 = pensando: aumenta o brilho.
  double energy = 0;

  /// Pulso da voz (0 a 1): a rede cresce um pouco no ritmo da fala.
  double pulse = 0;

  void step(double dt) {
    for (var i = 0; i < count * 3; i++) {
      var p = pos[i] + vel[i] * dt;
      if (p > half) {
        p = half;
        vel[i] = -vel[i].abs();
      } else if (p < -half) {
        p = -half;
        vel[i] = vel[i].abs();
      }
      pos[i] = p;
    }
    angle = (angle + spin * dt) % (math.pi * 2);
  }
}

class _NetworkPainter extends CustomPainter {
  _NetworkPainter(this.sim, Listenable repaint, this.palette, this.pixelRatio)
      : super(repaint: repaint);

  final _Simulation sim;
  final StephaniePalette palette;
  final double pixelRatio;

  // Tudo vai para a placa de vídeo numa malha só. Traçar as cerca de 3 mil
  // linhas com drawRawPoints ocupava um núcleo inteiro do processador.
  final _links = _Mesh();
  final _halos = _Mesh();
  final _dots = _Mesh();
  final _screen = Float32List(_Simulation.count * 2);

  static const _cameraZ = 1750.0;
  static final _tanHalfFov = math.tan(45 * math.pi / 180 / 2);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final cx = w / 2, cy = h / 2;
    final rect = Offset.zero & size;

    // Brilho radial discreto nos temas escuros.
    final glow = palette.glow;
    if (glow != null) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.radial(
            Offset(cx, cy),
            math.min(w, h) * 0.62,
            [
              glow.withValues(alpha: 0.13 + 0.14 * sim.energy),
              glow.withValues(alpha: 0.0)
            ],
          ),
      );
    }

    // Perspectiva: FOV 45°, câmera em Z = 1750 olhando para o centro.
    // A menor dimensão do cartão define a escala, preservando as proporções.
    final focal = (math.min(w, h) / 2) / _tanHalfFov * (1 + 0.12 * sim.pulse);
    final c = math.cos(sim.angle), s = math.sin(sim.angle);
    final pos = sim.pos;
    const n = _Simulation.count;

    for (var i = 0; i < n; i++) {
      final x = pos[i * 3], y = pos[i * 3 + 1], z = pos[i * 3 + 2];
      final rx = x * c + z * s;
      final rz = -x * s + z * c;
      final k = focal / (_cameraZ - rz);
      _screen[i * 2] = cx + rx * k;
      _screen[i * 2 + 1] = cy - y * k;
    }

    // Distâncias em 3D (a rotação não muda as distâncias).
    final halo = palette.lineHalo;
    final soft = 0.5 / pixelRatio;
    final lineWidth = halo != null ? 0.6 : 0.7;
    _links.clear();
    _halos.clear();
    const maxD = _Simulation.linkDistance;
    const maxD2 = maxD * maxD;
    for (var i = 0; i < n; i++) {
      final xi = pos[i * 3], yi = pos[i * 3 + 1], zi = pos[i * 3 + 2];
      for (var j = i + 1; j < n; j++) {
        final dx = pos[j * 3] - xi;
        if (dx > maxD || dx < -maxD) continue;
        final dy = pos[j * 3 + 1] - yi;
        if (dy > maxD || dy < -maxD) continue;
        final dz = pos[j * 3 + 2] - zi;
        final d2 = dx * dx + dy * dy + dz * dz;
        if (d2 >= maxD2) continue;
        final opacity = 1 - math.sqrt(d2) / maxD;
        final x1 = _screen[i * 2], y1 = _screen[i * 2 + 1];
        final x2 = _screen[j * 2], y2 = _screen[j * 2 + 1];
        if (halo != null) _halos.line(x1, y1, x2, y2, 1.5, soft, halo, opacity * 0.55);
        _links.line(x1, y1, x2, y2, lineWidth, soft, palette.line, opacity);
      }
    }

    _dots.clear();
    for (var i = 0; i < n; i++) {
      _dots.dot(_screen[i * 2], _screen[i * 2 + 1], 1.1, soft, palette.point, 0.9);
    }
    _halos.draw(canvas);
    _links.draw(canvas);
    _dots.draw(canvas);
  }

  @override
  bool shouldRepaint(covariant _NetworkPainter old) =>
      old.palette != palette || old.sim != sim || old.pixelRatio != pixelRatio;
}

/// Malha de triângulos reaproveitada a cada quadro. As bordas somem aos poucos
/// (até [soft] além da forma), o que substitui a suavização das linhas.
class _Mesh {
  static const _maxVertices = 65535; // os índices têm 16 bits

  var _xy = Float32List(8192);
  var _color = Int32List(4096);
  var _index = Uint16List(8192);
  int _vertices = 0, _indices = 0;

  void clear() => _vertices = _indices = 0;

  bool _reserve(int vertices, int indices) {
    if (_vertices + vertices > _maxVertices) return false;
    if (_vertices + vertices > _color.length) {
      _xy = Float32List(_xy.length * 2)..setAll(0, _xy);
      _color = Int32List(_color.length * 2)..setAll(0, _color);
    }
    if (_indices + indices > _index.length) {
      _index = Uint16List(_index.length * 2)..setAll(0, _index);
    }
    return true;
  }

  void _vertex(double x, double y, int color) {
    _xy[_vertices * 2] = x;
    _xy[_vertices * 2 + 1] = y;
    _color[_vertices++] = color;
  }

  static int _argb(Color c, double alpha) =>
      ((alpha.clamp(0.0, 1.0) * c.a * 255).round() << 24) | (c.toARGB32() & 0xffffff);

  void line(double x1, double y1, double x2, double y2, double width, double soft, Color c, double alpha) {
    final dx = x2 - x1, dy = y2 - y1;
    final length = math.sqrt(dx * dx + dy * dy);
    if (length < 0.01 || !_reserve(6, 12)) return;
    // Do centro (cor cheia) até a borda (transparente), com a mesma tinta
    // total de uma linha comum dessa largura.
    final reach = width / 2 + soft;
    final nx = -dy / length * reach, ny = dx / length * reach;
    final core = _argb(c, alpha * math.min(1, width / reach)), edge = _argb(c, 0);
    final v = _vertices;
    _vertex(x1 + nx, y1 + ny, edge);
    _vertex(x2 + nx, y2 + ny, edge);
    _vertex(x1, y1, core);
    _vertex(x2, y2, core);
    _vertex(x1 - nx, y1 - ny, edge);
    _vertex(x2 - nx, y2 - ny, edge);
    for (var k = v; k <= v + 2; k += 2) {
      _index[_indices++] = k;
      _index[_indices++] = k + 1;
      _index[_indices++] = k + 2;
      _index[_indices++] = k + 1;
      _index[_indices++] = k + 3;
      _index[_indices++] = k + 2;
    }
  }

  static const _sides = 8;
  static final _circle = [
    for (var k = 0; k < _sides; k++)
      Offset(math.cos(k * 2 * math.pi / _sides), math.sin(k * 2 * math.pi / _sides))
  ];

  void dot(double x, double y, double radius, double soft, Color c, double alpha) {
    if (!_reserve(1 + _sides * 2, _sides * 9)) return;
    final core = _argb(c, alpha), edge = _argb(c, 0);
    final inner = math.max(0.0, radius - soft), outer = radius + soft;
    final v = _vertices;
    _vertex(x, y, core);
    for (final o in _circle) {
      _vertex(x + o.dx * inner, y + o.dy * inner, core);
      _vertex(x + o.dx * outer, y + o.dy * outer, edge);
    }
    for (var k = 0; k < _sides; k++) {
      final a = v + 1 + k * 2, b = v + 1 + (k + 1) % _sides * 2;
      _index[_indices++] = v;
      _index[_indices++] = a;
      _index[_indices++] = b;
      _index[_indices++] = a;
      _index[_indices++] = a + 1;
      _index[_indices++] = b;
      _index[_indices++] = a + 1;
      _index[_indices++] = b + 1;
      _index[_indices++] = b;
    }
  }

  void draw(Canvas canvas) {
    if (_indices == 0) return;
    final mesh = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(_xy, 0, _vertices * 2),
      colors: Int32List.sublistView(_color, 0, _vertices),
      indices: Uint16List.sublistView(_index, 0, _indices),
    );
    canvas.drawVertices(mesh, BlendMode.dst, Paint());
    mesh.dispose();
  }
}
