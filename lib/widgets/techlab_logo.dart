import 'package:material_ui/material_ui.dart';

import '../i18n/i18n.dart';

/// Logo completa da Tech Lab Development, quem desenvolve a Stephanie. Fica no
/// canto superior esquerdo, antes da faixa de memória. No tema claro vai a
/// versão de letra preta; nos escuros, a de letra branca.
class TechLabLogo extends StatelessWidget {
  const TechLabLogo({super.key, required this.brightness, this.height = 30});

  static const darkText = 'assets/branding/techlab-logo-dark-text.png';
  static const lightText = 'assets/branding/techlab-logo-light-text.png';

  /// Brilho do tema em uso (claro ou escuro).
  final Brightness brightness;
  final double height;

  /// Proporção da imagem (694 x 200): a largura fica reservada antes de a
  /// imagem carregar, então a faixa de memória não "pula".
  static const aspect = 694 / 200;

  String get asset => brightness == Brightness.light ? darkText : lightText;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tr('Desenvolvido pela Tech Lab Development'),
        child: Image.asset(
          asset,
          height: height,
          width: height * aspect,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          semanticLabel: 'Tech Lab Development',
        ),
      );
}
