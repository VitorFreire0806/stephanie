import 'package:material_ui/material_ui.dart';

import '../i18n/i18n.dart';

/// Selo da Tech Lab Development, quem desenvolve a Stephanie. Fica no canto
/// superior esquerdo, antes da faixa de memória.
class TechLabLogo extends StatelessWidget {
  const TechLabLogo({super.key, this.size = 36, this.border});

  static const asset = 'assets/branding/techlab-tl-512.png';

  final double size;

  /// Contorno fino, para o selo escuro não "sumir" nos temas escuros.
  final Color? border;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tr('Desenvolvido pela Tech Lab Development'),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: border == null ? null : Border.all(color: border!),
          ),
          child: ClipOval(
            child: Image.asset(
              asset,
              width: size,
              height: size,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              semanticLabel: 'Tech Lab Development',
            ),
          ),
        ),
      );
}
