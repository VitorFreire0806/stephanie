import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../i18n/i18n.dart';
import '../services/updates.dart';
import '../theme.dart';

/// Selo "Atualização" ao lado do nome da assistente. Só aparece quando o
/// GitHub tem uma versão mais nova; um clique abre a janela de atualizar.
class UpdateBadge extends StatelessWidget {
  const UpdateBadge({super.key, required this.info, required this.palette, this.ghost = false});

  final UpdateInfo info;
  final StephaniePalette palette;

  /// Cópia invisível do outro lado do nome, para o nome continuar no centro.
  final bool ghost;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final chip = Material(
      color: p.accent.withValues(alpha: 0.14),
      shape: StadiumBorder(side: BorderSide(color: p.accent.withValues(alpha: 0.7))),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: ghost ? null : () => showUpdateDialog(context, info),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.system_update_alt_rounded, size: 15, color: p.accent),
            const SizedBox(width: 6),
            Text(tr('Atualização'),
                style: TextStyle(color: p.accent, fontSize: 12.5, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
    if (ghost) return ExcludeSemantics(child: Opacity(opacity: 0, child: IgnorePointer(child: chip)));
    return Tooltip(message: tr('Nova versão disponível: v{0}', [info.latest]), child: chip);
  }
}

/// Janela de atualização: mostra a versão nova e instala (no Windows a
/// Stephanie baixa, fecha e abre de novo; no Linux leva à página da versão).
Future<void> showUpdateDialog(BuildContext context, UpdateInfo info) => showDialog<void>(
      context: context,
      builder: (_) => _UpdateDialog(info: info),
    );

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.info});
  final UpdateInfo info;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _installing = false;
  String? _status;
  double? _progress;

  Future<void> _install() async {
    setState(() {
      _installing = true;
      _status = tr('Baixando…');
    });
    try {
      await downloadAndInstall(widget.info, (status, progress) {
        if (mounted) {
          setState(() {
            _status = status;
            _progress = progress;
          });
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _installing = false;
          _progress = null;
          _status = e is StateError ? e.message : tr('Falha na atualização: {0}', [e]);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppScope.of(context).palette;
    final info = widget.info;
    final canInstall = info.canInstall && Platform.isWindows;
    return AlertDialog(
      backgroundColor: p.surface,
      title: Text(tr('Atualizar para a v{0}?', [info.latest]), style: TextStyle(color: p.text)),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Você está na v{0}.', [kAppVersion]), style: TextStyle(color: p.mutedText, fontSize: 13)),
            const SizedBox(height: 8),
            Text(
                canInstall
                    ? tr('{0} baixa a versão nova, fecha e abre de novo sozinha. As suas configurações e conversas ficam.', [AppScope.of(context).assistantName])
                    : tr('Neste sistema, baixe a versão nova na página do GitHub.'),
                style: TextStyle(color: p.text, fontSize: 13)),
            if (_status != null) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(value: _progress, color: p.accent, backgroundColor: p.border),
              const SizedBox(height: 6),
              Text(_status!, style: TextStyle(color: p.mutedText, fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: info.url == null ? null : () => openUrl(info.url!),
          child: Text(tr('O que mudou'), style: TextStyle(color: p.mutedText)),
        ),
        TextButton(
          onPressed: _installing ? null : () => Navigator.pop(context),
          child: Text(tr('Agora não'), style: TextStyle(color: p.mutedText)),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: p.brightness == Brightness.dark ? Colors.black : Colors.white),
          onPressed: _installing
              ? null
              : canInstall
                  ? _install
                  : () => openUrl(info.url ?? 'https://github.com/$kRepoOwner/$kRepoName/releases/latest'),
          icon: Icon(canInstall ? Icons.system_update_alt_rounded : Icons.open_in_new_rounded, size: 18),
          label: Text(_installing
              ? tr('Instalando…')
              : canInstall
                  ? tr('Atualizar agora')
                  : tr('Abrir no GitHub')),
        ),
      ],
    );
  }
}
