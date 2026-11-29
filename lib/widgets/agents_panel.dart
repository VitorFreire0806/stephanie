import 'package:material_ui/material_ui.dart';

import '../ai/chat_session.dart';
import '../app_state.dart';
import '../i18n/i18n.dart';
import '../theme.dart';

/// Agentes e projetos trabalhando: nome, modelo, o que estão fazendo, o último
/// resultado. Dá para abrir a conversa de cada um e parar no meio.
class AgentsPanel extends StatelessWidget {
  const AgentsPanel({super.key});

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
      child: ValueListenableBuilder<Map<String, String>>(
        valueListenable: chat.working,
        builder: (context, working, _) {
          // Agentes com nome e a conversa de tarefas de cada projeto.
          final items = <(Project, Conversation)>[];
          for (final pr in chat.projects) {
            for (final c in chat.conversationsOf(pr.id)) {
              if (c.delegated) items.add((pr, c));
            }
          }
          String labelOf(Project pr, Conversation c) =>
              c.agentName == null ? pr.name : '${pr.name} · ${c.agentName}';
          items.sort((a, b) {
            final wa = working.containsKey(labelOf(a.$1, a.$2)) ? 0 : 1;
            final wb = working.containsKey(labelOf(b.$1, b.$2)) ? 0 : 1;
            return wa != wb ? wa - wb : b.$2.updated.compareTo(a.$2.updated);
          });
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
                child: Row(children: [
                  Icon(Icons.smart_toy_outlined, size: 16, color: p.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(tr('AGENTES'),
                        style: TextStyle(color: p.mutedText, fontSize: 11, letterSpacing: 1.6, fontWeight: FontWeight.w600)),
                  ),
                  if (working.isNotEmpty)
                    Text(tr('{0} trabalhando', [working.length]), style: TextStyle(color: p.accent, fontSize: 11)),
                  IconButton(
                    tooltip: tr('Fechar'),
                    onPressed: () => app.toggleLeftPanel(LeftPanel.agents),
                    icon: Icon(Icons.close_rounded, size: 18, color: p.mutedText),
                  ),
                ]),
              ),
              Divider(height: 1, color: p.border),
              Expanded(
                child: items.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                            tr('Nenhum agente ainda. Peça, por exemplo: "crie o projeto Site com um pesquisador e um redator". Cada agente trabalha ao mesmo tempo, com o modelo que você escolher.'),
                            style: TextStyle(color: p.mutedText, fontSize: 13, height: 1.4)),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(10),
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, i) {
                          final (pr, c) = items[i];
                          final label = labelOf(pr, c);
                          return _AgentTile(
                            palette: p,
                            name: c.agentName ?? tr('Tarefas da assistente'),
                            project: pr.name,
                            model: working[label] ??
                                chat.modelFor(c, app.activeModel, app.models)?.name ??
                                tr('sem modelo'),
                            busy: working.containsKey(label),
                            last: c.messages.where((m) => !m.fromUser).lastOrNull?.text ??
                                (c.mission ?? ''),
                            failed: c.messages.lastOrNull?.error ?? false,
                            onOpen: () {
                              chat.open(c.id);
                              if (!app.showHistory) app.toggleHistory();
                            },
                            onStop: () => chat.stopWorker(label),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _AgentTile extends StatelessWidget {
  const _AgentTile({
    required this.palette,
    required this.name,
    required this.project,
    required this.model,
    required this.busy,
    required this.last,
    required this.failed,
    required this.onOpen,
    required this.onStop,
  });

  final StephaniePalette palette;
  final String name, project, model, last;
  final bool busy, failed;
  final VoidCallback onOpen, onStop;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Material(
      color: busy ? p.accent.withValues(alpha: 0.08) : p.text.withValues(alpha: 0.03),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: busy ? p.accent.withValues(alpha: 0.5) : p.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.text, fontSize: 13, fontWeight: FontWeight.w600)),
              ),
              if (busy) ...[
                SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.6, color: p.accent)),
                IconButton(
                  tooltip: tr('Parar'),
                  visualDensity: VisualDensity.compact,
                  onPressed: onStop,
                  icon: Icon(Icons.stop_circle_outlined, size: 18, color: p.mutedText),
                ),
              ] else
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Icon(failed ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
                      size: 16, color: failed ? StephaniePalette.bad : p.mutedText),
                ),
            ]),
            const SizedBox(height: 2),
            Text('$project · $model',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.mutedText, fontSize: 11)),
            if (busy) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(minHeight: 3, color: p.accent, backgroundColor: p.border),
              ),
            ],
            if (last.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Text(last.trim(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.text.withValues(alpha: 0.8), fontSize: 12, height: 1.35)),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}
