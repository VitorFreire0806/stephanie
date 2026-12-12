import 'package:material_ui/material_ui.dart';

import '../ai/chat_session.dart';
import '../app_state.dart';
import '../features/conversation_export.dart';
import '../settings/settings_dialog.dart' show pickFolder;
import '../theme.dart';
import 'package:stephanie/i18n/i18n.dart';

/// Projetos e conversas: cada projeto junta vários chats e pode ter uma
/// pasta própria (ou usar a pasta central).
class ProjectsPanel extends StatefulWidget {
  const ProjectsPanel({super.key});

  @override
  State<ProjectsPanel> createState() => _ProjectsPanelState();
}

class _ProjectsPanelState extends State<ProjectsPanel> {
  final _collapsed = <String>{};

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
        listenable: Listenable.merge([chat, chat.thinking, chat.working]),
        builder: (context, _) {
          final busy = chat.thinking.value;
          final loose = chat.conversationsOf(null);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
                child: Row(
                  children: [
                    Icon(Icons.folder_copy_outlined, size: 16, color: p.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(tr('PROJETOS E CHATS'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: p.mutedText,
                              fontSize: 11,
                              letterSpacing: 1.6,
                              fontWeight: FontWeight.w600)),
                    ),
                    IconButton(
                      tooltip: tr('Novo projeto'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => showProjectDialog(context),
                      icon: Icon(Icons.create_new_folder_outlined, size: 18, color: p.mutedText),
                    ),
                    IconButton(
                      tooltip: tr('Fechar'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => app.toggleLeftPanel(LeftPanel.projects),
                      icon: Icon(Icons.close_rounded, size: 18, color: p.mutedText),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.border),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 14),
                  children: [
                    for (final pr in chat.projects) ...[
                      _projectHeader(app, p, pr, busy),
                      if (!_collapsed.contains(pr.id))
                        for (final c in chat.conversationsOf(pr.id)) _chatRow(app, p, c, busy, indent: true),
                      if (!_collapsed.contains(pr.id) && chat.conversationsOf(pr.id).isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(40, 2, 8, 6),
                          child: Text(tr('Nenhum chat ainda.'),
                              style: TextStyle(color: p.mutedText, fontSize: 12)),
                        ),
                      const SizedBox(height: 4),
                    ],
                    if (chat.conversationsOf(kGeneralProjectId).isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 10, 4, 4),
                        child: Text(
                            tr('GERAL · {0}', [app.features.heavyModel?.name ?? 'sem modelo pesado']),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: p.mutedText, fontSize: 10, letterSpacing: 1.4, fontWeight: FontWeight.w600)),
                      ),
                      for (final c in chat.conversationsOf(kGeneralProjectId)) _chatRow(app, p, c, busy),
                    ],
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 10, 4, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(tr('SEM PROJETO'),
                                style: TextStyle(
                                    color: p.mutedText,
                                    fontSize: 10,
                                    letterSpacing: 1.4,
                                    fontWeight: FontWeight.w600)),
                          ),
                          IconButton(
                            tooltip: tr('Novo chat sem projeto'),
                            visualDensity: VisualDensity.compact,
                            onPressed: busy ? null : () => chat.newConversation(keepProject: false),
                            icon: Icon(Icons.add_comment_outlined, size: 16, color: p.mutedText),
                          ),
                        ],
                      ),
                    ),
                    if (loose.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                        child: Text(tr('As conversas sem projeto aparecem aqui.'),
                            style: TextStyle(color: p.mutedText, fontSize: 12)),
                      ),
                    for (final c in loose) _chatRow(app, p, c, busy),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _projectHeader(AppController app, StephaniePalette p, Project pr, bool busy) {
    final chat = app.chat;
    final open = !_collapsed.contains(pr.id);
    final active = chat.current.projectId == pr.id;
    return Material(
      color: active ? p.accent.withValues(alpha: 0.08) : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => open ? _collapsed.add(pr.id) : _collapsed.remove(pr.id)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 4, 0, 4),
          child: Row(
            children: [
              Icon(open ? Icons.expand_more_rounded : Icons.chevron_right_rounded, size: 18, color: p.mutedText),
              SizedBox(width: 2),
              Icon(Icons.folder_rounded, size: 18, color: p.accent),
              SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(pr.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.text, fontSize: 13, fontWeight: FontWeight.w600)),
                    Text(
                        '${_modelName(app, pr.modelId) ?? 'modelo da ${app.assistantName}'} · '
                        '${pr.folder.isEmpty ? 'pasta central' : pr.folder.split(RegExp(r'[\\/]')).last}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.mutedText, fontSize: 11)),
                  ],
                ),
              ),
              if (chat.working.value.containsKey(pr.name))
                Tooltip(
                  message: tr('Trabalhando numa tarefa da {0}', [app.assistantName]),
                  child: SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 1.6, color: p.accent)),
                ),
              IconButton(
                tooltip: tr('Novo chat neste projeto'),
                visualDensity: VisualDensity.compact,
                onPressed: busy
                    ? null
                    : () {
                        _collapsed.remove(pr.id);
                        chat.newConversation(projectId: pr.id);
                      },
                icon: Icon(Icons.add_comment_outlined, size: 16, color: p.mutedText),
              ),
              PopupMenuButton<String>(
                tooltip: tr('Opções do projeto'),
                icon: Icon(Icons.more_vert_rounded, size: 16, color: p.mutedText),
                onSelected: (v) async {
                  switch (v) {
                    case 'edit':
                      await showProjectDialog(context, project: pr);
                    case 'folder':
                      await openUrl(pr.folder.isEmpty ? centralFolder() : pr.folder);
                    case 'delete':
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          backgroundColor: p.surface,
                          title: Text(tr('Apagar o projeto "{0}"?', [pr.name]), style: TextStyle(color: p.text)),
                          content: Text(
                              tr('Os chats dele continuam salvos, em "Sem projeto". A pasta e os arquivos não são apagados.'),
                              style: TextStyle(color: p.mutedText)),
                          actions: [
                            TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: Text(tr('Cancelar'), style: TextStyle(color: p.mutedText))),
                            FilledButton(
                                style: FilledButton.styleFrom(backgroundColor: StephaniePalette.bad),
                                onPressed: () => Navigator.pop(ctx, true),
                                child: Text(tr('Apagar projeto'))),
                          ],
                        ),
                      );
                      if (ok == true) chat.deleteProject(pr.id);
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'edit', child: Text(tr('Editar (nome, pasta, instruções)'))),
                  PopupMenuItem(value: 'folder', child: Text(tr('Abrir a pasta'))),
                  PopupMenuItem(value: 'delete', child: Text(tr('Apagar projeto'))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chatRow(AppController app, StephaniePalette p, Conversation c, bool busy, {bool indent = false}) {
    final chat = app.chat;
    final active = chat.current.id == c.id;
    String two(int v) => v.toString().padLeft(2, '0');
    return Padding(
      padding: EdgeInsets.only(left: indent ? 28 : 0),
      child: Material(
        color: active ? p.accent.withValues(alpha: 0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: busy ? null : () => chat.open(c.id),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
            child: Row(
              children: [
                Icon(c.pinned ? Icons.push_pin_rounded : Icons.chat_bubble_outline_rounded,
                    size: 14, color: active || c.pinned ? p.accent : p.mutedText),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.text, fontSize: 12.5)),
                      Text(
                          tr('{0}/{1} · {2} mensagens{3}', [two(c.updated.day), two(c.updated.month), c.messages.length, c.modelId == null ? '' : ' · ${_modelName(app, c.modelId) ?? '?'}']),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.mutedText, fontSize: 10.5)),
                    ],
                  ),
                ),
                PopupMenuButton<String?>(
                  tooltip: tr('Opções do chat'),
                  enabled: !busy,
                  icon: Icon(Icons.more_horiz_rounded, size: 16, color: p.mutedText),
                  onSelected: (v) {
                    if (v == '__model') {
                      _chooseChatModel(context, app, c);
                    } else if (v == '__pin') {
                      chat.togglePin(c.id);
                    } else if (v == '__export') {
                      _export(context, app, c);
                    } else if (v == '__delete') {
                      chat.deleteConversation(c.id);
                    } else if (v == '__none') {
                      chat.moveToProject(c.id, null);
                    } else if (v != null) {
                      chat.moveToProject(c.id, v);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                        value: '__pin', child: Text(c.pinned ? tr('Desafixar') : tr('Fixar no topo'))),
                    PopupMenuItem(value: '__model', child: Text(tr('Modelo de IA deste chat…'))),
                    if (c.messages.isNotEmpty)
                      PopupMenuItem(value: '__export', child: Text(tr('Exportar conversa'))),
                    for (final pr in chat.projects)
                      if (pr.id != c.projectId)
                        PopupMenuItem(value: pr.id, child: Text(tr('Mover para: {0}', [pr.name]))),
                    if (c.projectId != null)
                      PopupMenuItem(value: '__none', child: Text(tr('Tirar do projeto'))),
                    PopupMenuItem(value: '__delete', child: Text(tr('Apagar chat'))),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Salva a conversa como .md e avisa, com um botão para abrir a pasta.
Future<void> _export(BuildContext context, AppController app, Conversation c) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final f = await exportConversation(c,
        assistantName: app.assistantName,
        projectName: app.chat.projectById(c.projectId)?.name,
        modelName: (id) => _modelName(app, id));
    messenger.showSnackBar(SnackBar(
      content: Text(tr('Conversa salva em {0}', [f.path])),
      behavior: SnackBarBehavior.floating,
      width: 620,
      duration: const Duration(seconds: 8),
      action: SnackBarAction(label: tr('Abrir pasta'), onPressed: () => openUrl(f.parent.path)),
    ));
  } catch (e) {
    messenger.showSnackBar(SnackBar(
        content: Text(tr('Não consegui exportar: {0}', [e])),
        behavior: SnackBarBehavior.floating,
        width: 620));
  }
}

String? _modelName(AppController app, String? id) =>
    id == null ? null : app.models.where((m) => m.id == id).firstOrNull?.name;

/// Itens do seletor de modelo: o primeiro é "o padrão" (null).
List<DropdownMenuItem<String?>> _modelItems(AppController app, String defaultLabel) => [
      DropdownMenuItem<String?>(value: null, child: Text(defaultLabel, overflow: TextOverflow.ellipsis)),
      for (final m in app.models)
        DropdownMenuItem<String?>(value: m.id, child: Text(m.name, overflow: TextOverflow.ellipsis)),
    ];

Future<void> _chooseChatModel(BuildContext context, AppController app, Conversation c) async {
  final p = app.palette;
  final project = app.chat.projectById(c.projectId);
  String? picked = c.modelId;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(tr('Modelo deste chat'), style: TextStyle(color: p.text)),
        content: SizedBox(
          width: 420,
          child: DropdownButtonFormField<String?>(
            initialValue: picked,
            isExpanded: true,
            dropdownColor: p.surface,
            style: TextStyle(color: p.text),
            items: _modelItems(
                app,
                project == null
                    ? 'O da ${app.assistantName} (${app.activeModel?.name ?? 'nenhum'})'
                    : tr('O do projeto ({0})', [_modelName(app, project.modelId) ?? 'o da ${app.assistantName}'])),
            onChanged: (v) => set(() => picked = v),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancelar'), style: TextStyle(color: p.mutedText))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: p.accent, foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Usar'))),
        ],
      ),
    ),
  );
  if (ok == true) app.chat.setConversationModel(c.id, picked);
}

/// Criar ou editar um projeto: nome, pasta (própria ou central) e instruções.
Future<void> showProjectDialog(BuildContext context, {Project? project}) {
  return showDialog<void>(context: context, builder: (_) => _ProjectDialog(project: project));
}

class _ProjectDialog extends StatefulWidget {
  const _ProjectDialog({this.project});

  final Project? project;

  @override
  State<_ProjectDialog> createState() => _ProjectDialogState();
}

class _ProjectDialogState extends State<_ProjectDialog> {
  late final _name = TextEditingController(text: widget.project?.name ?? '');
  late final _notes = TextEditingController(text: widget.project?.notes ?? '');
  late String _folder = widget.project?.folder ?? '';
  late String? _modelId = widget.project?.modelId;
  late bool _useTools = widget.project?.useTools ?? true;

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  InputDecoration _dec(StephaniePalette p, String label, {String? hint}) => InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        labelStyle: TextStyle(color: p.mutedText),
        hintStyle: TextStyle(color: p.mutedText.withValues(alpha: 0.6)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: p.border)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: p.accent)),
      );

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final editing = widget.project != null;
    return AlertDialog(
      backgroundColor: p.surface,
      title: Text(editing ? tr('Editar projeto') : tr('Novo projeto'), style: TextStyle(color: p.text)),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
                controller: _name,
                autofocus: true,
                style: TextStyle(color: p.text),
                decoration: _dec(p, tr('Nome do projeto'), hint: tr('Site da loja'))),
            const SizedBox(height: 14),
            DropdownButtonFormField<String?>(
              initialValue: app.models.any((m) => m.id == _modelId) ? _modelId : null,
              isExpanded: true,
              dropdownColor: p.surface,
              style: TextStyle(color: p.text),
              decoration: _dec(p, tr('Modelo de IA do projeto')),
              items: _modelItems(app, tr('O mesmo da {0} ({1})', [app.assistantName, app.activeModel?.name ?? 'nenhum'])),
              onChanged: (v) => setState(() => _modelId = v),
            ),
            const SizedBox(height: 14),
            Text(tr('Pasta do projeto'), style: TextStyle(color: p.text, fontSize: 13)),
            const SizedBox(height: 4),
            RadioGroup<bool>(
              groupValue: _folder.isEmpty,
              onChanged: (central) async {
                if (central == true) {
                  setState(() => _folder = '');
                } else {
                  final f = await pickFolder(tr('Escolha a pasta do projeto'));
                  if (f != null && mounted) setState(() => _folder = f);
                }
              },
              child: Column(
                children: [
                  RadioListTile<bool>(
                    value: true,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Pasta central'), style: TextStyle(color: p.text, fontSize: 13)),
                    subtitle: Text(centralFolder(), style: TextStyle(color: p.mutedText, fontSize: 11)),
                  ),
                  RadioListTile<bool>(
                    value: false,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Uma pasta só deste projeto…'), style: TextStyle(color: p.text, fontSize: 13)),
                    subtitle: _folder.isEmpty
                        ? null
                        : Text(_folder, style: TextStyle(color: p.mutedText, fontSize: 11)),
                  ),
                ],
              ),
            ),
            SwitchListTile(
              value: _useTools,
              dense: true,
              contentPadding: EdgeInsets.zero,
              activeThumbColor: p.accent,
              onChanged: (v) => setState(() => _useTools = v),
              title: Text(tr('Pode usar ferramentas'), style: TextStyle(color: p.text, fontSize: 13)),
              subtitle: Text(tr('Arquivos da pasta, servidores, sites… Desligue para modelos pequenos que só escrevem.'),
                  style: TextStyle(color: p.mutedText, fontSize: 11)),
            ),
            const SizedBox(height: 10),
            TextField(
                controller: _notes,
                minLines: 2,
                maxLines: 5,
                style: TextStyle(color: p.text),
                decoration: _dec(p, tr('Instruções do projeto (opcional)'),
                    hint: tr('Ex.: site em 3 idiomas; entrega até sexta-feira.'))),
            const SizedBox(height: 6),
            Text(
                tr('Cada projeto pode usar um modelo diferente. A {0} manda tarefas para os projetos (vários ao mesmo tempo), recebe as respostas e analisa. No projeto, a IA segue as instruções e pode listar, ler e (com sua aprovação) salvar arquivos na pasta dele.', [app.assistantName]),
                style: TextStyle(color: p.mutedText, fontSize: 11.5, height: 1.4)),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Cancelar'), style: TextStyle(color: p.mutedText))),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: p.accent, foregroundColor: Colors.black),
          onPressed: () {
            final chat = app.chat;
            if (editing) {
              final pr = widget.project!
                ..name = _name.text.trim().isEmpty ? widget.project!.name : _name.text.trim()
                ..folder = _folder
                ..notes = _notes.text.trim()
                ..modelId = _modelId
                ..useTools = _useTools;
              chat.updateProject(pr);
            } else {
              final pr = chat.addProject(_name.text, folder: _folder, notes: _notes.text)
                ..modelId = _modelId
                ..useTools = _useTools;
              chat.updateProject(pr);
              chat.newConversation(projectId: pr.id);
            }
            Navigator.pop(context);
          },
          child: Text(editing ? tr('Salvar') : tr('Criar projeto')),
        ),
      ],
    );
  }
}
