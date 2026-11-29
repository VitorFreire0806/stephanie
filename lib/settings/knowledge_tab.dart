part of 'settings_dialog.dart';

// ---------------------------------------------------------------------------
// Conhecimento: pastas de documentos da Tech Lab

/// Abre o seletor de pastas do sistema. Devolve null se cancelar.
Future<String?> pickFolder(String title) async {
  try {
    if (Platform.isWindows) {
      final r = await Process.run(
          'powershell',
          [
            '-NoProfile',
            '-STA',
            '-Command',
            "Add-Type -AssemblyName System.Windows.Forms; "
                "\$f = New-Object System.Windows.Forms.FolderBrowserDialog; "
                "\$f.Description = '${title.replaceAll("'", "''")}'; "
                "\$f.ShowNewFolderButton = \$false; "
                "if (\$f.ShowDialog() -eq 'OK') { [Console]::OutputEncoding = [Text.Encoding]::UTF8; \$f.SelectedPath }",
          ],
          stdoutEncoding: utf8);
      final out = (r.stdout as String).trim();
      return out.isEmpty ? null : out;
    }
    final r = await Process.run(
        'zenity', ['--file-selection', '--directory', '--title=$title']);
    final out = (r.stdout as String).trim();
    return out.isEmpty ? null : out;
  } catch (_) {
    return null;
  }
}

class _KnowledgeTab extends StatefulWidget {
  const _KnowledgeTab();

  @override
  State<_KnowledgeTab> createState() => _KnowledgeTabState();
}

class _KnowledgeTabState extends State<_KnowledgeTab> {
  final _path = TextEditingController();
  final _query = TextEditingController();
  List<KnowledgeHit>? _hits;

  @override
  void dispose() {
    _path.dispose();
    _query.dispose();
    super.dispose();
  }

  Future<void> _pick(AppController app) async {
    final folder =
        await pickFolder('Escolha uma pasta com documentos da Tech Lab');
    if (folder != null) app.addKnowledgeFolder(folder);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final kb = app.knowledge;
    return ListenableBuilder(
      listenable: kb,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Title(
              'Conhecimento',
              'Pastas com documentos da Tech Lab (propostas, tabela de preços, manuais, procedimentos). '
                  'A ${app.assistantName} procura nelas para responder. O índice fica neste computador; '
                  'só os trechos relevantes vão para o modelo, na hora da pergunta.'),
          const _Section('Pastas'),
          _Box(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (kb.folders.isEmpty)
                  Text('Nenhuma pasta ainda.',
                      style: TextStyle(color: p.mutedText, fontSize: 13)),
                for (final f in kb.folders)
                  _listRow(p,
                      leading: Icon(Icons.folder_outlined,
                          size: 18, color: p.accent),
                      title: f.split(Platform.pathSeparator).last,
                      subtitle: f,
                      trailing: IconButton(
                        tooltip: 'Tirar esta pasta',
                        onPressed: () => app.removeKnowledgeFolder(f),
                        icon: Icon(Icons.close_rounded,
                            color: p.mutedText, size: 20),
                      )),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _path,
                        style: TextStyle(color: p.text),
                        onSubmitted: (v) {
                          app.addKnowledgeFolder(v);
                          _path.clear();
                        },
                        decoration: _input(p, 'Caminho da pasta',
                            hint: r'C:\TechLab\Documentos'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () => _pick(app),
                      icon: Icon(Icons.folder_open_outlined,
                          size: 18, color: p.accent),
                      label: Text('Escolher…', style: TextStyle(color: p.text)),
                      style: OutlinedButton.styleFrom(
                          side: BorderSide(color: p.border)),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: _primary(p),
                      onPressed: () {
                        app.addKnowledgeFolder(_path.text);
                        _path.clear();
                      },
                      child: const Text('Adicionar'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (kb.indexing) ...[
                      SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: p.accent)),
                      const SizedBox(width: 8),
                      Text('Lendo os documentos…',
                          style: TextStyle(color: p.mutedText, fontSize: 12)),
                    ] else
                      Expanded(
                        child: Text(
                          kb.folders.isEmpty
                              ? 'Lê .txt, .md, .csv, .json, .html, .docx (Word) e .pdf.'
                              : '${kb.files} documento(s) · ${kb.chunkCount} trechos'
                                  '${kb.skipped > 0 ? ' · ${kb.skipped} ignorado(s)' : ''}'
                                  ' · lê .txt, .md, .csv, .json, .html, .docx e .pdf',
                          style: TextStyle(color: p.mutedText, fontSize: 12),
                        ),
                      ),
                    if (!kb.indexing && kb.folders.isNotEmpty)
                      TextButton.icon(
                        onPressed: kb.rebuild,
                        icon: Icon(Icons.refresh_rounded,
                            size: 16, color: p.accent),
                        label: Text('Ler de novo',
                            style: TextStyle(color: p.accent)),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (kb.folders.isNotEmpty) ...[
            const _Section('Busca por significado'),
            const _SemanticBox(),
          ],
          if (!kb.isEmpty) ...[
            const _Section('Testar a busca'),
            _Box(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _query,
                    style: TextStyle(color: p.text),
                    onSubmitted: (q) async {
                      final h = await kb.searchSmart(q, limit: 3);
                      if (mounted) setState(() => _hits = h);
                    },
                    decoration: _input(p, 'Pergunte algo e pressione Enter',
                        hint: 'ex.: quanto custa um site institucional?'),
                  ),
                  for (final h in _hits ?? const <KnowledgeHit>[])
                    Container(
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: p.text.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              '${h.chunk.file.split(Platform.pathSeparator).last} · relevância ${h.score.toStringAsFixed(1)}'
                              '${h.similarity == null ? '' : ' · significado ${(h.similarity! * 100).round()}%'}',
                              style: TextStyle(color: p.accent, fontSize: 11)),
                          const SizedBox(height: 4),
                          Text(
                            h.chunk.text.length > 320
                                ? '${h.chunk.text.substring(0, 320)}…'
                                : h.chunk.text,
                            style: TextStyle(
                                color: p.text, fontSize: 12, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  if (_hits != null && _hits!.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Nada encontrado.',
                          style: TextStyle(color: p.mutedText, fontSize: 12)),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
