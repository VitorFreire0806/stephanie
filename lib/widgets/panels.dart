import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Caixa de texto para os comandos futuros. Por enquanto não envia nada.
class PromptBar extends StatelessWidget {
  const PromptBar(
      {super.key, required this.palette, required this.assistantName});

  final StephaniePalette palette;
  final String assistantName;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.only(left: 22, right: 8),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              minLines: 1,
              maxLines: 5,
              style: TextStyle(color: palette.text, fontSize: 15),
              decoration: InputDecoration(
                border: InputBorder.none,
                hintText: 'Fale com a $assistantName…',
                hintStyle: TextStyle(color: palette.mutedText),
              ),
            ),
          ),
          IconButton(
            onPressed: null, // ainda sem função
            icon: const Icon(Icons.arrow_upward_rounded),
            disabledColor: palette.mutedText.withValues(alpha: 0.6),
          ),
        ],
      ),
    );
  }
}

/// Bolinhas dos temas e o botão de configurações.
class ThemePicker extends StatelessWidget {
  const ThemePicker({
    super.key,
    required this.current,
    required this.palette,
    required this.onChanged,
    required this.onSettings,
  });

  final StephanieTheme current;
  final StephaniePalette palette;
  final ValueChanged<StephanieTheme> onChanged;
  final VoidCallback onSettings;

  static const _swatch = {
    StephanieTheme.claro: Color(0xFFFFFFFF),
    StephanieTheme.limao: Color(0xFFC5FF3D),
    StephanieTheme.vermelho: Color(0xFFFF1E24),
    StephanieTheme.azul: Color(0xFF2F6BFF),
  };

  static const label = {
    StephanieTheme.claro: 'Tema claro',
    StephanieTheme.limao: 'Tema escuro limão',
    StephanieTheme.vermelho: 'Tema escuro vermelho',
    StephanieTheme.azul: 'Tema azul royal',
  };

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final t in StephanieTheme.values)
          Semantics(
            button: true,
            selected: t == current,
            label: label[t],
            child: GestureDetector(
              onTap: () => onChanged(t),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: t == current
                          ? palette.text.withValues(alpha: 0.7)
                          : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: _swatch[t],
                      shape: BoxShape.circle,
                      border: Border.all(color: palette.border),
                    ),
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(width: 10),
        Container(width: 1, height: 20, color: palette.border),
        const SizedBox(width: 6),
        IconButton(
          tooltip: 'Configurações',
          onPressed: onSettings,
          icon:
              Icon(Icons.settings_rounded, color: palette.mutedText, size: 20),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Peças pequenas usadas dentro dos cards.

enum PillTone { ok, warn, bad, neutral, accent }

class StatusPill extends StatelessWidget {
  const StatusPill(this.text,
      {super.key, required this.tone, required this.palette});

  final String text;
  final PillTone tone;
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    final c = switch (tone) {
      PillTone.ok => StephaniePalette.ok,
      PillTone.warn => StephaniePalette.warn,
      PillTone.bad => StephaniePalette.bad,
      PillTone.accent => palette.accent,
      PillTone.neutral => palette.mutedText,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text,
        style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Linha "rótulo ........ valor".
class KeyValue extends StatelessWidget {
  const KeyValue(this.label, this.value,
      {super.key, required this.palette, this.trailing});

  final String label;
  final String value;
  final Widget? trailing;
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.mutedText, fontSize: 13)),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.text, fontSize: 13),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

/// Linha com rótulo, valor e barra de porcentagem.
class MetricBar extends StatelessWidget {
  const MetricBar({
    super.key,
    required this.label,
    required this.value,
    required this.fraction,
    required this.palette,
  });

  final String label;
  final String value;

  /// 0..1, ou null quando o dado não está disponível.
  final double? fraction;
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    final f = (fraction ?? 0).clamp(0.0, 1.0);
    final color = f > 0.9
        ? StephaniePalette.bad
        : f > 0.75
            ? StephaniePalette.warn
            : palette.accent;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KeyValue(label, value, palette: palette),
          const SizedBox(height: 3),
          ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: Stack(
              children: [
                Container(
                    height: 4, color: palette.text.withValues(alpha: 0.07)),
                FractionallySizedBox(
                  widthFactor: fraction == null ? 0 : f,
                  child: Container(height: 4, color: color),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Mensagem cinza para quando um card ainda não tem dados.
class EmptyHint extends StatelessWidget {
  const EmptyHint(this.text,
      {super.key, required this.palette, this.action, this.onAction});

  final String text;
  final String? action;
  final VoidCallback? onAction;
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text,
            style: TextStyle(
                color: palette.mutedText, fontSize: 13, height: 1.35)),
        if (action != null) ...[
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: onAction,
            style: OutlinedButton.styleFrom(
              foregroundColor: palette.accent,
              side: BorderSide(color: palette.accent.withValues(alpha: 0.4)),
              visualDensity: VisualDensity.compact,
            ),
            child: Text(action!),
          ),
        ],
      ],
    );
  }
}

String formatBytes(num? bytes) {
  if (bytes == null) return '—';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v >= 100 || i == 0 ? 0 : 1)} ${units[i]}';
}

String formatDuration(Duration? d) {
  if (d == null) return '—';
  if (d.inDays > 0) return '${d.inDays} d ${d.inHours % 24} h';
  if (d.inHours > 0) return '${d.inHours} h ${d.inMinutes % 60} min';
  return '${d.inMinutes} min';
}
