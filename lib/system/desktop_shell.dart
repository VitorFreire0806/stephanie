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
  HotkeyChoice('win+shift+s', 'Win + Shift + A', 12, 0x41),
  HotkeyChoice('none', 'Sem atalho', 0, 0),
];

HotkeyChoice hotkeyById(String id) =>
    kHotkeys.firstWhere((h) => h.id == id, orElse: () => kHotkeys.first);

/// Ponte com o programa nativo do Windows (windows/runner/flutter_window.cpp):
/// ícone na bandeja, atalho global, esconder e mostrar a janela.
class DesktopShell {
  DesktopShell._();

  static const _channel = MethodChannel('stephanie/desktop');
  static bool get supported => Platform.isWindows;

  static void Function()? onHotkey;
  static void Function(String item)? onTrayItem;
  static void Function()? onHidden;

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

  static Future<bool> setupTray(String tooltip) async =>
      await _call<bool>('setupTray', {'tooltip': tooltip}) ?? false;

  static Future<void> removeTray() => _call('removeTray');

  static Future<void> setCloseToTray(bool enabled) =>
      _call('setCloseToTray', {'enabled': enabled});

  /// Devolve false se outro programa já usa esse atalho.
  static Future<bool> registerHotkey(HotkeyChoice h) async =>
      await _call<bool>(
          'registerHotkey', {'modifiers': h.modifiers, 'key': h.key}) ??
      false;

  static Future<void> show() => _call('show');
  static Future<void> hide() => _call('hide');
  static Future<bool> isVisible() async => await _call<bool>('isVisible') ?? true;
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
