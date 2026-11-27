import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../app_state.dart';

class HttpResult {
  const HttpResult(this.status, this.bytes, this.contentType);

  final int status;
  final Uint8List bytes;
  final String contentType;

  bool get ok => status >= 200 && status < 300;
  String get text => utf8.decode(bytes, allowMalformed: true);
  dynamic get json => jsonDecode(text);

  /// Mensagem de erro curta, lida do JSON de erro quando houver.
  String get errorMessage {
    try {
      final j = json;
      if (j is Map) {
        final e = j['error'];
        if (e is Map && e['message'] is String) return e['message'] as String;
        if (e is String) return e;
        if (j['message'] is String) return j['message'] as String;
        if (j['detail'] is String) return j['detail'] as String;
      }
    } catch (_) {}
    final t = text.trim();
    return t.isEmpty
        ? 'HTTP $status'
        : 'HTTP $status: ${t.length > 160 ? '${t.substring(0, 160)}…' : t}';
  }
}

/// Requisição HTTP simples, sem pacotes externos.
Future<HttpResult> httpRequest(
  String method,
  String url, {
  Map<String, String> headers = const {},
  Object? jsonBody,
  String? rawBody,
  List<int>? bytesBody,
  Duration timeout = const Duration(seconds: 60),
  Duration connectTimeout = const Duration(seconds: 10),
}) async {
  final client = HttpClient()
    ..connectionTimeout = connectTimeout
    ..userAgent = 'Stephanie/$kAppVersion';
  try {
    final req = await client.openUrl(method, Uri.parse(url));
    headers.forEach(req.headers.set);
    if (jsonBody != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(jsonBody)));
    } else if (rawBody != null) {
      req.add(utf8.encode(rawBody));
    } else if (bytesBody != null) {
      req.contentLength = bytesBody.length;
      req.add(bytesBody);
    }
    final resp = await req.close().timeout(timeout);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in resp.timeout(timeout)) {
      builder.add(chunk);
    }
    return HttpResult(resp.statusCode, builder.takeBytes(),
        resp.headers.contentType?.mimeType ?? '');
  } on TimeoutException {
    throw const HttpFailure('O serviço demorou demais para responder.');
  } on SocketException {
    throw const HttpFailure(
        'Não foi possível conectar. Confira o endereço e a internet.');
  } on HandshakeException {
    throw const HttpFailure('Falha na conexão segura (HTTPS).');
  } finally {
    client.close(force: true);
  }
}

class HttpFailure implements Exception {
  const HttpFailure(this.message);

  final String message;

  @override
  String toString() => message;
}
