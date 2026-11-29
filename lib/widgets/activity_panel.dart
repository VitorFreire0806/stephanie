import 'package:material_ui/material_ui.dart';

import '../ai/chat_session.dart';
import '../app_state.dart';
import '../theme.dart';
import 'package:stephanie/i18n/i18n.dart';

/// Bastidores: mostra, ao vivo, o que a assistente está fazendo — a pergunta,
/// o contexto usado, cada chamada ao modelo, o raciocínio, as ferramentas
/// (com argumentos e resultado) e quanto tempo levou.
class ActivityPanel extends StatefulWidget {
  const ActivityPanel({super.key});

  @override
  State<ActivityPanel> createState() => _ActivityPanelState();
}

class _ActivityPanelState extends State<ActivityPanel> {
  final _scroll = ScrollController();
  final _open = <TraceEntry>{};
  int _lastCount = -1;
  int _lastLen = -1;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _follow(ActivityTrace t) {
    final len = t.entries.isEmpty ? 0 : t.entries.last.detail.length;
    if (t.entries.length == _lastCount && len == _lastLen) return;
    _lastCount = t.entries.length;
    _lastLen = len;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  /// No tema claro as cores ficam mais fortes, para ler no fundo branco.
  static (String, Color) _style(TraceKind k, StephaniePalette p) {
    final light = p.brightness == Brightness.light;
    return switch (k) {
      TraceKind.question => ('›', light ? p.text : p.accent),
      TraceKind.context => ('≡', light ? const Color(0xFF2556C4) : const Color(0xFF7AA2F7)),
      TraceKind.model => ('◆', light ? const Color(0xFF6B3FC9) : const Color(0xFFBB9AF7)),
      TraceKind.thinking => ('…', p.mutedText),
      TraceKind.tool => ('→', light ? const Color(0xFFB45309) : StephaniePalette.warn),
      TraceKind.result => ('←', light ? const Color(0xFF15803D) : StephaniePalette.ok),
      TraceKind.answer => ('✓', light ? const Color(0xFF15803D) : StephaniePalette.ok),
      TraceKind.error => ('✗', light ? const Color(0xFFC81E1E) : StephaniePalette.bad),
      TraceKind.voice => ('♪', light ? const Color(0xFF0E7490) : const Color(0xFF7DCFFF)),
      TraceKind.info => ('·', p.mutedText),
    };
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final trace = app.chat.trace;
    const mono = TextStyle(fontFamily: 'Consolas', fontSize: 12, height: 1.35);
    String two(int v) => v.toString().padLeft(2, '0');
    return DecoratedBox(
      decoration: BoxDecoration(
        // Claro: painel branco e letra preta. Escuro: vidro escuro.
        color: p.brightness == Brightness.light ? p.surface : Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: p.border),
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge([trace, app.chat.thinking]),
        builder: (context, _) {
          _follow(trace);
          final busy = app.chat.thinking.value;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
                child: Row(
                  children: [
                    Icon(Icons.insights_rounded, size: 16, color: p.accent),
                    const SizedBox(width: 8),
                    Text(tr('BASTIDORES'),
                        style: TextStyle(
                            color: p.mutedText,
                            fontSize: 11,
                            letterSpacing: 1.6,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(width: 10),
                    if (busy) ...[
                      SizedBox(
                          width: 10,
                          height: 10,
                          child: CircularProgressIndicator(strokeWidth: 1.5, color: p.accent)),
                      const SizedBox(width: 6),
                      Text('trabalhando', style: TextStyle(color: p.accent, fontSize: 11)),
                    ],
                    const Spacer(),
                    IconButton(
                      tooltip: tr('Limpar os bastidores'),
                      visualDensity: VisualDensity.compact,
                      onPressed: trace.entries.isEmpty ? null : trace.clear,
                      icon: Icon(Icons.delete_sweep_outlined, size: 18, color: p.mutedText),
                    ),
                    IconButton(
                      tooltip: tr('Fechar os bastidores'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => app.toggleLeftPanel(LeftPanel.activity),
                      icon: Icon(Icons.close_rounded, size: 18, color: p.mutedText),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.border),
              Expanded(
                child: trace.entries.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          tr('Aqui aparece, ao vivo, o que a {0} faz: o que ela procura, quais ferramentas usa, o raciocínio do modelo e quanto tempo cada passo leva.', [app.assistantName]),
                          style: mono.copyWith(color: p.mutedText),
                        ),
                      )
                    : Scrollbar(
                        controller: _scroll,
                        thumbVisibility: true,
                        child: ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(12, 8, 14, 12),
                          itemCount: trace.entries.length,
                          itemBuilder: (context, i) {
                            final e = trace.entries[i];
                            final (mark, color) = _style(e.kind, p);
                            final thinking = e.kind == TraceKind.thinking;
                            final open = _open.contains(e);
                            final time =
                                '${two(e.time.hour)}:${two(e.time.minute)}:${two(e.time.second)}';
                            final hasDetail = e.detail.trim().isNotEmpty && !thinking;
                            return InkWell(
                              onTap: hasDetail
                                  ? () => setState(() => open ? _open.remove(e) : _open.add(e))
                                  : null,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Text.rich(
                                      TextSpan(children: [
                                        TextSpan(
                                            text: '$time ',
                                            style: mono.copyWith(
                                                color: p.mutedText.withValues(alpha: 0.6))),
                                        TextSpan(text: '$mark ', style: mono.copyWith(color: color)),
                                        TextSpan(
                                            text: e.text,
                                            style: mono.copyWith(
                                                color: e.kind == TraceKind.question ? p.text : color)),
                                        if (hasDetail)
                                          TextSpan(
                                              text: open ? '  ▾' : '  ▸',
                                              style: mono.copyWith(color: p.mutedText)),
                                      ]),
                                    ),
                                    // O raciocínio aparece direto, enquanto chega.
                                    if (thinking || open)
                                      Container(
                                        margin: const EdgeInsets.only(left: 62, top: 2, bottom: 4),
                                        padding: const EdgeInsets.only(left: 8),
                                        decoration: BoxDecoration(
                                            border: Border(
                                                left: BorderSide(
                                                    color: color.withValues(alpha: 0.4), width: 2))),
                                        child: SelectableText(
                                          thinking && e.detail.length > 1600
                                              ? '…${e.detail.substring(e.detail.length - 1600)}'
                                              : e.detail.trim(),
                                          style: mono.copyWith(
                                              color: thinking
                                                  ? p.mutedText
                                                  : p.text.withValues(alpha: 0.85),
                                              fontStyle: thinking ? FontStyle.italic : null),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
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
