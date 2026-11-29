import 'package:material_ui/material_ui.dart';

import '../ai/chat_session.dart';
import '../app_state.dart';
import '../i18n/i18n.dart';

/// Tira acentos e caixa, para "orcamento" achar "Orçamento".
String foldText(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ';
  const to = 'aaaaaeeeeiiiiooooouuuucnaaaaaeeeeiiiiooooouuuucn';
  final b = StringBuffer();
  for (final r in s.runes) {
    final ch = String.fromCharCode(r);
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch.toLowerCase() : to[i]);
  }
  return b.toString();
}

/// Conversas (salvas e a aberta) que têm o texto, com um trecho de cada.
List<(Conversation, String)> searchConversations(ChatSession chat, String query) {
  final q = foldText(query.trim());
  if (q.length < 2) return const [];
  final all = {...chat.saved, if (chat.current.messages.isNotEmpty) chat.current}.toList()
    ..sort((a, b) => b.updated.compareTo(a.updated));
  final out = <(Conversation, String)>[];
  for (final c in all) {
    for (final m in c.messages) {
      final f = foldText(m.text);
      final i = f.indexOf(q);
      if (i < 0) continue;
      final start = (i - 40).clamp(0, m.text.length);
      final end = (i + q.length + 60).clamp(0, m.text.length);
      out.add((c, '${start > 0 ? '…' : ''}${m.text.substring(start, end).replaceAll('\n', ' ')}${end < m.text.length ? '…' : ''}'));
      break;
    }
    if (out.length >= 50) break;
  }
  return out;
}

Future<void> showHistorySearch(BuildContext context) => showDialog<void>(
      context: context,
      builder: (_) => const _SearchDialog(),
    );

class _SearchDialog extends StatefulWidget {
  const _SearchDialog();

  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final results = searchConversations(app.chat, _q);
    return Dialog(
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: p.border)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 560),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
            child: TextField(
              autofocus: true,
              style: TextStyle(color: p.text, fontSize: 16),
              decoration: InputDecoration(
                border: InputBorder.none,
                icon: Icon(Icons.search_rounded, color: p.accent),
                hintText: tr('Procurar nas conversas…'),
                hintStyle: TextStyle(color: p.mutedText),
              ),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          Divider(height: 1, color: p.border),
          Flexible(
            child: _q.trim().length < 2
                ? Padding(
                    padding: const EdgeInsets.all(18),
                    child: Text(tr('Digite uma palavra para achar em todas as conversas salvas.'),
                        style: TextStyle(color: p.mutedText, fontSize: 13)),
                  )
                : results.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(18),
                        child: Text(tr('Nada encontrado.'), style: TextStyle(color: p.mutedText, fontSize: 13)),
                      )
                    : ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        children: [
                          for (final (c, snippet) in results)
                            ListTile(
                              leading: Icon(Icons.forum_outlined, size: 20, color: p.accent),
                              title: Text(c.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: p.text, fontWeight: FontWeight.w600, fontSize: 14)),
                              subtitle: Text(snippet,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: p.mutedText, fontSize: 12)),
                              trailing: Text(
                                  '${c.updated.day.toString().padLeft(2, '0')}/${c.updated.month.toString().padLeft(2, '0')}',
                                  style: TextStyle(color: p.mutedText, fontSize: 11)),
                              onTap: () {
                                app.chat.open(c.id);
                                if (!app.showHistory) app.toggleHistory();
                                Navigator.of(context).pop();
                              },
                            ),
                        ],
                      ),
          ),
        ]),
      ),
    );
  }
}
