import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../i18n/i18n.dart';
import '../theme.dart';
import 'chat_overlay.dart';
import 'particle_network.dart';

/// Modo notch (beta): a Stephanie como uma pílula no topo da tela.
/// Encolhida mostra a bolinha, o nome e o que ela está fazendo; com o mouse
/// em cima (ou um clique) ela cresce e mostra a conversa e a caixa de texto.
class NotchView extends StatefulWidget {
  const NotchView({super.key, required this.promptBar});

  /// Caixa de texto da conversa (a mesma da janela normal).
  final Widget promptBar;

  @override
  State<NotchView> createState() => _NotchViewState();
}

class _NotchViewState extends State<NotchView> {
  Timer? _collapse, _hover;

  void _expand(AppController app) {
    _collapse?.cancel();
    _hover?.cancel();
    app.setNotchExpanded(true);
  }

  /// Com o mouse parado em cima por meio segundo, ela cresce. Esperar deixa
  /// os botões da pílula clicáveis (sem crescer debaixo do clique).
  void _hoverIn(AppController app) {
    _collapse?.cancel();
    if (app.notchExpanded) return;
    _hover?.cancel();
    _hover = Timer(const Duration(milliseconds: 550), () {
      if (mounted) _expand(app);
    });
  }

  /// Encolhe pouco depois de o mouse sair, menos quando ela está pensando ou
  /// a pessoa está escrevendo.
  void _maybeCollapse(AppController app) {
    _hover?.cancel();
    _collapse?.cancel();
    _collapse = Timer(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      final typing = FocusManager.instance.primaryFocus?.context?.widget is EditableText;
      if (app.chat.thinking.value || typing) return;
      app.setNotchExpanded(false);
    });
  }

  @override
  void dispose() {
    _collapse?.cancel();
    _hover?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final expanded = app.notchExpanded;
    // A janela inteira é a pílula (o Windows 11 arredonda os cantos):
    // preta encolhida, na cor do tema crescida.
    final bg = expanded ? p.background : Colors.black;
    return Scaffold(
      backgroundColor: bg,
      body: MouseRegion(
        onEnter: (_) => _hoverIn(app),
        onExit: (_) => _maybeCollapse(app),
        child: Container(
          color: bg,
          padding: EdgeInsets.fromLTRB(10, expanded ? 8 : 0, 6, expanded ? 10 : 0),
          child: expanded ? _expanded(app, p) : _pill(app, p),
        ),
      ),
    );
  }

  Widget _header(AppController app, StephaniePalette p, {required bool expanded}) => Row(
        children: [
          _Orb(palette: p, thinking: app.chat.thinking),
          const SizedBox(width: 10),
          Text(app.assistantName,
              style: TextStyle(color: expanded ? p.text : Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
          const SizedBox(width: 8),
          Expanded(
            child: ValueListenableBuilder<bool>(
              valueListenable: app.chat.thinking,
              builder: (_, thinking, __) => Text(
                thinking ? tr('Pensando…') : (expanded ? '' : tr('Passe o mouse para conversar')),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: thinking ? p.accent : const Color(0xFF8C919B), fontSize: 11.5),
              ),
            ),
          ),
          if (expanded)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              margin: const EdgeInsets.only(right: 4),
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8), border: Border.all(color: p.accent.withValues(alpha: 0.6))),
              child: Text('BETA', style: TextStyle(color: p.accent, fontSize: 9.5, fontWeight: FontWeight.w700)),
            ),
          IconButton(
            tooltip: expanded ? tr('Encolher') : tr('Abrir a conversa'),
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: () {
              _hover?.cancel();
              app.setNotchExpanded(!expanded);
            },
            icon: Icon(expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                color: const Color(0xFFB8BDC6)),
          ),
          IconButton(
            tooltip: tr('Voltar à janela normal'),
            visualDensity: VisualDensity.compact,
            iconSize: 17,
            onPressed: () {
              _hover?.cancel();
              app.setNotch(false);
            },
            icon: Icon(Icons.open_in_full_rounded, color: p.accent),
          ),
        ],
      );

  Widget _pill(AppController app, StephaniePalette p) => GestureDetector(
        onTap: () => _expand(app),
        child: _header(app, p, expanded: false),
      );

  Widget _expanded(AppController app, StephaniePalette p) => Column(
        children: [
          _header(app, p, expanded: true),
          const SizedBox(height: 6),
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
        ],
      );
}

/// Bolinha na cor do tema que pulsa (mais rápido enquanto ela pensa).
class _Orb extends StatefulWidget {
  const _Orb({required this.palette, required this.thinking});
  final StephaniePalette palette;
  final ValueNotifier<bool> thinking;

  @override
  State<_Orb> createState() => _OrbState();
}

class _OrbState extends State<_Orb> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat(reverse: true);

  @override
  void initState() {
    super.initState();
    widget.thinking.addListener(_speed);
    _speed();
  }

  void _speed() {
    _c.duration = Duration(milliseconds: widget.thinking.value ? 600 : 1800);
    if (_c.isAnimating) _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    widget.thinking.removeListener(_speed);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.palette.accent;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) {
        final t = Curves.easeInOut.transform(_c.value);
        return Container(
          width: 16,
          height: 16,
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
