import 'dart:io';

import 'package:flutter/services.dart';

/// Atalhos de teclado oferecidos para chamar a assistente de qualquer lugar.
class HotkeyChoice {
  const HotkeyChoice(this.id, this.label, this.modifiers, this.key);

  final String id;
  final String label;

  /// MOD_ALT=1, MOD_CONTROL=2, MOD_SHIFT=4, MOD_WIN=8.
  final int modifiers;

  /// Código de tecla virtual do Windows.
  final int key;
}

const kHotkeys = [
  HotkeyChoice('ctrl+space', 'Ctrl + Espaço', 2, 0x20),
  HotkeyChoice('ctrl+alt+s', 'Ctrl + Alt + S', 3, 0x53),
  HotkeyChoice('ctrl+shift+space', 'Ctrl + Shift + Espaço', 6, 0x20),
  HotkeyChoice('win+shift+a', 'Win + Shift + A', 12, 0x41),
  HotkeyChoice('none', 'Sem atalho', 0, 0),
];

/// 'win+shift+s' era o nome antigo do Win + Shift + A (a tecla sempre foi A).
HotkeyChoice hotkeyById(String id) => kHotkeys.firstWhere(
    (h) => h.id == (id == 'win+shift+s' ? 'win+shift+a' : id),
    orElse: () => kHotkeys.first);

/// Ponte com o programa nativo do Windows (windows/runner/flutter_window.cpp):
/// ícone na bandeja, atalho global, esconder e mostrar a janela.
class DesktopShell {
  DesktopShell._();

  static const _channel = MethodChannel('stephanie/desktop');
  static bool get supported => Platform.isWindows;

  static void Function()? onHotkey;
  static void Function(String item)? onTrayItem;
  static void Function()? onHidden;

  /// Ditado: segurou a tecla (com a janela da frente), soltou, ou era um atalho.
  static void Function(String target)? onDictationDown;
  static void Function()? onDictationUp;
  static void Function()? onDictationCancel;

  /// O que a pessoa fez num widget da área de trabalho (JSON).
  static void Function(String json)? onWidgetAction;

  /// Arquivos soltos na janela (caminhos completos).
  static void Function(List<String> paths)? onFilesDropped;

  static void listen() {
    if (!supported) return;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'hotkey':
          onHotkey?.call();
        case 'tray':
          onTrayItem?.call('${call.arguments}');
        case 'hidden':
          onHidden?.call();
        case 'dictationDown':
          onDictationDown?.call('${call.arguments}');
        case 'dictationUp':
          onDictationUp?.call();
        case 'dictationCancel':
          onDictationCancel?.call();
        case 'widgetAction':
          onWidgetAction?.call('${call.arguments}');
        case 'filesDropped':
          final paths = '${call.arguments}'.split('\n').where((p) => p.trim().isNotEmpty).toList();
          if (paths.isNotEmpty) onFilesDropped?.call(paths);
      }
      return null;
    });
  }

  static Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (_) {
      // Sem o programa nativo (testes, outras plataformas): segue sem.
      return null;
    }
  }

  /// [labels]: Abrir, Ouvir agora, Resumo do dia e Sair, no idioma do app.
  static Future<bool> setupTray(String tooltip, {List<String>? labels}) async =>
      await _call<bool>('setupTray', {'tooltip': tooltip, if (labels != null) 'labels': labels}) ?? false;

  /// Aviso no canto da tela (notificação do Windows). Precisa do ícone na
  /// bandeja; devolve false sem ele.
  static Future<bool> toast(String title, String body) async =>
      await _call<bool>('toast', {'title': title, 'body': body}) ?? false;

  /// Modo mini: janelinha no canto, sempre por cima das outras.
  static Future<void> setMini(bool on) => _call('setMini', {'on': on});

  /// Modo notch (beta): uma janela transparente e fixa no topo da tela, sempre
  /// por cima, onde a ilha é desenhada.
  static Future<void> setNotch(bool on, {bool expanded = false}) =>
      _call('setNotch', {'on': on, 'expanded': expanded});

  /// Onde está a ilha dentro da janela (pixels lógicos): fora desse retângulo
  /// a janela não pega o mouse e os cliques vão para os programas de baixo.
  static Future<void> setIslandShape(Rect r, double radius) => _call('setIslandShape',
      {'x': r.left, 'y': r.top, 'w': r.width, 'h': r.height, 'radius': radius});

  static Future<void> removeTray() => _call('removeTray');

  static Future<void> setCloseToTray(bool enabled) =>
      _call('setCloseToTray', {'enabled': enabled});

  /// Devolve false se outro programa já usa esse atalho.
  static Future<bool> registerHotkey(HotkeyChoice h) async =>
      await _call<bool>(
          'registerHotkey', {'modifiers': h.modifiers, 'key': h.key}) ??
      false;

  /// Tecla que se segura para ditar (0 desliga). Devolve false se outro
  /// programa já usa essa tecla.
  static Future<bool> setDictationKey(int key, {bool swallow = false}) async =>
      await _call<bool>('setDictationKey', {'key': key, 'swallow': swallow}) ?? false;

  /// Escreve onde está o cursor, se a janela da frente ainda for [target].
  /// Devolve 'typed', 'copied' (a janela mudou) ou 'failed'.
  static Future<String> typeText(String text, String target) async {
    for (var i = 0; i < 60; i++) {
      final r = await _call<String>('typeText', {'text': text, 'target': target}) ?? 'failed';
      if (r != 'busy') return r;
      // Ctrl, Alt ou Shift ainda apertado: espera soltar.
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return 'failed';
  }

  /// Widgets na área de trabalho: abre ou fecha a janela deles.
  static Future<bool> setWidgets(bool on) async => await _call<bool>('setWidgets', {'on': on}) ?? false;

  /// Os dados que os widgets mostram.
  static Future<void> sendWidgets(String json) => _call('widgetsState', {'json': json});

  static Future<void> show() => _call('show');
  static Future<void> hide() => _call('hide');
  static Future<bool> isVisible() async => await _call<bool>('isVisible') ?? true;

  /// O mesmo que o X da janela: esconde na bandeja, se a pessoa deixou assim
  /// nas configurações, ou fecha o programa.
  static Future<void> close() => _call('close');
  static Future<void> quit() => _call('quit');

  /// Print de todos os monitores, em JPEG (null fora do app do Windows).
  static Future<Uint8List?> captureScreen({int maxWidth = 1600}) =>
      _call<Uint8List>('captureScreen', {'maxWidth': maxWidth});
}

/// Abrir junto com o Windows (chave Run do usuário, sem precisar de administrador).
class Autostart {
  static const _key = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const _name = 'Stephanie';

  static Future<bool> isEnabled() async {
    if (!Platform.isWindows) return false;
    final r = await Process.run('reg', ['query', _key, '/v', _name]);
    return r.exitCode == 0 &&
        (r.stdout as String).toLowerCase().contains(
            Platform.resolvedExecutable.toLowerCase());
  }

  static Future<bool> set(bool enabled) async {
    if (!Platform.isWindows) return false;
    final r = enabled
        ? await Process.run('reg', [
            'add',
            _key,
            '/v',
            _name,
            '/t',
            'REG_SZ',
            '/d',
            '"${Platform.resolvedExecutable}" --hidden',
            '/f'
          ])
        : await Process.run('reg', ['delete', _key, '/v', _name, '/f']);
    return r.exitCode == 0 || !enabled;
  }
}
