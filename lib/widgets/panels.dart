import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Coluna com três cards vazios (lados esquerdo e direito).
class CardColumn extends StatelessWidget {
  const CardColumn({super.key, required this.palette, this.count = 3});

  final StephaniePalette palette;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(height: 16),
          Expanded(child: EmptyCard(palette: palette)),
        ],
      ],
    );
  }
}

class EmptyCard extends StatelessWidget {
  const EmptyCard({super.key, required this.palette});

  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.border),
      ),
      child: const SizedBox.expand(),
    );
  }
}

/// Caixa de texto para os comandos futuros. Por enquanto não envia nada.
class PromptBar extends StatelessWidget {
  const PromptBar({super.key, required this.palette});

  final StephaniePalette palette;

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
                hintText: 'Fale com a Stephanie…',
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

/// Três bolinhas para trocar entre claro, limão e vermelho.
class ThemePicker extends StatelessWidget {
  const ThemePicker({
    super.key,
    required this.current,
    required this.palette,
    required this.onChanged,
  });

  final StephanieTheme current;
  final StephaniePalette palette;
  final ValueChanged<StephanieTheme> onChanged;

  static const _swatch = {
    StephanieTheme.claro: Color(0xFFFFFFFF),
    StephanieTheme.limao: Color(0xFFC5FF3D),
    StephanieTheme.vermelho: Color(0xFFFF1E24),
  };

  static const _label = {
    StephanieTheme.claro: 'Tema claro',
    StephanieTheme.limao: 'Tema escuro limão',
    StephanieTheme.vermelho: 'Tema escuro vermelho',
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
            label: _label[t],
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
      ],
    );
  }
}
