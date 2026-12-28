import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../features/time_tools.dart';
import '../i18n/i18n.dart';
import '../system/desktop_shell.dart';
import '../system/system_monitor.dart';
import '../theme.dart';
import '../voice/dictation.dart';
import 'chat_overlay.dart';
import 'particle_network.dart';
import 'subscription_rings.dart';

/// Modo notch (beta): a Stephanie como uma ilha preta colada no topo da tela,
/// no lugar onde o MacBook tem o notch.
///
/// A janela é transparente e não muda de tamanho; a ilha é desenhada dentro
/// dela e cresce e encolhe com uma mola (por isso a animação é fluida). Fora
/// da ilha a janela é recortada, então os cliques passam para os programas de
/// baixo. A técnica foi inspirada no Coucou (github.com/Louis-CFM/coucou, MIT),
/// com código próprio.
///
/// Fechada, ela mostra a bolinha e a hora (ou o timer, ou "Pensando…"). Com o
/// mouse em cima ela espia e, com o mouse parado, abre. Aberta, tem três
/// páginas: Conversa, Painel (Meu PC, Foco e Agentes) e Relógios. Avisos
/// (timer, agente, resposta) abrem a ilha sozinhos por alguns segundos.
class NotchView extends StatefulWidget {
  const NotchView({super.key, required this.promptBar});

  /// Caixa de texto da conversa (a mesma da janela normal).
  final Widget promptBar;

  @override
  State<NotchView> createState() => _NotchViewState();
}

// Tamanhos da ilha, em pixels lógicos (a janela tem 720×520).
const _closed = Size(236, 34);
const _peek = Size(256, 38);
const _alert = Size(400, 74);
const _openW = 640.0;
const _openH = [490.0, 300.0, 300.0]; // conversa, painel, relógios
const _ringsH = 62.0; // faixa das assinaturas, no painel

double _radiusFor(Size s) => s.height < 50 ? 13 : (s.height < 100 ? 24 : 26);
double _shoulderFor(double h) => h < 50 ? 9 : 14;

/// Um valor que cresce com mola (passa um pouco do ponto e volta, como no
/// iPhone) e encolhe por uma curva com hora marcada, sem passar do ponto.
class _Motion {
  _Motion(this.value) : target = value;

  double value, target;
  double _v = 0, _from = 0, _elapsed = 0;
  bool _curve = false;

  static const _omega = 2 * math.pi / 0.5, _zeta = 0.72;
  static const _closeSeconds = 0.34;
  static const _closeCurve = Cubic(0.32, 0.72, 0, 1);

  bool get done => !_curve && _v == 0 && value == target;

  void to(double t, {required bool grow}) {
    if (t == target) return;
    target = t;
    if (grow) {
      _curve = false;
    } else {
      _curve = true;
      _from = value;
      _elapsed = 0;
      _v = 0;
    }
  }

  void step(double dt) {
    if (_curve) {
      _elapsed += dt;
      final k = (_elapsed / _closeSeconds).clamp(0.0, 1.0);
      value = _from + (target - _from) * _closeCurve.transform(k);
      if (k >= 1) {
        _curve = false;
        value = target;
      }
      return;
    }
    final n = math.max(1, (dt * 240).ceil());
    final h = dt / n;
    for (var i = 0; i < n; i++) {
      final acc = _omega * _omega * (target - value) - 2 * _zeta * _omega * _v;
      _v += acc * h;
      value += _v * h;
    }
    if ((target - value).abs() < 0.05 && _v.abs() < 0.5) {
      value = target;
      _v = 0;
    }
  }
}

enum _Mode { closed, peek, alert, open }

class _NotchViewState extends State<NotchView> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker = createTicker(_tick);
  final _w = _Motion(_closed.width), _h = _Motion(_closed.height), _r = _Motion(_radiusFor(_closed));
  Duration _last = Duration.zero;
  Size _target = _closed;
  double _windowW = 720;
  bool _hovering = false;
  Timer? _collapse, _hover, _alertTimer;
  NotchAlert? _shownAlert;
  AppController? _app;
  bool _wasThinking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.read(context);
    if (_app == app) return;
    _app?.notchAlert.removeListener(_onAlert);
    _app?.chat.thinking.removeListener(_onThinking);
    _app?.dictation.removeListener(_onDictation);
    _app = app;
    app.dictation.addListener(_onDictation);
    app.notchAlert.addListener(_onAlert);
    app.chat.thinking.addListener(_onThinking);
    _wasThinking = app.chat.thinking.value;
    // Começa pelo recorte da ilha fechada.
    WidgetsBinding.instance.addPostFrameCallback((_) => _sendShape(_rectFor(_target)));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_key);
    _app?.notchAlert.removeListener(_onAlert);
    _app?.chat.thinking.removeListener(_onThinking);
    _app?.dictation.removeListener(_onDictation);
    _collapse?.cancel();
    _hover?.cancel();
    _alertTimer?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  // A janela perdeu o foco (clique em outro programa) com o mouse fora: fecha.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive && !_hovering) _app?.setNotchExpanded(false);
  }

  void _onAlert() {
    final a = _app?.notchAlert.value;
    if (a == null || !mounted) return;
    if (_app!.notchExpanded) return; // aberta, a pessoa já está vendo
    setState(() => _shownAlert = a);
    _armAlertTimer();
  }

  // Começou ou terminou de ditar: a ilha mostra "Ouvindo…".
  void _onDictation() {
    if (!mounted) return;
    if (_app!.dictation.active) {
      _alertTimer?.cancel();
      _shownAlert = null;
    }
    setState(() {});
  }

  void _armAlertTimer() {
    _alertTimer?.cancel();
    _alertTimer = Timer(const Duration(milliseconds: 5200), () {
      if (!mounted) return;
      if (_hovering) return _armAlertTimer(); // lendo: espera
      setState(() => _shownAlert = null);
    });
  }

  // Terminou de responder com a ilha fechada: avisa.
  void _onThinking() {
    final now = _app!.chat.thinking.value;
    if (_wasThinking && !now && !_app!.notchExpanded) {
      _app!.showNotchAlert(tr('Resposta pronta'), tr('Clique para ver a resposta.'),
          icon: Icons.chat_bubble_outline_rounded, page: 0);
    }
    _wasThinking = now;
  }

  void _open(AppController app, {int? page}) {
    _collapse?.cancel();
    _hover?.cancel();
    _alertTimer?.cancel();
    _shownAlert = null;
    if (page != null) app.setNotchPage(page);
    app.setNotchExpanded(true);
    setState(() {});
  }

  void _close(AppController app) {
    _hover?.cancel();
    _collapse?.cancel();
    app.setNotchExpanded(false);
  }

  void _enter(AppController app) {
    _collapse?.cancel();
    if (!_hovering) setState(() => _hovering = true);
    if (app.notchExpanded || _shownAlert != null) return;
    // Com o mouse parado em cima por meio segundo, ela abre. Esperar deixa a
    // pessoa passar o mouse por cima sem a ilha abrir no caminho.
    _hover?.cancel();
    _hover = Timer(const Duration(milliseconds: 550), () {
      if (mounted && _hovering) _open(app);
    });
  }

  /// Fecha pouco depois de o mouse sair, menos quando ela está pensando ou a
  /// pessoa está escrevendo.
  void _exit(AppController app) {
    _hover?.cancel();
    if (_hovering) setState(() => _hovering = false);
    _collapse?.cancel();
    _collapse = Timer(const Duration(milliseconds: 900), () {
      if (!mounted || _hovering) return;
      final typing = FocusManager.instance.primaryFocus?.context?.widget is EditableText;
      if (app.chat.thinking.value || typing) return;
      app.setNotchExpanded(false);
    });
  }

  _Mode _modeOf(AppController app) {
    if (app.notchExpanded) return _Mode.open;
    if (_shownAlert != null) return _Mode.alert;
    return _hovering || app.dictation.active ? _Mode.peek : _Mode.closed;
  }

  Size _sizeOf(_Mode m, AppController app) => switch (m) {
        _Mode.closed => _closed,
        _Mode.peek => _peek,
        _Mode.alert => _alert,
        _Mode.open => Size(
            _openW,
            _openH[app.notchPage.clamp(0, 2)] +
                (app.notchPage == 1 && app.subscriptionTools.isNotEmpty ? _ringsH : 0)),
      };

  Rect _rectFor(Size s) {
    final sh = _shoulderFor(s.height);
    return Rect.fromLTWH((_windowW - s.width) / 2 - sh, 0, s.width + 2 * sh, s.height);
  }

  void _sendShape(Rect r) => DesktopShell.setIslandShape(r, _radiusFor(r.size));

  /// Muda o tamanho de destino e a ilha anima até ele. O recorte da janela já
  /// cresce para o maior dos dois (a ilha nunca é cortada no caminho) e só
  /// encolhe quando a animação termina.
  void _retarget(Size t) {
    if (t == _target) return;
    final grow = t.width * t.height >= _target.width * _target.height;
    final from = _rectFor(Size(_w.value, _h.value));
    _target = t;
    _w.to(t.width, grow: grow);
    _h.to(t.height, grow: grow);
    _r.to(_radiusFor(t), grow: grow);
    _sendShape(from.expandToInclude(_rectFor(t)));
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    final dt = _last == Duration.zero ? 1 / 60 : (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    for (final m in [_w, _h, _r]) {
      m.step(dt.clamp(0.0, 1 / 20));
    }
    if (_w.done && _h.done && _r.done) {
      _ticker.stop();
      _sendShape(_rectFor(_target));
    }
    setState(() {});
  }

  /// Esc fecha a ilha; Ctrl+1, 2 e 3 trocam a página.
  bool _key(KeyEvent e) {
    final app = _app;
    if (e is! KeyDownEvent || app == null || !app.notchExpanded) return false;
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      _close(app);
      return true;
    }
    if (HardwareKeyboard.instance.isControlPressed) {
      final n = [LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3].indexOf(e.logicalKey);
      if (n >= 0) {
        app.setNotchPage(n);
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = _onBlack(app.palette);
    final mode = _modeOf(app);
    final target = _sizeOf(mode, app);
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth.isFinite && c.maxWidth != _windowW) {
        _windowW = c.maxWidth;
        WidgetsBinding.instance.addPostFrameCallback((_) => _sendShape(_rectFor(_target)));
      }
      _retarget(target);
      final w = _w.value, h = _h.value, r = _r.value, sh = _shoulderFor(h);
      return Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(painter: _IslandPainter(w: w, h: h, r: r, sh: sh, open: mode == _Mode.open)),
            ),
            Positioned.fill(
              // O recorte também limita o mouse: só a ilha pega o hover.
              child: ClipPath(
                clipper: _IslandClipper(w: w, h: h, r: r, sh: sh),
                child: MouseRegion(
                  onEnter: (_) => _enter(app),
                  onExit: (_) => _exit(app),
                  child: Align(
                    alignment: Alignment.topCenter,
                    // O conteúdo tem sempre o tamanho de destino (não é
                    // espremido no caminho) e a forma da ilha recorta.
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 280),
                      switchInCurve: const Interval(0.3, 1, curve: Curves.easeOut),
                      switchOutCurve: const Interval(0.5, 1, curve: Curves.easeIn),
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.topCenter,
                        children: [...previous, if (current != null) current],
                      ),
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: a,
                        child: ScaleTransition(
                            alignment: Alignment.topCenter,
                            scale: Tween(begin: 0.96, end: 1.0).animate(a),
                            child: child),
                      ),
                      child: SizedBox(
                        key: ValueKey('${mode.name}${mode == _Mode.open ? app.notchPage : ''}'),
                        width: target.width,
                        height: target.height,
                        child: switch (mode) {
                          _Mode.closed || _Mode.peek => _ClosedContent(palette: p, onTap: () => _open(app)),
                          _Mode.alert => _AlertContent(
                              palette: p,
                              alert: _shownAlert!,
                              onTap: () => _open(app, page: _shownAlert!.page),
                            ),
                          _Mode.open => _openContent(app, p),
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _openContent(AppController app, StephaniePalette p) {
    final page = app.notchPage.clamp(0, 2);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 6),
      child: Column(
        children: [
          _Header(
            palette: p,
            page: page,
            onPage: app.setNotchPage,
            onCollapse: () => _close(app),
            onExit: () {
              _hover?.cancel();
              app.setNotch(false);
            },
            onQuit: () {
              // Encolhe antes: se só foi para a bandeja, volta fechada.
              _close(app);
              setState(() => _hovering = false);
              DesktopShell.close();
            },
          ),
          const SizedBox(height: 8),
          Expanded(
            child: switch (page) {
              0 => Column(children: [
                  Expanded(
                    child: ParticleNetwork(
                      palette: p,
                      excited: app.chat.thinking,
                      pulse: app.voicePulse,
                      overlay: const ChatOverlay(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(padding: const EdgeInsets.only(right: 4), child: widget.promptBar),
                ]),
              1 => _Dashboard(palette: p),
              _ => _Clocks(palette: p),
            },
          ),
          _Dots(palette: p, page: page, onPage: app.setNotchPage),
        ],
      ),
    );
  }
}

/// As cores do tema sobre a ilha preta (no tema claro também).
StephaniePalette _onBlack(StephaniePalette p) => StephaniePalette(
      brightness: Brightness.dark,
      background: Colors.black,
      surface: const Color(0xFF16181D),
      border: const Color(0xFF2A2E36),
      text: Colors.white,
      mutedText: const Color(0xFF9096A0),
      accent: p.accent,
      networkBackground: Colors.black,
      point: p.brightness == Brightness.dark ? p.point : p.accent,
      line: p.brightness == Brightness.dark ? p.line : p.accent.withValues(alpha: 0.35),
      glow: p.glow,
    );

/// A forma da ilha: colada no topo, com os "ombros" curvos do notch nos cantos
/// de cima e os cantos de baixo arredondados.
Path _islandPath(Size box, double w, double h, double r, double sh) {
  final cx = box.width / 2;
  final l = cx - w / 2, rt = cx + w / 2;
  final rr = math.min(r, math.min(h / 2, w / 2));
  final s = math.min(sh, h / 2);
  return Path()
    ..moveTo(l - s, 0)
    ..quadraticBezierTo(l, 0, l, s)
    ..lineTo(l, h - rr)
    ..arcToPoint(Offset(l + rr, h), radius: Radius.circular(rr), clockwise: false)
    ..lineTo(rt - rr, h)
    ..arcToPoint(Offset(rt, h - rr), radius: Radius.circular(rr), clockwise: false)
    ..lineTo(rt, s)
    ..quadraticBezierTo(rt, 0, rt + s, 0)
    ..close();
}

class _IslandPainter extends CustomPainter {
  _IslandPainter({required this.w, required this.h, required this.r, required this.sh, required this.open});
  final double w, h, r, sh;
  final bool open;

  @override
  void paint(Canvas canvas, Size size) {
    final path = _islandPath(size, w, h, r, sh);
    canvas.drawPath(path, Paint()..color = Colors.black);
    if (open) {
      // Um fio de luz na borda, para a ilha aberta não sumir em fundos escuros.
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = Colors.white.withValues(alpha: 0.07));
    }
  }

  @override
  bool shouldRepaint(_IslandPainter o) => o.w != w || o.h != h || o.r != r || o.sh != sh || o.open != open;
}

class _IslandClipper extends CustomClipper<Path> {
  _IslandClipper({required this.w, required this.h, required this.r, required this.sh});
  final double w, h, r, sh;

  @override
  Path getClip(Size size) => _islandPath(size, w, h, r, sh);

  @override
  bool shouldReclip(_IslandClipper o) => o.w != w || o.h != h || o.r != r || o.sh != sh;
}

/// Ilha fechada: a bolinha, a hora no meio (ou o timer, ou "Pensando…") e, à
/// direita, quantos agentes estão trabalhando.
class _ClosedContent extends StatelessWidget {
  const _ClosedContent({required this.palette, required this.onTap});
  final StephaniePalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = palette;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            _Orb(palette: p, thinking: app.chat.thinking, size: 12),
            Expanded(
              child: Center(
                child: ListenableBuilder(
                  listenable: Listenable.merge([app.chat.thinking, app.focusTimers, app.dictation]),
                  builder: (_, __) {
                    if (app.dictation.active) return _DictationStatus(dictation: app.dictation, palette: p);
                    if (app.chat.thinking.value) {
                      return Text(tr('Pensando…'),
                          style: TextStyle(color: p.accent, fontSize: 12.5, fontWeight: FontWeight.w600));
                    }
                    final t = app.focusTimers;
                    if (t.timerRunning) {
                      return Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.timer_outlined, size: 13, color: p.accent),
                        const SizedBox(width: 5),
                        Text(formatDuration(t.timerLeft),
                            style: TextStyle(
                                color: p.accent,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [FontFeature.tabularFigures()])),
                      ]);
                    }
                    return _Ticking(
                      builder: (_, now) => Text('${two(now.hour)}:${two(now.minute)}',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()])),
                    );
                  },
                ),
              ),
            ),
            ValueListenableBuilder<Map<String, String>>(
              valueListenable: app.chat.working,
              builder: (_, working, __) => working.isEmpty
                  ? const SizedBox(width: 12)
                  : Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.smart_toy_outlined, size: 13, color: p.accent),
                      const SizedBox(width: 3),
                      Text('${working.length}',
                          style: TextStyle(color: p.accent, fontSize: 11.5, fontWeight: FontWeight.w700)),
                    ]),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Ouvindo…" com barrinhas que seguem a voz, e "Escrevendo…" depois.
class _DictationStatus extends StatelessWidget {
  const _DictationStatus({required this.dictation, required this.palette});
  final Dictation dictation;
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    final listening = dictation.state == DictationState.listening;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (listening)
        ValueListenableBuilder<double>(
          valueListenable: dictation.level,
          builder: (_, v, __) => Row(mainAxisSize: MainAxisSize.min, children: [
            for (final k in const [0.6, 1.0, 0.75])
              AnimatedContainer(
                duration: const Duration(milliseconds: 90),
                width: 3,
                height: 4 + 12 * (v * 3 * k).clamp(0.0, 1.0),
                margin: const EdgeInsets.only(right: 2.5),
                decoration: BoxDecoration(color: palette.accent, borderRadius: BorderRadius.circular(2)),
              ),
          ]),
        )
      else
        Icon(Icons.edit_outlined, size: 13, color: palette.accent),
      const SizedBox(width: 5),
      Text(listening ? tr('Ouvindo…') : tr('Escrevendo…'),
          style: TextStyle(color: palette.accent, fontSize: 12.5, fontWeight: FontWeight.w600)),
    ]);
  }
}

/// Redesenha a cada segundo, com a hora de agora.
class _Ticking extends StatefulWidget {
  const _Ticking({required this.builder});
  final Widget Function(BuildContext, DateTime) builder;

  @override
  State<_Ticking> createState() => _TickingState();
}

class _TickingState extends State<_Ticking> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, DateTime.now());
}

/// Aviso: ícone, título e uma linha. Um clique abre a página dele.
class _AlertContent extends StatelessWidget {
  const _AlertContent({required this.palette, required this.alert, required this.onTap});
  final StephaniePalette palette;
  final NotchAlert alert;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(shape: BoxShape.circle, color: p.accent.withValues(alpha: 0.16)),
            child: Icon(alert.icon, size: 19, color: p.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(alert.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(alert.body,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.mutedText, fontSize: 12)),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

/// Topo da ilha aberta: nome, BETA, as três páginas e os botões.
class _Header extends StatelessWidget {
  const _Header(
      {required this.palette,
      required this.page,
      required this.onPage,
      required this.onCollapse,
      required this.onExit,
      required this.onQuit});
  final StephaniePalette palette;
  final int page;
  final ValueChanged<int> onPage;
  final VoidCallback onCollapse, onExit, onQuit;

  /// A janela é mais larga que a ilha: sem a margem, a dica dos botões do canto
  /// passaria da borda da ilha e sairia cortada.
  static Widget _cornerTip(String message, Widget child) =>
      Tooltip(message: message, margin: const EdgeInsets.only(right: 44), child: child);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = palette;
    final pages = [
      (Icons.chat_bubble_outline_rounded, tr('Conversa')),
      (Icons.dashboard_outlined, tr('Painel')),
      (Icons.public_rounded, tr('Relógios')),
    ];
    return SizedBox(
      height: 36,
      child: Row(children: [
        _Orb(palette: p, thinking: app.chat.thinking, size: 14),
        const SizedBox(width: 10),
        // Ocupa a sobra, para os botões ficarem no canto direito.
        Expanded(
          child: Row(children: [
            Flexible(
              child: Text(app.assistantName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8), border: Border.all(color: p.accent.withValues(alpha: 0.6))),
              child: Text('BETA', style: TextStyle(color: p.accent, fontSize: 9.5, fontWeight: FontWeight.w700)),
            ),
          ]),
        ),
        for (var i = 0; i < pages.length; i++)
          Padding(
            padding: const EdgeInsets.only(left: 2),
            child: Tooltip(
              message: '${pages[i].$2}  (Ctrl+${i + 1})',
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => onPage(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: i == page ? p.accent.withValues(alpha: 0.16) : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(pages[i].$1, size: 16, color: i == page ? p.accent : p.mutedText),
                ),
              ),
            ),
          ),
        const SizedBox(width: 6),
        IconButton(
          tooltip: tr('Encolher'),
          visualDensity: VisualDensity.compact,
          iconSize: 18,
          onPressed: onCollapse,
          icon: const Icon(Icons.keyboard_arrow_up_rounded, color: Color(0xFFB8BDC6)),
        ),
        _cornerTip(
          tr('Voltar à janela normal'),
          IconButton(
            visualDensity: VisualDensity.compact,
            iconSize: 17,
            onPressed: onExit,
            icon: Icon(Icons.open_in_full_rounded, color: p.accent),
          ),
        ),
        _cornerTip(
          app.features.trayEnabled && app.features.closeToTray ? tr('Fechar (continua na bandeja)') : tr('Fechar'),
          IconButton(
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: onQuit,
            icon: const Icon(Icons.close_rounded, color: Color(0xFFB8BDC6)),
          ),
        ),
      ]),
    );
  }
}

/// As bolinhas de baixo: qual página está aberta (um clique troca).
class _Dots extends StatelessWidget {
  const _Dots({required this.palette, required this.page, required this.onPage});
  final StephaniePalette palette;
  final int page;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 20,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < 3; i++)
              GestureDetector(
                onTap: () => onPage(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: i == page ? 18 : 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: i == page ? palette.accent : Colors.white.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
          ],
        ),
      );
}

/// Um bloco do painel, no estilo dos widgets do iPhone.
class _Tile extends StatelessWidget {
  const _Tile({required this.palette, required this.title, required this.child});
  final StephaniePalette palette;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: const Color(0xFF121418),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    TextStyle(color: palette.mutedText, fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 1)),
            const SizedBox(height: 10),
            Expanded(child: child),
          ],
        ),
      );
}

/// Página Painel: Meu PC, Foco e Agentes.
class _Dashboard extends StatelessWidget {
  const _Dashboard({required this.palette});
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(right: 4, bottom: 4),
        child: Column(children: [
          Expanded(child: _tiles()),
          if (AppScope.of(context).subscriptionTools.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              height: _ringsH - 10,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF121418),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
              ),
              child: SubscriptionRings(detailed: true, palette: palette),
            ),
          ],
        ]),
      );

  Widget _tiles() => Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _Tile(palette: palette, title: tr('MEU PC'), child: _PcTile(palette: palette))),
            const SizedBox(width: 10),
            Expanded(child: _Tile(palette: palette, title: tr('FOCO'), child: _FocusTile(palette: palette))),
            const SizedBox(width: 10),
            Expanded(child: _Tile(palette: palette, title: tr('AGENTES'), child: _AgentsTile(palette: palette))),
          ],
        );
}

class _PcTile extends StatefulWidget {
  const _PcTile({required this.palette});
  final StephaniePalette palette;

  @override
  State<_PcTile> createState() => _PcTileState();
}

class _PcTileState extends State<_PcTile> {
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
    final s = _snap;
    double? frac(int? a, int? b) => (a == null || b == null || b == 0) ? null : a / b;
    final rows = [
      ('CPU', s?.cpu == null ? null : s!.cpu! / 100),
      ('RAM', frac(s?.memUsed, s?.memTotal)),
      (tr('Disco'), frac(s?.diskUsed, s?.diskTotal)),
    ];
    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        for (final (label, v) in rows)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 12.5)),
              const Spacer(),
              Text(v == null ? '—' : '${(v * 100).round()}%',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()])),
            ]),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: (v ?? 0).clamp(0.0, 1.0)),
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeOutCubic,
                builder: (_, x, __) => LinearProgressIndicator(
                  value: x,
                  minHeight: 4,
                  backgroundColor: Colors.white.withValues(alpha: 0.08),
                  color: x > 0.85 ? StephaniePalette.bad : widget.palette.accent,
                ),
              ),
            ),
          ]),
      ],
    );
  }
}

/// O timer grande (5, 15 ou 25 minutos) e o cronômetro embaixo: os mesmos do
/// card Tempo.
class _FocusTile extends StatelessWidget {
  const _FocusTile({required this.palette});
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).focusTimers;
    final p = palette;
    Widget round(IconData icon, VoidCallback onTap, String tip, {bool primary = false}) => Tooltip(
          message: tip,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                  shape: BoxShape.circle, color: primary ? p.accent : Colors.white.withValues(alpha: 0.08)),
              child: Icon(icon, size: 17, color: primary ? Colors.black : Colors.white),
            ),
          ),
        );
    return ListenableBuilder(
      listenable: t,
      builder: (_, __) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(formatDuration(t.timerLeft),
                style: TextStyle(
                    color: t.timerRunning ? p.accent : Colors.white,
                    fontSize: 34,
                    fontWeight: FontWeight.w300,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          const SizedBox(height: 6),
          Row(children: [
            for (final m in [5, 15, 25])
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => t.setTimer(Duration(minutes: m)),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: t.timerLength.inMinutes == m ? p.accent.withValues(alpha: 0.18) : Colors.transparent,
                    ),
                    child: Text("$m'",
                        style: TextStyle(color: t.timerLength.inMinutes == m ? p.accent : p.mutedText, fontSize: 11.5)),
                  ),
                ),
              ),
          ]),
          const Spacer(),
          Row(children: [
            round(t.timerRunning ? Icons.pause_rounded : Icons.play_arrow_rounded, t.toggleTimer, tr('Timer'),
                primary: true),
            const SizedBox(width: 6),
            round(Icons.restart_alt_rounded, t.resetTimer, tr('Zerar')),
            const Spacer(),
            Tooltip(
              message: tr('Cronômetro'),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: t.toggleStopwatch,
                onLongPress: t.resetStopwatch,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Row(children: [
                    Icon(Icons.timer_outlined, size: 13, color: t.stopwatchRunning ? p.accent : p.mutedText),
                    const SizedBox(width: 3),
                    Text(formatDuration(t.stopwatch),
                        style: TextStyle(
                            color: t.stopwatchRunning ? p.accent : p.mutedText,
                            fontSize: 11.5,
                            fontFeatures: const [FontFeature.tabularFigures()])),
                  ]),
                ),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

/// Os agentes: quem está trabalhando (com a bolinha acesa) e os outros.
class _AgentsTile extends StatelessWidget {
  const _AgentsTile({required this.palette});
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    final chat = AppScope.of(context).chat;
    final p = palette;
    return ValueListenableBuilder<Map<String, String>>(
      valueListenable: chat.working,
      builder: (_, working, __) {
        final names = <String>[...working.keys];
        for (final pr in chat.projects) {
          for (final c in chat.conversationsOf(pr.id)) {
            if (!c.delegated) continue;
            final label = c.agentName == null ? pr.name : '${pr.name} · ${c.agentName}';
            if (!names.contains(label)) names.add(label);
          }
        }
        if (names.isEmpty) {
          return Text(tr('Nenhum agente trabalhando'), style: TextStyle(color: p.mutedText, fontSize: 12));
        }
        return ListView(
          padding: EdgeInsets.zero,
          children: [
            for (final n in names.take(8))
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: working.containsKey(n) ? p.accent : Colors.white.withValues(alpha: 0.2),
                      boxShadow: working.containsKey(n)
                          ? [BoxShadow(color: p.accent.withValues(alpha: 0.6), blurRadius: 6)]
                          : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(n,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: working.containsKey(n) ? Colors.white : p.mutedText, fontSize: 12.5)),
                  ),
                ]),
              ),
          ],
        );
      },
    );
  }
}

/// Página Relógios: a hora local grande e os relógios do card Tempo.
class _Clocks extends StatelessWidget {
  const _Clocks({required this.palette});
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = palette;
    ensureTimeZones();
    return _Ticking(
      builder: (context, now) => Padding(
        padding: const EdgeInsets.only(right: 4, bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 210,
              child: _Tile(
                palette: p,
                title: tr('Hora local').toUpperCase(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text('${two(now.hour)}:${two(now.minute)}',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 50,
                                  fontWeight: FontWeight.w200,
                                  fontFeatures: [FontFeature.tabularFigures()])),
                          Text(':${two(now.second)}',
                              style: TextStyle(
                                  color: p.accent, fontSize: 16, fontFeatures: const [FontFeature.tabularFigures()])),
                        ],
                      ),
                    ),
                    const Spacer(),
                    // Dia da semana, dia e mês no idioma do app.
                    Text('${shortWeekdays()[now.weekday - 1]}, ${now.day} ${shortMonths()[now.month - 1]} ${now.year}',
                        maxLines: 2, style: TextStyle(color: p.mutedText, fontSize: 12)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: app.worldClocks.isEmpty
                  ? Center(
                      child: Text(tr('Adicione relógios no card Tempo.'),
                          textAlign: TextAlign.center, style: TextStyle(color: p.mutedText, fontSize: 12.5)))
                  : GridView.count(
                      crossAxisCount: 2,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 1.9,
                      padding: EdgeInsets.zero,
                      children: [for (final z in app.worldClocks) _WorldClock(palette: p, zone: z, now: now)],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WorldClock extends StatelessWidget {
  const _WorldClock({required this.palette, required this.zone, required this.now});
  final StephaniePalette palette;
  final String zone;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final t = nowIn(zone, at: now);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: const Color(0xFF121418),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(zoneCity(zone),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: palette.mutedText, fontSize: 11.5)),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(t == null ? '—' : '${two(t.hour)}:${two(t.minute)}',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w300,
                        fontFeatures: [FontFeature.tabularFigures()])),
                const SizedBox(width: 6),
                Text(offsetLabel(zone, at: now), style: TextStyle(color: palette.accent, fontSize: 11)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Bolinha na cor do tema que pulsa (mais rápido enquanto ela pensa).
class _Orb extends StatefulWidget {
  const _Orb({required this.palette, required this.thinking, this.size = 16});
  final StephaniePalette palette;
  final ValueNotifier<bool> thinking;
  final double size;

  @override
  State<_Orb> createState() => _OrbState();
}

class _OrbState extends State<_Orb> {
  // Um relógio próprio, e não uma animação comum: a bolinha fica na tela o dia
  // todo, e 20 quadros por segundo bastam para um brilho lento.
  static const _step = Duration(milliseconds: 50);
  final _t = ValueNotifier<double>(0);
  double _phase = 0;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final on = TickerMode.valuesOf(context).enabled;
    if (on) {
      _timer ??= Timer.periodic(_step, (_) => _advance());
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _advance() {
    final half = widget.thinking.value ? 600 : 1800;
    _phase = (_phase + _step.inMilliseconds / half) % 2;
    _t.value = _phase < 1 ? _phase : 2 - _phase;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.palette.accent;
    return AnimatedBuilder(
      animation: _t,
      builder: (_, __) {
        final t = Curves.easeInOut.transform(_t.value);
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(colors: [a, a.withValues(alpha: 0.35)]),
            boxShadow: [BoxShadow(color: a.withValues(alpha: 0.25 + 0.45 * t), blurRadius: 6 + 8 * t)],
          ),
        );
      },
    );
  }
}

/// Ícone do modo notch: o contorno de uma tela com uma pílula no topo.
class NotchIcon extends StatelessWidget {
  const NotchIcon({super.key, required this.color, this.size = 20});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: size, height: size, child: CustomPaint(painter: _NotchIconPainter(color)));
}

class _NotchIconPainter extends CustomPainter {
  _NotchIconPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    // Tela: retângulo arredondado só com o contorno.
    final screen = RRect.fromLTRBR(w * 0.08, h * 0.2, w * 0.92, h * 0.82, Radius.circular(w * 0.12));
    canvas.drawRRect(
        screen,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.085
          ..color = color);
    // Pílula do notch, cheia, colada no topo da tela.
    final pill = RRect.fromLTRBR(w * 0.32, h * 0.2, w * 0.68, h * 0.36, Radius.circular(h * 0.08));
    canvas.drawRRect(pill, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_NotchIconPainter old) => old.color != color;
}
