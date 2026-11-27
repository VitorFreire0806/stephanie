import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

//// Guarda chaves de API e senhas no settings.json sem deixá-las em texto puro.
///
/// - Windows: DPAPI (CryptProtectData). Só o mesmo usuário, no mesmo
///   computador, consegue abrir.
/// - Linux: chaveiro do sistema (GNOME Keyring / KWallet) pelo `secret-tool`.
///   O arquivo guarda só uma referência.
/// - Sem nenhum dos dois: fica só codificado, e a tela de configurações avisa.
class SecretStore {
  static bool get isProtected => Platform.isWindows || _hasSecretTool;

  static bool? _secretTool;
  static bool get _hasSecretTool {
    if (!Platform.isLinux) return false;
    return _secretTool ??= (() {
      try {
        return Process.runSync('which', ['secret-tool']).exitCode == 0;
      } catch (_) {
        return false;
      }
    })();
  }

  /// Evita gravar a mesma senha no chaveiro a cada salvamento.
  static final _keyringCache = <String, String>{};

  static String protect(String plain) {
    if (plain.isEmpty) return '';
    if (Platform.isWindows) {
      try {
        return 'dpapi:${base64Encode(_dpapi(utf8.encode(plain), encrypt: true))}';
      } catch (_) {}
    }
    if (_hasSecretTool) {
      final cached = _keyringCache[plain];
      if (cached != null) return cached;
      final id = _fingerprint(plain);
      try {
        // A senha vai por variável de ambiente para o pipe, nunca na linha de comando.
        final r = Process.runSync('sh', [
          '-c',
          'printf %s "\$STEPHANIE_SECRET" | secret-tool store --label="Stephanie" app stephanie id "\$STEPHANIE_ID"',
        ], environment: {
          'STEPHANIE_SECRET': plain,
          'STEPHANIE_ID': id
        });
        if (r.exitCode == 0) return _keyringCache[plain] = 'keyring:$id';
      } catch (_) {}
    }
    return 'b64:${base64Encode(utf8.encode(plain))}';
  }

  static String reveal(String stored) {
    if (stored.isEmpty) return '';
    try {
      if (stored.startsWith('dpapi:') && Platform.isWindows) {
        return utf8
            .decode(_dpapi(base64Decode(stored.substring(6)), encrypt: false));
      }
      if (stored.startsWith('keyring:')) {
        final r = Process.runSync('secret-tool',
            ['lookup', 'app', 'stephanie', 'id', stored.substring(8)]);
        if (r.exitCode != 0) return '';
        final plain = r.stdout as String;
        _keyringCache[plain] = stored;
        return plain;
      }
      if (stored.startsWith('b64:')) {
        return utf8.decode(base64Decode(stored.substring(4)));
      }
    } catch (_) {
      return '';
    }
    return stored; // valor antigo, sem prefixo
  }

  /// Identificador estável do segredo no chaveiro (FNV-1a de 64 bits).
  static String _fingerprint(String s) {
    var h = 0xcbf29ce484222325;
    for (final b in utf8.encode(s)) {
      h ^= b;
      h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return h.toUnsigned(64).toRadixString(16);
  }
}

final class _DataBlob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

typedef _CryptC = Int32 Function(
    Pointer<_DataBlob>,
    Pointer<Utf16>,
    Pointer<_DataBlob>,
    Pointer<Void>,
    Pointer<Void>,
    Uint32,
    Pointer<_DataBlob>);
typedef _CryptD = int Function(Pointer<_DataBlob>, Pointer<Utf16>,
    Pointer<_DataBlob>, Pointer<Void>, Pointer<Void>, int, Pointer<_DataBlob>);
typedef _UnprotectC = Int32 Function(
    Pointer<_DataBlob>,
    Pointer<Pointer<Utf16>>,
    Pointer<_DataBlob>,
    Pointer<Void>,
    Pointer<Void>,
    Uint32,
    Pointer<_DataBlob>);
typedef _UnprotectD = int Function(Pointer<_DataBlob>, Pointer<Pointer<Utf16>>,
    Pointer<_DataBlob>, Pointer<Void>, Pointer<Void>, int, Pointer<_DataBlob>);

Uint8List _dpapi(List<int> input, {required bool encrypt}) {
  final crypt32 = DynamicLibrary.open('crypt32.dll');
  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final localFree = kernel32.lookupFunction<
      Pointer<Void> Function(Pointer<Void>),
      Pointer<Void> Function(Pointer<Void>)>('LocalFree');
  const uiForbidden = 0x1; // CRYPTPROTECT_UI_FORBIDDEN

  return using((arena) {
    final data = arena<Uint8>(input.length);
    data.asTypedList(input.length).setAll(0, input);
    final inBlob = arena<_DataBlob>()
      ..ref.cbData = input.length
      ..ref.pbData = data;
    final outBlob = arena<_DataBlob>();

    final int ok;
    if (encrypt) {
      final fn = crypt32.lookupFunction<_CryptC, _CryptD>('CryptProtectData');
      ok = fn(inBlob, 'Stephanie'.toNativeUtf16(allocator: arena), nullptr,
          nullptr, nullptr, uiForbidden, outBlob);
    } else {
      final fn = crypt32
          .lookupFunction<_UnprotectC, _UnprotectD>('CryptUnprotectData');
      ok = fn(inBlob, nullptr, nullptr, nullptr, nullptr, uiForbidden, outBlob);
    }
    if (ok == 0) throw StateError('DPAPI falhou');
    final result =
        Uint8List.fromList(outBlob.ref.pbData.asTypedList(outBlob.ref.cbData));
    localFree(outBlob.ref.pbData.cast());
    return result;
  });
}
