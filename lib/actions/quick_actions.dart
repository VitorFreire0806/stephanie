import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../ai/ai_models.dart';
import '../app_state.dart';
import '../features/clients.dart';
import '../settings/settings_dialog.dart';
import '../theme.dart';
import 'budget.dart';
import 'video.dart';
import 'package:stephanie/i18n/i18n.dart';

enum QuickAction { budget, video, publish, backup }

Future<void> runQuickAction(BuildContext context, QuickAction action) {
  final app = AppScope.read(context);
  return switch (action) {
    QuickAction.budget => showDialog<void>(
        context: context, builder: (_) => _BudgetDialog(app: app)),
    QuickAction.video => showDialog<void>(
        context: context, builder: (_) => _VideoDialog(app: app)),
    QuickAction.publish => _serverAction(context, app, publish: true),
    QuickAction.backup => _serverAction(context, app, publish: false),
  };
}

InputDecoration _field(StephaniePalette p, String label, {String? hint}) =>
    InputDecoration(
      labelText: label,
      hintText: hint,
      isDense: true,
      labelStyle: TextStyle(color: p.mutedText),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: p.border)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: p.accent)),
    );

void _toast(BuildContext context, String m) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(m), behavior: SnackBarBehavior.floating, width: 560));

// ---------------------------------------------------------------------------
// Publicar site / Fazer backup (comando SSH configurado no servidor)

Future<void> _serverAction(BuildContext context, AppController app,
    {required bool publish}) async {
  final label = publish ? tr('Publicar site') : tr('Fazer backup');
  String cmdOf(ServerConfig s) => publish ? s.publishCommand : s.backupCommand;
  final candidates =
      app.servers.where((s) => s.isSsh && cmdOf(s).trim().isNotEmpty).toList();
  if (candidates.isEmpty) {
    _toast(context,
        tr('Para "{0}", informe o comando no servidor: Configurações > Servidores > Editar > Ações rápidas.', [label]));
    showSettings(context, tab: SettingsTab.servidores);
    return;
  }
  final p = app.palette;
  // Prefere o servidor mostrado no card; com vários, a pessoa escolhe.
  var server = candidates.firstWhere((s) => s.id == app.selectedServer?.id,
      orElse: () => candidates.first);
  final go = await showDialog<ServerConfig>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(label, style: TextStyle(color: p.text)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (candidates.length > 1)
                DropdownButton<String>(
                  value: server.id,
                  isExpanded: true,
                  dropdownColor: p.surface,
                  items: [
                    for (final s in candidates)
                      DropdownMenuItem(
                          value: s.id,
                          child: Text(s.name, style: TextStyle(color: p.text))),
                  ],
                  onChanged: (id) => setState(
                      () => server = candidates.firstWhere((s) => s.id == id)),
                )
              else
                Text(tr('Servidor: {0}', [server.name]),
                    style: TextStyle(color: p.text)),
              const SizedBox(height: 10),
              Text(tr('Comando que será executado:'),
                  style: TextStyle(color: p.mutedText, fontSize: 12)),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(8)),
                child: SelectableText(cmdOf(server),
                    style: TextStyle(
                        color: p.text, fontFamily: 'Consolas', fontSize: 13)),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Cancelar'), style: TextStyle(color: p.mutedText))),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: p.accent, foregroundColor: Colors.black),
            onPressed: () => Navigator.pop(ctx, server),
            child: Text(tr('Executar')),
          ),
        ],
      ),
    ),
  );
  if (go == null || !context.mounted) return;
  _toast(context, '$label em ${go.name}…');
  String result;
  bool ok;
  try {
    final (code, out) = await app.features.runOnServer(go, cmdOf(go),
        kind: label.toLowerCase().contains('backup') ? 'backup' : 'publicar',
        origin: tr('botão'),
        timeout: const Duration(minutes: 10));
    ok = code == 0;
    result =
        tr('Código de saída: {0}\n\n{1}', [code, out.trim().isEmpty ? '(sem saída)' : out.trim()]);
  } catch (e) {
    ok = false;
    result = e is StateError ? e.message : '$e';
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: p.surface,
      title: Row(children: [
        Icon(ok ? Icons.check_circle_outline : Icons.error_outline,
            color: ok ? StephaniePalette.ok : StephaniePalette.bad),
        const SizedBox(width: 8),
        Text(ok ? tr('{0}: concluído', [label]) : tr('{0}: falhou', [label]),
            style: TextStyle(color: p.text)),
      ]),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 360),
        child: SingleChildScrollView(
          child: SelectableText(
            result.length > 8000
                ? '…${result.substring(result.length - 8000)}'
                : result,
            style:
                TextStyle(color: p.text, fontFamily: 'Consolas', fontSize: 12),
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: Text(tr('Fechar')))
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Novo orçamento

class _ItemRow {
  final desc = TextEditingController();
  final qty = TextEditingController(text: '1');
  final price = TextEditingController();

  void dispose() {
    desc.dispose();
    qty.dispose();
    price.dispose();
  }
}

double _num(String s) =>
    double.tryParse(s.trim().replaceAll('.', '').replaceAll(',', '.')) ??
    double.tryParse(s.trim()) ??
    0;

class _BudgetDialog extends StatefulWidget {
  const _BudgetDialog({required this.app});

  final AppController app;

  @override
  State<_BudgetDialog> createState() => _BudgetDialogState();
}

class _BudgetDialogState extends State<_BudgetDialog> {
  final _client = TextEditingController();
  final _contact = TextEditingController();
  final _validity = TextEditingController(text: '15');
  final _notes = TextEditingController();
  final _items = [_ItemRow()];
  String _currency = '€';
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_client, _contact, _validity, _notes]) {
      c.dispose();
    }
    for (final i in _items) {
      i.dispose();
    }
    super.dispose();
  }

  double get _total =>
      _items.fold(0, (a, i) => a + _num(i.qty.text) * _num(i.price.text));

  Future<void> _generate() async {
    final items = [
      for (final i in _items)
        if (i.desc.text.trim().isNotEmpty)
          BudgetItem(i.desc.text.trim(), _num(i.qty.text), _num(i.price.text)),
    ];
    if (_client.text.trim().isEmpty || items.isEmpty) {
      setState(() => _error = tr('Informe o cliente e pelo menos um item.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await issueDocument(widget.app, Budget(
        number: widget.app.nextBudgetNumber(),
        client: _client.text.trim(),
        contact: _contact.text.trim(),
        items: items,
        currency: _currency,
        validityDays: int.tryParse(_validity.text.trim()) ?? 15,
        notes: _notes.text.trim(),
      ));
      await openUrl(file.path);
      if (mounted) {
        Navigator.pop(context);
        _toast(context, tr('Orçamento salvo em {0}', [file.path]));
      }
    } catch (e) {
      setState(() {
        _busy = false;
        _error = tr('Não consegui gerar o PDF: {0}', [e]);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.app.palette;
    final st = TextStyle(color: p.text);
    return AlertDialog(
      backgroundColor: p.surface,
      title: Text(tr('Novo orçamento'), style: TextStyle(color: p.text)),
      content: SizedBox(
        width: 680,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(
                    flex: 3,
                    child: TextField(
                        controller: _client,
                        style: st,
                        decoration: _field(p, tr('Cliente')))),
                const SizedBox(width: 10),
                Expanded(
                    flex: 3,
                    child: TextField(
                        controller: _contact,
                        style: st,
                        decoration: _field(p, tr('Contato (opcional)')))),
              ]),
              const SizedBox(height: 14),
              Text(tr('Itens'), style: TextStyle(color: p.mutedText, fontSize: 12)),
              const SizedBox(height: 6),
              for (final (n, it) in _items.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    Expanded(
                        flex: 6,
                        child: TextField(
                            controller: it.desc,
                            style: st,
                            onChanged: (_) => setState(() {}),
                            decoration: _field(p, tr('Descrição')))),
                    const SizedBox(width: 8),
                    Expanded(
                        flex: 2,
                        child: TextField(
                            controller: it.qty,
                            style: st,
                            onChanged: (_) => setState(() {}),
                            decoration: _field(p, tr('Qtd.')))),
                    const SizedBox(width: 8),
                    Expanded(
                        flex: 3,
                        child: TextField(
                            controller: it.price,
                            style: st,
                            onChanged: (_) => setState(() {}),
                            decoration: _field(p, tr('Valor unit.')))),
                    IconButton(
                      tooltip: tr('Remover item'),
                      onPressed: _items.length == 1
                          ? null
                          : () => setState(() => _items.removeAt(n).dispose()),
                      icon: Icon(Icons.remove_circle_outline,
                          color: p.mutedText, size: 20),
                    ),
                  ]),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _items.add(_ItemRow())),
                  icon: Icon(Icons.add, color: p.accent, size: 18),
                  label:
                      Text(tr('Adicionar item'), style: TextStyle(color: p.accent)),
                ),
              ),
              const SizedBox(height: 6),
              Row(children: [
                DropdownButton<String>(
                  value: _currency,
                  dropdownColor: p.surface,
                  items: [
                    for (final c in const ['€', 'R\$', 'US\$'])
                      DropdownMenuItem(value: c, child: Text(c, style: st)),
                  ],
                  onChanged: (v) => setState(() => _currency = v ?? '€'),
                ),
                const SizedBox(width: 12),
                SizedBox(
                    width: 140,
                    child: TextField(
                        controller: _validity,
                        style: st,
                        decoration: _field(p, tr('Validade (dias)')))),
                const Spacer(),
                Text(tr('Total: {0}', [money(_total, _currency)]),
                    style: TextStyle(
                        color: p.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w600)),
              ]),
              const SizedBox(height: 12),
              TextField(
                  controller: _notes,
                  style: st,
                  maxLines: 3,
                  decoration:
                      _field(p, tr('Observações (prazo, forma de pagamento…)'))),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!,
                    style: const TextStyle(
                        color: StephaniePalette.bad, fontSize: 12)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(tr('Cancelar'), style: TextStyle(color: p.mutedText))),
        FilledButton.icon(
          style: FilledButton.styleFrom(
              backgroundColor: p.accent, foregroundColor: Colors.black),
          onPressed: _busy ? null : _generate,
          icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
          label: Text(_busy ? tr('Gerando…') : tr('Gerar PDF')),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Gerar vídeo

class _VideoDialog extends StatefulWidget {
  const _VideoDialog({required this.app});

  final AppController app;

  @override
  State<_VideoDialog> createState() => _VideoDialogState();
}

class _VideoDialogState extends State<_VideoDialog> {
  final _title = TextEditingController();
  final _script = TextEditingController();
  String? _status;
  bool _error = false;
  bool _busy = false;
  bool _hasFfmpeg = findFfmpeg() != null;

  @override
  void dispose() {
    _title.dispose();
    _script.dispose();
    super.dispose();
  }

  void _show(String? m, {bool error = false}) => setState(() {
        _status = m;
        _error = error;
      });

  Future<void> _writeWithAi() async {
    final model = widget.app.activeModel;
    if (model == null) {
      return _show(tr('Conecte um modelo de IA primeiro.'), error: true);
    }
    if (_title.text.trim().isEmpty) {
      return _show(tr('Escreva o tema no título.'), error: true);
    }
    setState(() => _busy = true);
    _show(tr('Escrevendo o roteiro…'));
    try {
      final r = await AiClient(model).chat([
        ChatTurn(
            'user',
            tr('Escreva o texto de narração de um vídeo curto (60 a 90 segundos) da Tech Lab Development sobre: "{0}". Português do Brasil, tom simpático e profissional, frases curtas para serem faladas. Não inclua a apresentação inicial (ela é feita à parte), nem títulos, marcações ou indicações de cena: só o texto falado.', [_title.text.trim()])),
      ],
          system: tr('Você escreve roteiros de narração para vídeos de marketing.'),
          maxTokens: 4000);
      _script.text =
          r.text.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '').trim();
      _show(null);
    } catch (e) {
      _show(tr('Não consegui escrever o roteiro: {0}', [e]), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install() async {
    setState(() => _busy = true);
    _show(tr('Instalando o ffmpeg… o Windows pode pedir permissão.'));
    final err = await installFfmpeg();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _hasFfmpeg = findFfmpeg() != null;
    });
    _show(err ?? tr('ffmpeg instalado.'), error: err != null);
  }

  Future<void> _make() async {
    final voice = widget.app.conversationVoice;
    if (voice == null) {
      return _show(tr('Escolha uma voz em Configurações > Vozes.'), error: true);
    }
    if (_script.text.trim().isEmpty) {
      return _show(tr('Escreva o roteiro (ou peça à IA).'), error: true);
    }
    setState(() => _busy = true);
    try {
      final file = await makeVideo(
        title: _title.text.trim(),
        script: _script.text,
        voice: voice,
        assistantName: widget.app.assistantName,
        onStatus: (s) => _show(s),
      );
      await openUrl(file.path);
      _show(tr('Pronto: {0}', [file.path]));
    } catch (e) {
      _show(e is StateError ? e.message : '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final p = app.palette;
    final st = TextStyle(color: p.text);
    final voice = app.conversationVoice;
    return AlertDialog(
      backgroundColor: p.surface,
      title: Text(tr('Gerar vídeo'), style: TextStyle(color: p.text)),
      content: SizedBox(
        width: 640,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('A {0} abre o vídeo se apresentando e narra o roteiro com a voz {1}.', [app.assistantName, voice?.summary.isNotEmpty == true ? voice!.summary : voice?.name ?? '(nenhuma)']),
              style: TextStyle(color: p.mutedText, fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 12),
            TextField(
                controller: _title,
                style: st,
                decoration: _field(p, tr('Título / tema'))),
            const SizedBox(height: 10),
            TextField(
              controller: _script,
              style: st,
              minLines: 6,
              maxLines: 12,
              decoration: _field(p, tr('Roteiro (texto falado)')),
            ),
            const SizedBox(height: 8),
            Row(children: [
              TextButton.icon(
                onPressed: _busy ? null : _writeWithAi,
                icon: Icon(Icons.auto_awesome, color: p.accent, size: 18),
                label: Text(tr('Escrever com a IA'),
                    style: TextStyle(color: p.accent)),
              ),
              const Spacer(),
              if (!_hasFfmpeg)
                TextButton(
                  onPressed: _busy ? null : _install,
                  child: Text(tr('Instalar ffmpeg (para MP4)'),
                      style: TextStyle(color: p.mutedText)),
                ),
            ]),
            if (!_hasFfmpeg)
              Text(tr('Sem o ffmpeg, sai só a narração em áudio (WAV).'),
                  style: TextStyle(color: p.mutedText, fontSize: 11)),
            if (_status != null) ...[
              const SizedBox(height: 8),
              Text(_status!,
                  style: TextStyle(
                      color: _error ? StephaniePalette.bad : p.text,
                      fontSize: 12)),
            ],
            if (_busy) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                  color: p.accent, backgroundColor: p.border),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(tr('Fechar'), style: TextStyle(color: p.mutedText))),
        FilledButton.icon(
          style: FilledButton.styleFrom(
              backgroundColor: p.accent, foregroundColor: Colors.black),
          onPressed: _busy ? null : _make,
          icon: const Icon(Icons.movie_creation_outlined, size: 18),
          label: Text(_hasFfmpeg ? tr('Gerar vídeo') : tr('Gerar narração')),
        ),
      ],
    );
  }
}

/// Usado pela ferramenta de orçamento (a IA monta e o PDF abre).
Future<String> createBudgetFromArgs(
    AppController app, Map<String, dynamic> a) async {
  final items = <BudgetItem>[];
  for (final raw in (a['itens'] as List? ?? const [])) {
    if (raw is! Map) continue;
    final desc = '${raw['descricao'] ?? raw['description'] ?? ''}'.trim();
    if (desc.isEmpty) continue;
    final q = raw['quantidade'];
    final v = raw['valor'] ?? raw['valor_unitario'];
    items.add(BudgetItem(desc, q is num ? q.toDouble() : _num('${q ?? 1}'),
        v is num ? v.toDouble() : _num('${v ?? 0}')));
  }
  if (items.isEmpty) {
    return tr('Faltam os itens do orçamento (descrição, quantidade e valor).');
  }
  final file = await issueDocument(app, Budget(
    number: app.nextBudgetNumber(),
    client: '${a['cliente'] ?? 'Cliente'}',
    contact: '${a['contato'] ?? ''}',
    items: items,
    currency: '${a['moeda'] ?? '€'}',
    validityDays: (a['validade_dias'] as num?)?.toInt() ?? 15,
    notes: '${a['observacoes'] ?? ''}',
  ));
  await openUrl(file.path);
  if (!File(file.path).existsSync()) return tr('Falhou ao salvar o PDF.');
  return tr('Orçamento gerado e aberto: {0}', [file.path]);
}
