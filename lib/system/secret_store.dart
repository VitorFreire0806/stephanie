import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Guarda chaves de API no settings.json sem deixá-las em texto puro.
///
/// No Windows usa a DPAPI (CryptProtectData): só o mesmo usuário, no mesmo
/// computador, consegue abrir. Em outros sistemas fica só codificado e a tela
/// de configurações avisa isso.
class SecretStore {
  static bool get isProtected => Platform.isWindows;

  static String protect(String plain) {
    if (plain.isEmpty) return '';
    if (Platform.isWindows) {
      try {
        return 'dpapi:${base64Encode(_dpapi(utf8.encode(plain), encrypt: true))}';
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
      if (stored.startsWith('b64:')) {
        return utf8.decode(base64Decode(stored.substring(4)));
      }
    } catch (_) {
      return '';
    }
    return stored; // valor antigo, sem prefixo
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
