import 'package:material_ui/material_ui.dart';

import '../ai/ai_models.dart';
import '../app_state.dart';
import '../settings/settings_dialog.dart';
import '../theme.dart';
import 'video.dart';
import 'package:stephanie/i18n/i18n.dart';

enum QuickAction { video, publish, backup }

Future<void> runQuickAction(BuildContext context, QuickAction action) {
  final app = AppScope.read(context);
  return switch (action) {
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
            tr('Escreva o texto de narração de um vídeo curto (60 a 90 segundos) sobre: "{0}". Português do Brasil, tom simpático e profissional, frases curtas para serem faladas. Não inclua a apresentação inicial (ela é feita à parte), nem títulos, marcações ou indicações de cena: só o texto falado.', [_title.text.trim()])),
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
        intro: tr('Olá, eu sou a {0}.', [widget.app.assistantName]),
        accentHex: (widget.app.palette.accent.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0'),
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
