import 'package:material_ui/material_ui.dart';

import '../ai/chat_session.dart';
import '../app_state.dart';
import 'chat_overlay.dart';
import 'package:stephanie/i18n/i18n.dart';
import 'history_search.dart';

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
        listenable: Listenable.merge(
            [chat, chat.thinking, chat.streaming, chat.activity]),
        builder: (context, _) {
          final thinking = chat.thinking.value;
          final live = chat.streaming.value;
          final count =
              chat.messages.length + (thinking ? 1 : 0) + (live?.length ?? 0);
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
                        tr('HISTÓRICO'),
                        style: TextStyle(
                          color: p.mutedText,
                          fontSize: 11,
                          letterSpacing: 1.6,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: tr('Procurar nas conversas (Ctrl+F)'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => showHistorySearch(context),
                      icon: Icon(Icons.search_rounded, size: 18, color: p.mutedText),
                    ),
                    IconButton(
                      tooltip: tr('Nova conversa'),
                      visualDensity: VisualDensity.compact,
                      onPressed: thinking ? null : chat.newConversation,
                      icon: Icon(Icons.add_comment_outlined,
                          size: 18, color: p.mutedText),
                    ),
                    PopupMenuButton<String>(
                      tooltip: tr('Conversas salvas'),
                      enabled: !thinking && chat.saved.isNotEmpty,
                      icon: Icon(Icons.forum_outlined,
                          size: 18, color: p.mutedText),
                      onSelected: chat.open,
                      itemBuilder: (_) => [
                        for (final c in chat.saved.take(40))
                          PopupMenuItem(
                            value: c.id,
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(c.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                              fontWeight:
                                                  c.id == chat.current.id
                                                      ? FontWeight.w700
                                                      : null)),
                                      Text(
                                          tr('{0}/{1} · {2} mensagens', [c.updated.day.toString().padLeft(2, '0'), c.updated.month.toString().padLeft(2, '0'), c.messages.length]),
                                          style: const TextStyle(fontSize: 11)),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: tr('Apagar conversa'),
                                  icon: const Icon(Icons.delete_outline_rounded,
                                      size: 18),
                                  onPressed: () {
                                    Navigator.of(context).pop();
                                    chat.deleteConversation(c.id);
                                  },
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    if (chat.messages.isNotEmpty && !thinking)
                      IconButton(
                        tooltip: tr('Limpar conversa'),
                        visualDensity: VisualDensity.compact,
                        onPressed: chat.clear,
                        icon: Icon(Icons.delete_sweep_outlined,
                            size: 18, color: p.mutedText),
                      ),
                    IconButton(
                      tooltip: tr('Fechar histórico'),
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
                          tr('As conversas com a {0} aparecem aqui.', [app.assistantName]),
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
                              if (thinking && live != null)
                                ChatBubble(
                                  message: ChatMessage('assistant', live),
                                  palette: p,
                                  maxWidth: box.maxWidth * 0.86,
                                  compact: true,
                                ),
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
              ),
            ],
          );
        },
      ),
    );
  }
}
