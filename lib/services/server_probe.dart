import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../app_state.dart';

/// Resultado de um teste de servidor.
class ServerStatus {
  const ServerStatus({
    required this.online,
    this.httpCode,
    this.latencyMs,
    this.metrics,
    this.error,
  });

  final bool online;
  final int? httpCode;
  final int? latencyMs;

  /// Métricas no formato do agente da Stephanie (agent/stephanie_agent.py):
  /// {"hostname","cpu","mem_used","mem_total","disk_used","disk_total","temp","uptime"}
  final Map<String, dynamic>? metrics;
  final String? error;

  double? _num(String k) => (metrics?[k] as num?)?.toDouble();
  double? get cpu => _num('cpu');
  double? get temp => _num('temp');
  double? get memFraction {
    final u = _num('mem_used'), t = _num('mem_total');
    return (u == null || t == null || t == 0) ? null : u / t;
  }

  double? get diskFraction {
    final u = _num('disk_used'), t = _num('disk_total');
    return (u == null || t == null || t == 0) ? null : u / t;
  }
}

/// Testa qualquer servidor por HTTP: funciona com o Raspberry da Tech Lab ou
/// com o servidor pessoal de qualquer usuário.
Future<ServerStatus> probeServer(ServerConfig s) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..userAgent = 'Stephanie/$kAppVersion';
  try {
    bool online = false;
    int? code, latency;
    String? error;
    final sw = Stopwatch()..start();
    try {
      final req = await client.getUrl(Uri.parse(s.url));
      req.followRedirects = true;
      final resp = await req.close().timeout(const Duration(seconds: 8));
      await resp.drain<void>();
      latency = sw.elapsedMilliseconds;
      code = resp.statusCode;
      online = code < 500;
    } catch (e) {
      error = e is TimeoutException ? 'sem resposta' : 'inacessível';
    }

    Map<String, dynamic>? metrics;
    if (s.metricsUrl.trim().isNotEmpty) {
      try {
        final req = await client.getUrl(Uri.parse(s.metricsUrl.trim()));
        if (s.token.isNotEmpty) {
          req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${s.token}');
        }
        final resp = await req.close().timeout(const Duration(seconds: 8));
        final body = await resp.transform(utf8.decoder).join();
        if (resp.statusCode == 200) {
          metrics = jsonDecode(body) as Map<String, dynamic>;
          online = true;
        }
      } catch (_) {}
    }

    return ServerStatus(
      online: online,
      httpCode: code,
      latencyMs: latency,
      metrics: metrics,
      error: error,
    );
  } finally {
    client.close(force: true);
  }
}
