import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'hex_color_picker.dart';
import 'package:stephanie/i18n/i18n.dart';

/// Caixa de texto da conversa. Enter envia; Shift+Enter quebra a linha.
class PromptBar extends StatefulWidget {
  const PromptBar({
    super.key,
    required this.palette,
    required this.assistantName,
    required this.onSend,
    required this.thinking,
    this.hasModel = true,
    this.micOn = false,
    this.onMic,
    this.micLevel,
    this.micStatus,
    this.conversationOn = false,
    this.onConversation,
    this.attachments = const [],
    this.onRemoveAttachment,
    this.onAttach,
  });

  /// Arquivos que vão junto com a próxima mensagem (nomes).
  final List<String> attachments;
  final ValueChanged<int>? onRemoveAttachment;

  /// Clipe: escolher arquivos para anexar.
  final VoidCallback? onAttach;

  final StephaniePalette palette;
  final String assistantName;
  final ValueChanged<String> onSend;

  /// true enquanto a assistente está pensando: o envio fica bloqueado.
  final ValueListenable<bool> thinking;
  final bool hasModel;

  /// Microfone ligado (ouvindo).
  final bool micOn;
  final VoidCallback? onMic;
  final ValueListenable<double>? micLevel;
  final ValueListenable<String?>? micStatus;

  /// Modo conversa: ela responde falando.
  final bool conversationOn;
  final VoidCallback? onConversation;

  @override
  State<PromptBar> createState() => _PromptBarState();
}

class _PromptBarState extends State<PromptBar> {
  final _text = TextEditingController();
  late final _focus = FocusNode(onKeyEvent: _onKey);

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final enter = e.logicalKey == LogicalKeyboardKey.enter ||
        e.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (e is KeyDownEvent &&
        enter &&
        !HardwareKeyboard.instance.isShiftPressed) {
      _send();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _send() {
    var t = _text.text.trim();
    if (t.isEmpty && widget.attachments.isNotEmpty) t = tr('Veja o que tem neste arquivo.');
    if (t.isEmpty || widget.thinking.value) return;
    widget.onSend(t);
    _text.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: EdgeInsets.only(left: widget.onAttach == null ? 22 : 8, right: 8),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: palette.border),
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge(
            [widget.thinking, if (widget.micStatus != null) widget.micStatus!]),
        builder: (context, _) {
          final thinking = widget.thinking.value;
          final micStatus = widget.micOn ? widget.micStatus?.value : null;
          final row = Row(
            children: [
              if (widget.onAttach != null)
                IconButton(
                  tooltip: tr('Anexar arquivos (ou arraste para a janela)'),
                  onPressed: widget.onAttach,
                  icon: Icon(Icons.attach_file_rounded, size: 20, color: palette.mutedText),
                ),
              Expanded(
                child: TextField(
                  controller: _text,
                  focusNode: _focus,
                  minLines: 1,
                  maxLines: 5,
                  keyboardType: TextInputType.multiline,
                  style: TextStyle(color: palette.text, fontSize: 15),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: !widget.hasModel
                        ? tr('Conecte um modelo em Configurações > Modelos de IA')
                        : thinking
                            ? tr('{0} está pensando…', [widget.assistantName])
                            : micStatus ??
                                (widget.micOn
                                    ? tr('Pode falar')
                                    : tr('Fale com a {0}…', [widget.assistantName])),
                    hintStyle: TextStyle(color: palette.mutedText),
                  ),
                ),
              ),
              if (widget.onMic != null)
                _MicButton(
                  on: widget.micOn,
                  level: widget.micLevel,
                  palette: palette,
                  onPressed: widget.onMic!,
                ),
              if (widget.onConversation != null)
                _BarToggle(
                  icon: widget.conversationOn
                      ? Icons.record_voice_over_rounded
                      : Icons.voice_over_off_rounded,
                  tooltip: widget.conversationOn
                      ? tr('Conversa por voz ligada: ela responde falando')
                      : tr('Ligar conversa por voz'),
                  on: widget.conversationOn,
                  palette: palette,
                  onPressed: widget.onConversation!,
                ),
              const SizedBox(width: 4),
              if (thinking)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: palette.accent),
                  ),
                )
              else
                IconButton(
                  tooltip: tr('Enviar'),
                  onPressed: _text.text.trim().isEmpty && widget.attachments.isEmpty ? null : _send,
                  icon: const Icon(Icons.arrow_upward_rounded),
                  color: palette.accent,
                  disabledColor: palette.mutedText.withValues(alpha: 0.6),
                ),
            ],
          );
          if (widget.attachments.isEmpty) return row;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 10, right: 8),
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (var i = 0; i < widget.attachments.length; i++)
                    InputChip(
                      avatar: Icon(Icons.insert_drive_file_outlined, size: 16, color: palette.accent),
                      label: Text(widget.attachments[i],
                          style: TextStyle(color: palette.text, fontSize: 12)),
                      backgroundColor: palette.accent.withValues(alpha: 0.10),
                      side: BorderSide(color: palette.accent.withValues(alpha: 0.35)),
                      deleteIconColor: palette.mutedText,
                      onDeleted: widget.onRemoveAttachment == null
                          ? null
                          : () => widget.onRemoveAttachment!(i),
                    ),
                ]),
              ),
              row,
            ],
          );
        },
      ),
    );
  }
}

/// Botão do microfone: pulsa com o volume da voz enquanto está ligado.
class _MicButton extends StatelessWidget {
  const _MicButton({
    required this.on,
    required this.level,
    required this.palette,
    required this.onPressed,
  });

  final bool on;
  final ValueListenable<double>? level;
  final StephaniePalette palette;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return ValueListenableBuilder<double>(
      valueListenable: level ?? ValueNotifier(0),
      builder: (context, v, child) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: on && v > 0.04
              ? [
                  BoxShadow(
                      color: p.accent.withValues(alpha: 0.45 * v + 0.1),
                      blurRadius: 6 + 18 * v)
                ]
              : null,
        ),
        child: child,
      ),
      child: _BarToggle(
        icon: on ? Icons.mic_rounded : Icons.mic_off_rounded,
        tooltip:
            on ? tr('Desligar microfone') : tr('Ligar microfone para falar com ela'),
        on: on,
        palette: p,
        onPressed: onPressed,
      ),
    );
  }
}

/// Botão redondo que fica destacado quando ligado.
class _BarToggle extends StatelessWidget {
  const _BarToggle({
    required this.icon,
    required this.tooltip,
    required this.on,
    required this.palette,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final bool on;
  final StephaniePalette palette;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        toggled: on,
        label: tooltip,
        child: Material(
          color: on ? p.accent.withValues(alpha: 0.18) : Colors.transparent,
          shape: CircleBorder(
            side: BorderSide(
                color:
                    on ? p.accent.withValues(alpha: 0.55) : Colors.transparent),
          ),
          child: InkWell(
            customBorder: CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 38,
              height: 38,
              child: Icon(icon, size: 20, color: on ? p.accent : p.mutedText),
            ),
          ),
        ),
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
    this.customColor = kDefaultCustomColor,
    this.onCustomColor,
  });

  /// Cor do tema personalizável e o que fazer quando a pessoa escolhe outra.
  final Color customColor;
  final ValueChanged<Color>? onCustomColor;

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

  // Getter: o rótulo acompanha o idioma escolhido.
  static Map<StephanieTheme, String> get label => {
    StephanieTheme.personalizado: tr('Tema personalizável (clique de novo para escolher a cor)'),
    StephanieTheme.claro: tr('Tema claro'),
    StephanieTheme.limao: tr('Tema escuro limão'),
    StephanieTheme.vermelho: tr('Tema escuro vermelho'),
    StephanieTheme.azul: tr('Tema azul royal'),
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
              onTap: () async {
                if (t == StephanieTheme.personalizado &&
                    current == StephanieTheme.personalizado &&
                    onCustomColor != null) {
                  final c = await showHexColorPicker(context, customColor,
                      surface: palette.surface, text: palette.text);
                  if (c != null) onCustomColor!(c);
                  return;
                }
                onChanged(t);
              },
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
                  child: t == StephanieTheme.personalizado
                      ? RainbowDot(center: customColor)
                      : Container(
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
          tooltip: tr('Configurações'),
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
          // Sem valor (só o selo), o rótulo pode usar todo o espaço.
          if (value.isNotEmpty)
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
  if (d.inHours > 0) return tr('{0} h {1} min', [d.inHours, d.inMinutes % 60]);
  return '${d.inMinutes} min';
}
