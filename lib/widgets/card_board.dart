import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../cards/cards.dart';
import '../theme.dart';
import 'chat_history.dart';
import 'chat_overlay.dart';
import 'particle_network.dart';
import 'projects_panel.dart';
import 'activity_panel.dart';
import 'agents_panel.dart';
import 'package:stephanie/i18n/i18n.dart';

/// Colunas de cards nas laterais e a rede no centro.
/// Os cards são arrastados pelo cabeçalho e podem ser excluídos pelo ×.
class CardBoard extends StatefulWidget {
  const CardBoard({super.key});

  @override
  State<CardBoard> createState() => _CardBoardState();
}

class _CardBoardState extends State<CardBoard> {
  CardKind? _dragging;

  /// O histórico continua montado enquanto a animação de fechar acontece.
  bool _historyMounted = false;

  /// O painel da esquerda (o último aberto) fica montado enquanto fecha.
  LeftPanel _leftShown = LeftPanel.none;

  void _setDragging(CardKind? k) => setState(() => _dragging = k);

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    if (app.showHistory) _historyMounted = true;
    if (app.leftPanel != LeftPanel.none) _leftShown = app.leftPanel;
    final leftOpen = app.leftPanel != LeftPanel.none;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 280);
    return LayoutBuilder(builder: (context, c) {
      final side = (c.maxWidth * 0.2).clamp(200.0, 320.0);
      final historyWidth = (c.maxWidth * 0.2).clamp(240.0, 360.0);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: side, child: _column(app, p, isLeft: true)),
          const SizedBox(width: 20),
          // Bastidores ou projetos: abre à esquerda da rede, como o histórico à direita.
          AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            width: leftOpen ? historyWidth + 20 : 0,
            onEnd: () {
              if (!leftOpen && _leftShown != LeftPanel.none) {
                setState(() => _leftShown = LeftPanel.none);
              }
            },
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.centerRight,
                minWidth: historyWidth + 20,
                maxWidth: historyWidth + 20,
                child: Padding(
                  padding: const EdgeInsets.only(right: 20),
                  child: switch (leftOpen ? app.leftPanel : _leftShown) {
                    LeftPanel.activity => const ActivityPanel(),
                    LeftPanel.projects => const ProjectsPanel(),
                    LeftPanel.agents => const AgentsPanel(),
                    LeftPanel.none => null,
                  },
                ),
              ),
            ),
          ),
          Expanded(
            child: ParticleNetwork(
              palette: p,
              excited: app.chat.thinking,
              pulse: app.voicePulse,
              overlay: const ChatOverlay(),
              leftActions: [
                NetworkButton(
                  icon: Icons.insights_rounded,
                  label: app.leftPanel == LeftPanel.activity
                      ? tr('Esconder os bastidores')
                      : tr('Bastidores: o que a assistente está fazendo'),
                  palette: p,
                  active: app.leftPanel == LeftPanel.activity,
                  onPressed: () => app.toggleLeftPanel(LeftPanel.activity),
                ),
                NetworkButton(
                  icon: Icons.folder_copy_outlined,
                  label: app.leftPanel == LeftPanel.projects
                      ? tr('Esconder projetos')
                      : tr('Projetos e chats'),
                  palette: p,
                  active: app.leftPanel == LeftPanel.projects,
                  onPressed: () => app.toggleLeftPanel(LeftPanel.projects),
                ),
                ValueListenableBuilder<Map<String, String>>(
                  valueListenable: app.chat.working,
                  builder: (context, working, _) => Badge(
                    isLabelVisible: working.isNotEmpty,
                    label: Text('${working.length}'),
                    backgroundColor: p.accent,
                    textColor: p.brightness == Brightness.light ? Colors.white : Colors.black,
                    child: NetworkButton(
                      icon: Icons.smart_toy_outlined,
                      label: app.leftPanel == LeftPanel.agents
                          ? tr('Esconder agentes')
                          : tr('Agentes trabalhando'),
                      palette: p,
                      active: app.leftPanel == LeftPanel.agents,
                      onPressed: () => app.toggleLeftPanel(LeftPanel.agents),
                    ),
                  ),
                ),
              ],
              actions: [
                NetworkButton(
                  icon: Icons.history_rounded,
                  label: app.showHistory
                      ? tr('Esconder histórico')
                      : tr('Mostrar histórico'),
                  palette: p,
                  active: app.showHistory,
                  onPressed: app.toggleHistory,
                ),
              ],
            ),
          ),
          // Histórico: abre e fecha ajustando a largura; a rede se redimensiona junto.
          AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            width: app.showHistory ? historyWidth + 20 : 0,
            onEnd: () {
              if (!app.showHistory && _historyMounted) {
                setState(() => _historyMounted = false);
              }
            },
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: historyWidth + 20,
                maxWidth: historyWidth + 20,
                child: Padding(
                  padding: const EdgeInsets.only(left: 20),
                  child: app.showHistory || _historyMounted
                      ? const ChatHistoryPanel()
                      : null,
                ),
              ),
            ),
          ),
          const SizedBox(width: 20),
          SizedBox(width: side, child: _column(app, p, isLeft: false)),
        ],
      );
    });
  }

  Widget _column(AppController app, StephaniePalette p,
      {required bool isLeft}) {
    final cards = isLeft ? app.left : app.right;
    // Soltar no espaço livre da coluna coloca o card no fim dela.
    return DragTarget<CardKind>(
      onAcceptWithDetails: (d) => app.moveCard(d.data, toLeft: isLeft),
      builder: (context, candidates, _) {
        if (cards.isEmpty) {
          return _EmptyColumn(
              palette: p,
              active: candidates.isNotEmpty,
              dragging: _dragging != null);
        }
        // Cada card ocupa a altura do seu peso; a alça entre dois cards
        // passa altura de um para o outro (duplo clique iguala a coluna).
        return LayoutBuilder(builder: (context, box) {
          final total = cards.fold<double>(0, (a, k) => a + app.cardWeight(k));
          final usable = box.maxHeight - 16.0 * (cards.length - 1);
          return Column(
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0)
                  _ResizeHandle(
                    palette: p,
                    onDrag: (dy) {
                      final up = cards[i - 1], down = cards[i];
                      final wUp = app.cardWeight(up), wDown = app.cardWeight(down);
                      final dw = dy / usable * total;
                      // Nenhum card fica com menos de ~80 pixels.
                      final minW = 80 / usable * total;
                      final newUp = (wUp + dw).clamp(minW, wUp + wDown - minW);
                      app.resizeCards(up, down, newUp, wUp + wDown - newUp);
                    },
                    onReset: () => app.resetCardSizes(cards),
                  ),
                Expanded(
                  flex: (app.cardWeight(cards[i]) * 1000).round(),
                  child: _slot(app, p, cards[i], isLeft),
                ),
              ],
            ],
          );
        });
      },
    );
  }

  Widget _slot(
      AppController app, StephaniePalette p, CardKind kind, bool isLeft) {
    return DragTarget<CardKind>(
      onWillAcceptWithDetails: (d) => d.data != kind,
      onAcceptWithDetails: (d) =>
          app.moveCard(d.data, toLeft: isLeft, onto: kind),
      builder: (context, candidates, _) => LayoutBuilder(
        builder: (context, box) => DashboardCard(
          kind: kind,
          title: kind.titleFor(app.assistantName),
          palette: p,
          size: box.biggest,
          highlighted: candidates.isNotEmpty,
          dimmed: _dragging == kind,
          onDragStarted: () => _setDragging(kind),
          onDragEnded: () => _setDragging(null),
          onClose: () => app.hideCard(kind),
          child: buildCardBody(kind),
        ),
      ),
    );
  }
}

/// Alça entre dois cards: arrastar para cima ou para baixo muda o tamanho
/// deles; duplo clique deixa a coluna toda com o mesmo tamanho.
class _ResizeHandle extends StatefulWidget {
  const _ResizeHandle({required this.palette, required this.onDrag, required this.onReset});
  final StephaniePalette palette;
  final ValueChanged<double> onDrag;
  final VoidCallback onReset;

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
  bool _hover = false, _drag = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final on = _hover || _drag;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Tooltip(
        message: tr('Arraste para mudar o tamanho (duplo clique iguala)'),
        waitDuration: const Duration(milliseconds: 800),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (_) => setState(() => _drag = true),
          onVerticalDragUpdate: (d) => widget.onDrag(d.delta.dy),
          onVerticalDragEnd: (_) => setState(() => _drag = false),
          onDoubleTap: widget.onReset,
          child: SizedBox(
            height: 16,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: on ? 48 : 28,
                height: 4,
                decoration: BoxDecoration(
                  color: on ? p.accent.withValues(alpha: 0.7) : p.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyColumn extends StatelessWidget {
  const _EmptyColumn(
      {required this.palette, required this.active, required this.dragging});

  final StephaniePalette palette;
  final bool active;
  final bool dragging;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: active
            ? palette.accent.withValues(alpha: 0.06)
            : Colors.transparent,
        border: Border.all(
          color: active
              ? palette.accent.withValues(alpha: 0.6)
              : palette.text.withValues(alpha: dragging ? 0.18 : 0.06),
        ),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(20),
      child: Text(
        dragging
            ? tr('Solte o card aqui')
            : tr('Sem cards.\nArraste um card para cá ou\nrestaure em Configurações.'),
        textAlign: TextAlign.center,
        style: TextStyle(color: palette.mutedText, fontSize: 12, height: 1.4),
      ),
    );
  }
}

/// Moldura comum: cabeçalho arrastável, botão de excluir e conteúdo rolável.
class DashboardCard extends StatefulWidget {
  const DashboardCard({
    super.key,
    required this.kind,
    required this.title,
    required this.palette,
    required this.size,
    required this.child,
    required this.onClose,
    required this.onDragStarted,
    required this.onDragEnded,
    this.highlighted = false,
    this.dimmed = false,
  });

  final CardKind kind;
  final String title;
  final StephaniePalette palette;
  final Size size;
  final Widget child;
  final VoidCallback onClose;
  final VoidCallback onDragStarted;
  final VoidCallback onDragEnded;
  final bool highlighted;
  final bool dimmed;

  @override
  State<DashboardCard> createState() => _DashboardCardState();
}

class _DashboardCardState extends State<DashboardCard> {
  bool _hover = false;

  Widget _header({required bool showClose}) {
    final p = widget.palette;
    return Row(
      children: [
        Icon(Icons.drag_indicator_rounded,
            size: 16,
            color: p.mutedText.withValues(alpha: _hover ? 0.9 : 0.35)),
        const SizedBox(width: 4),
        Icon(widget.kind.icon, size: 15, color: p.accent),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            widget.title.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: p.mutedText,
              fontSize: 11,
              letterSpacing: 1.6,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (showClose)
          AnimatedOpacity(
            opacity: _hover ? 1 : 0,
            duration: const Duration(milliseconds: 120),
            child: Semantics(
              button: true,
              label: tr('Excluir card {0}', [widget.title]),
              child: InkWell(
                onTap: widget.onClose,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child:
                      Icon(Icons.close_rounded, size: 16, color: p.mutedText),
                ),
              ),
            ),
          ),
      ],
    );
  }

  BoxDecoration _decoration({bool lifted = false}) {
    final p = widget.palette;
    final hl = widget.highlighted || lifted;
    return BoxDecoration(
      color: p.surface,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(
        color: hl ? p.accent.withValues(alpha: 0.7) : p.border,
        width: hl ? 1.5 : 1,
      ),
      boxShadow: lifted
          ? [
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 24,
                  offset: const Offset(0, 10))
            ]
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final feedback = Material(
      color: Colors.transparent,
      child: Opacity(
        opacity: 0.92,
        child: Container(
          width: widget.size.width,
          height: widget.size.height,
          padding: const EdgeInsets.fromLTRB(12, 14, 16, 14),
          decoration: _decoration(lifted: true),
          alignment: Alignment.topLeft,
          child: _header(showClose: false),
        ),
      ),
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedOpacity(
        opacity: widget.dimmed ? 0.3 : 1,
        duration: const Duration(milliseconds: 150),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: _decoration(),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Só o cabeçalho arrasta: os botões e campos do card continuam clicáveis.
              Draggable<CardKind>(
                data: widget.kind,
                feedback: feedback,
                onDragStarted: widget.onDragStarted,
                onDragEnd: (_) => widget.onDragEnded(),
                child: MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: Container(
                    color: Colors.transparent,
                    padding: const EdgeInsets.fromLTRB(12, 14, 14, 8),
                    child: _header(showClose: true),
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 2, 18, 14),
                  child: widget.child,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
