import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import 'chat_overlay.dart';

/// Card com a conversa inteira, ao lado da rede. Abre e fecha pelo botão
/// de histórico no canto da rede.
class ChatHistoryPanel extends StatefulWidget {
  const ChatHistoryPanel({super.key});

  @override
  State<ChatHistoryPanel> createState() => _ChatHistoryPanelState();
}

class _ChatHistoryPanelState extends State<ChatHistoryPanel> {
  final _scroll = ScrollController();
  int _lastCount = -1;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Quando chega mensagem nova, desce até o fim.
  void _followNewMessages(int count) {
    if (count == _lastCount) return;
    final first = _lastCount < 0;
    _lastCount = count;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      if (first || MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(end);
      } else {
        _scroll.animateTo(end,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final chat = app.chat;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: p.border),
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge([chat, chat.thinking]),
        builder: (context, _) {
          final thinking = chat.thinking.value;
          final count = chat.messages.length + (thinking ? 1 : 0);
          _followNewMessages(count);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
                child: Row(
                  children: [
                    Icon(Icons.history_rounded, size: 16, color: p.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'HISTÓRICO',
                        style: TextStyle(
                          color: p.mutedText,
                          fontSize: 11,
                          letterSpacing: 1.6,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (chat.messages.isNotEmpty && !thinking)
                      IconButton(
                        tooltip: 'Limpar conversa',
                        visualDensity: VisualDensity.compact,
                        onPressed: chat.clear,
                        icon: Icon(Icons.delete_sweep_outlined,
                            size: 18, color: p.mutedText),
                      ),
                    IconButton(
                      tooltip: 'Fechar histórico',
                      visualDensity: VisualDensity.compact,
                      onPressed: app.toggleHistory,
                      icon: Icon(Icons.close_rounded,
                          size: 18, color: p.mutedText),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.border),
              Expanded(
                child: chat.messages.isEmpty && !thinking
                    ? Padding(
                        padding: const EdgeInsets.all(18),
                        child: Text(
                          'As conversas com a ${app.assistantName} aparecem aqui.',
                          style: TextStyle(
                              color: p.mutedText, fontSize: 13, height: 1.4),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, box) => Scrollbar(
                          controller: _scroll,
                          thumbVisibility: true,
                          child: ListView(
                            controller: _scroll,
                            padding: const EdgeInsets.fromLTRB(12, 4, 16, 14),
                            children: [
                              for (final m in chat.messages)
                                ChatBubble(
                                  message: m,
                                  palette: p,
                                  maxWidth: box.maxWidth * 0.86,
                                  compact: true,
                                ),
                              if (thinking)
                                ThinkingBubble(
                                    palette: p, name: app.assistantName),
                            ],
                          ),
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
