import 'package:material_ui/material_ui.dart';

/// Os temas da Stephanie. O personalizado usa a cor que a pessoa escolher
/// (rosa por padrão).
enum StephanieTheme { claro, limao, vermelho, azul, personalizado }

/// Cores da interface e da rede de partículas para cada tema.
class StephaniePalette {
  const StephaniePalette({
    required this.brightness,
    required this.background,
    required this.surface,
    required this.border,
    required this.text,
    required this.mutedText,
    required this.accent,
    required this.networkBackground,
    required this.point,
    required this.line,
    this.lineHalo,
    this.glow,
  });

  final Brightness brightness;
  final Color background;
  final Color surface;
  final Color border;
  final Color text;
  final Color mutedText;
  final Color accent;

  /// Cores da rede.
  final Color networkBackground;
  final Color point;
  final Color line;

  /// Contorno das linhas (tema claro: linhas brancas com contraste cinza-azulado).
  final Color? lineHalo;

  /// Brilho radial atrás da rede (só nos temas escuros).
  final Color? glow;

  static const _quasePreto = Color(0xFF07080A);
  static const _limao = Color(0xFFC5FF3D);
  static const _vermelho = Color(0xFFFF1E24);
  static const _azulRoyal = Color(0xFF2F6BFF);

  /// Cores de estado, iguais em todos os temas.
  static const ok = Color(0xFF4ADE80);
  static const warn = Color(0xFFFFB547);
  static const bad = Color(0xFFFF5A5F);

  static StephaniePalette of(StephanieTheme theme,
          {Color custom = const Color(0xFFFF4FA3)}) =>
      switch (theme) {
        // Igual aos escuros, com a cor escolhida nos destaques e na rede.
        StephanieTheme.personalizado => StephaniePalette(
            brightness: Brightness.dark,
            background: const Color(0xFF0B0C0F),
            surface: const Color(0xFF121419),
            border: const Color(0x14FFFFFF),
            text: const Color(0xFFF2F4F0),
            mutedText: const Color(0xFF7D828C),
            accent: custom,
            networkBackground: _quasePreto,
            point: custom,
            line: custom,
            glow: custom,
          ),
        StephanieTheme.claro => const StephaniePalette(
            brightness: Brightness.light,
            background: Color(0xFFF2F4F7),
            surface: Color(0xFFFFFFFF),
            border: Color(0x1A1E2A3A),
            text: Color(0xFF141A22),
            mutedText: Color(0xFF6B7788),
            accent: Color(0xFF5E7491),
            networkBackground: Color(0xFFFFFFFF),
            point: Color(0xFF7E93AE),
            line: Color(0xFFFFFFFF),
            lineHalo: Color(0xFF8DA0BA),
          ),
        StephanieTheme.limao => const StephaniePalette(
            brightness: Brightness.dark,
            background: Color(0xFF0B0C0F),
            surface: Color(0xFF121419),
            border: Color(0x14FFFFFF),
            text: Color(0xFFF2F4F0),
            mutedText: Color(0xFF7D828C),
            accent: _limao,
            networkBackground: _quasePreto,
            point: _limao,
            line: _limao,
            glow: _limao,
          ),
        StephanieTheme.vermelho => const StephaniePalette(
            brightness: Brightness.dark,
            background: Color(0xFF0B0C0F),
            surface: Color(0xFF121419),
            border: Color(0x14FFFFFF),
            text: Color(0xFFF4F0F0),
            mutedText: Color(0xFF85797A),
            accent: _vermelho,
            networkBackground: _quasePreto,
            point: _vermelho,
            line: _vermelho,
            glow: _vermelho,
          ),
        // Mesmo fundo preto dos temas escuros; só os destaques ficam em azul royal.
        StephanieTheme.azul => const StephaniePalette(
            brightness: Brightness.dark,
            background: Color(0xFF0B0C0F),
            surface: Color(0xFF121419),
            border: Color(0x14FFFFFF),
            text: Color(0xFFF2F4F0),
            mutedText: Color(0xFF7D828C),
            accent: _azulRoyal,
            networkBackground: _quasePreto,
            point: _azulRoyal,
            line: _azulRoyal,
            glow: _azulRoyal,
          ),
      };

  ThemeData toThemeData() => ThemeData(
        useMaterial3: true,
        brightness: brightness,
        scaffoldBackgroundColor: background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
          surface: surface,
        ),
        textSelectionTheme: TextSelectionThemeData(
          cursorColor: accent,
          selectionColor: accent.withValues(alpha: 0.3),
        ),
      );
}
