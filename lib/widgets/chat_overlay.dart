import 'package:material_ui/material_ui.dart';

import '../ai/chat_session.dart';
import '../app_state.dart';
import '../theme.dart';
import 'package:stephanie/i18n/i18n.dart';

/// Por cima da parte de baixo da rede: só a pergunta atual e a resposta dela.
/// A conversa completa fica no painel de histórico.
class ChatOverlay extends StatelessWidget {
  const ChatOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final chat = app.chat;
    return ListenableBuilder(
      listenable: Listenable.merge(
          [chat, chat.thinking, chat.streaming, chat.activity]),
      builder: (context, _) {
        final thinking = chat.thinking.value;
        final live = chat.streaming.value;
        final current = chat.currentExchange;
        if (current.isEmpty && !thinking) return const SizedBox.shrink();
        return LayoutBuilder(builder: (context, box) {
          return Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                // Esmaece para cima, deixando a rede visível atrás.
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    p.networkBackground.withValues(alpha: 0),
                    p.networkBackground.withValues(alpha: 0.75),
                    p.networkBackground.withValues(alpha: 0.9),
                  ],
                  stops: const [0, 0.3, 1],
                ),
              ),
              constraints: BoxConstraints(maxHeight: box.maxHeight * 0.6),
              child: SingleChildScrollView(
                reverse: true,
                padding: const EdgeInsets.fromLTRB(22, 48, 22, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final m in current)
                      ChatBubble(
                          message: m,
                          palette: p,
                          maxWidth: box.maxWidth * 0.78),
                    if (thinking && live != null)
                      ChatBubble(
                          message: ChatMessage('assistant', live),
                          palette: p,
                          maxWidth: box.maxWidth * 0.78),
                    if (thinking &&
                        (live == null || chat.activity.value != null))
                      ThinkingBubble(
                          palette: p,
                          name: app.assistantName,
                          activity: chat.activity.value),
                  ],
                ),
              ),
            ),
          );
        });
      },
    );
  }
}

class ChatBubble extends StatelessWidget {
  const ChatBubble({
    super.key,
    required this.message,
    required this.palette,
    required this.maxWidth,
    this.compact = false,
  });

  /// Versão menor, usada no painel de histórico.
  final bool compact;

  final ChatMessage message;
  final double maxWidth;
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette, m = message;
    final user = m.fromUser;
    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Container(
          margin: const EdgeInsets.only(top: 8),
          padding: EdgeInsets.symmetric(
              horizontal: compact ? 12 : 14, vertical: compact ? 8 : 10),
          decoration: BoxDecoration(
            color: user
                ? p.accent.withValues(alpha: 0.16)
                : p.surface.withValues(alpha: 0.92),
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(user ? 16 : 4),
              bottomRight: Radius.circular(user ? 4 : 16),
            ),
            border: Border.all(
              color: m.error
                  ? StephaniePalette.bad.withValues(alpha: 0.5)
                  : (user ? p.accent.withValues(alpha: 0.35) : p.border),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(
                m.text,
                style: TextStyle(
                  color: m.error ? StephaniePalette.bad : p.text,
                  fontSize: compact ? 13 : 14,
                  height: 1.45,
                ),
              ),
              if (m.model != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(m.model!,
                      style: TextStyle(color: p.mutedText, fontSize: 10)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Pensando" com três pontinhos pulsando.
class ThinkingBubble extends StatefulWidget {
  const ThinkingBubble(
      {super.key, required this.palette, required this.name, this.activity});

  final StephaniePalette palette;
  final String name;

  /// O que ela está fazendo (ex.: "Consultando o servidor…"); senão, "pensando".
  final String? activity;

  @override
  State<ThinkingBubble> createState() => _ThinkingBubbleState();
}

class _ThinkingBubbleState extends State<ThinkingBubble>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: p.surface.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.accent.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(widget.activity ?? tr('{0} está pensando', [widget.name]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.mutedText, fontSize: 13)),
            ),
            const SizedBox(width: 8),
            AnimatedBuilder(
              animation: _c,
              builder: (_, __) => Row(
                children: [
                  for (var i = 0; i < 3; i++)
                    Container(
                      width: 5,
                      height: 5,
                      margin: const EdgeInsets.only(right: 3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: p.accent.withValues(
                          alpha:
                              0.25 + 0.75 * _pulse((_c.value - i * 0.18) % 1.0),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static double _pulse(double t) => t < 0.5 ? t * 2 : (1 - t) * 2;
}
