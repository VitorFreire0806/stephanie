import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';

import '../app_state.dart';

/// Resultado de um teste de servidor.
class ServerStatus {
  const ServerStatus({
    required this.online,
    this.httpCode,
    this.latencyMs,
    this.metrics,
    this.error,
    this.newHostKey,
    this.hostKeyChanged = false,
  });

  final bool online;
  final int? httpCode;
  final int? latencyMs;

  /// Métricas: {"hostname","os","cpu","mem_used","mem_total","disk_used",
  /// "disk_total","temp","uptime"}. Vêm do SSH ou do agente HTTP.
  final Map<String, dynamic>? metrics;
  final String? error;

  /// Impressão digital vista na primeira conexão SSH (para gravar).
  final String? newHostKey;

  /// A chave do servidor não bate com a gravada: conexão recusada.
  final bool hostKeyChanged;

  double? _num(String k) => (metrics?[k] as num?)?.toDouble();
  double? get cpu => _num('cpu');
  double? get temp => _num('temp');
  String? get os => metrics?['os'] as String?;
  double? get memFraction {
    final u = _num('mem_used'), t = _num('mem_total');
    return (u == null || t == null || t == 0) ? null : u / t;
  }

  double? get diskFraction {
    final u = _num('disk_used'), t = _num('disk_total');
    return (u == null || t == null || t == 0) ? null : u / t;
  }
}

/// Testa um servidor: por SSH (lê as métricas direto do Linux) ou por HTTP.
Future<ServerStatus> probeServer(ServerConfig s) =>
    s.isSsh ? _probeSsh(s) : _probeHttp(s);

// ---------------------------------------------------------------------------
// SSH

/// Comando enviado ao servidor. Só lê arquivos do sistema; não altera nada.
const _metricsScript = r'''
echo "HOST:$(hostname)"
head -n1 /proc/stat; sleep 0.5; head -n1 /proc/stat
grep -E '^(MemTotal|MemAvailable):' /proc/meminfo
echo "DISK:$(df -kP / | tail -n1)"
echo "TEMP:$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null)"
echo "UP:$(cut -d' ' -f1 /proc/uptime)"
echo "OS:$(. /etc/os-release 2>/dev/null; echo "$PRETTY_NAME")"
''';

Future<ServerStatus> _probeSsh(ServerConfig s) async {
  if (s.sshHost.trim().isEmpty) {
    return const ServerStatus(online: false, error: 'sem endereço');
  }
  String? seenKey;
  var keyChanged = false;
  SSHClient? client;
  final sw = Stopwatch()..start();
  try {
    final socket = await SSHSocket.connect(s.sshHost.trim(), s.sshPort,
        timeout: const Duration(seconds: 6));
    client = SSHClient(
      socket,
      username: s.sshUser.trim(),
      identities: _identities(s),
      onPasswordRequest: s.sshPassword.isEmpty ? null : () => s.sshPassword,
      onVerifyHostKey: (type, fingerprint) {
        final fp = '$type ${utf8.decode(fingerprint)}';
        seenKey = fp;
        if (s.hostKey.isEmpty) return true; // primeira vez: confia e grava
        keyChanged = s.hostKey != fp;
        return !keyChanged;
      },
    );
    await client.authenticated.timeout(const Duration(seconds: 10));
    final latency = sw.elapsedMilliseconds;
    final out = utf8.decode(
        await client
            .run(_metricsScript, stderr: false)
            .timeout(const Duration(seconds: 10)),
        allowMalformed: true);
    return ServerStatus(
      online: true,
      latencyMs: latency,
      metrics: parseSshMetrics(out),
      newHostKey: s.hostKey.isEmpty ? seenKey : null,
    );
  } catch (e) {
    if (keyChanged) {
      return const ServerStatus(
        online: false,
        hostKeyChanged: true,
        error: 'chave do servidor mudou',
      );
    }
    return ServerStatus(online: false, error: _sshError(e));
  } finally {
    client?.close();
  }
}

/// Roda um comando no servidor por SSH e devolve (código de saída, saída).
/// Só é chamado depois que a pessoa aprova (ver ferramentas da conversa).
Future<(int, String)> runSshCommand(ServerConfig s, String command,
    {Duration timeout = const Duration(minutes: 2)}) async {
  if (!s.isSsh) throw StateError('Este servidor não usa SSH.');
  if (s.hostKey.isEmpty) {
    throw StateError(
        'Conecte o servidor uma vez antes (para gravar a chave dele).');
  }
  var keyChanged = false;
  SSHClient? client;
  try {
    final socket = await SSHSocket.connect(s.sshHost.trim(), s.sshPort,
        timeout: const Duration(seconds: 6));
    client = SSHClient(
      socket,
      username: s.sshUser.trim(),
      identities: _identities(s),
      onPasswordRequest: s.sshPassword.isEmpty ? null : () => s.sshPassword,
      onVerifyHostKey: (type, fingerprint) {
        keyChanged = s.hostKey != '$type ${utf8.decode(fingerprint)}';
        return !keyChanged;
      },
    );
    await client.authenticated.timeout(const Duration(seconds: 10));
    final r = await client.runWithResult(command).timeout(timeout);
    final out = utf8.decode(r.output, allowMalformed: true);
    return (r.exitCode ?? 0, out);
  } catch (e) {
    if (keyChanged) {
      throw StateError('A chave do servidor mudou: comando NÃO executado.');
    }
    if (e is StateError) rethrow;
    throw StateError('Falha no SSH: ${_sshError(e)}');
  } finally {
    client?.close();
  }
}

String _sshError(Object e) {
  // Conexão recusada: 10061/1225 no Windows, 111 no Linux, 61 no macOS.
  if (e is SocketException &&
      const {10061, 1225, 111, 61}.contains(e.osError?.errorCode)) {
    return 'porta SSH fechada';
  }
  final t = e.toString().toLowerCase();
  if (e is TimeoutException ||
      t.contains('timed out') ||
      t.contains('timeout')) {
    return 'sem resposta';
  }
  if (t.contains('auth')) return 'login recusado';
  if (t.contains('refused') || t.contains('recusad')) {
    return 'porta SSH fechada';
  }
  if (e is SocketException) return 'inacessível';
  return 'erro de SSH';
}

/// Chave informada ou, se vazia, as chaves padrão de ~/.ssh.
List<SSHKeyPair>? _identities(ServerConfig s) {
  final home =
      Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';
  final sep = Platform.pathSeparator;
  final paths = s.sshKeyPath.trim().isNotEmpty
      ? [s.sshKeyPath.trim()]
      : [
          for (final n in ['id_ed25519', 'id_ecdsa', 'id_rsa'])
            '$home$sep.ssh$sep$n'
        ];
  final keys = <SSHKeyPair>[];
  for (final p in paths) {
    try {
      final pem = File(p).readAsStringSync();
      if (SSHKeyPair.isEncryptedPem(pem) && s.sshPassphrase.isEmpty) continue;
      keys.addAll(SSHKeyPair.fromPem(
          pem, s.sshPassphrase.isEmpty ? null : s.sshPassphrase));
    } catch (_) {}
  }
  return keys.isEmpty ? null : keys;
}

/// Lê a saída do comando de métricas.
Map<String, dynamic> parseSshMetrics(String out) {
  final m = <String, dynamic>{};
  final cpuLines = <List<int>>[];
  for (final raw in out.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('HOST:')) {
      m['hostname'] = line.substring(5);
    } else if (line.startsWith('cpu ')) {
      cpuLines.add(line
          .split(RegExp(r'\s+'))
          .skip(1)
          .map((v) => int.tryParse(v) ?? 0)
          .toList());
    } else if (line.startsWith('MemTotal:')) {
      m['mem_total'] = _kb(line);
    } else if (line.startsWith('MemAvailable:')) {
      m['mem_available'] = _kb(line);
    } else if (line.startsWith('DISK:')) {
      final p = line.substring(5).trim().split(RegExp(r'\s+'));
      if (p.length >= 3) {
        m['disk_total'] = (int.tryParse(p[1]) ?? 0) * 1024;
        m['disk_used'] = (int.tryParse(p[2]) ?? 0) * 1024;
      }
    } else if (line.startsWith('TEMP:')) {
      final t = int.tryParse(line.substring(5).trim());
      if (t != null) m['temp'] = t / 1000;
    } else if (line.startsWith('UP:')) {
      m['uptime'] = double.tryParse(line.substring(3).trim())?.round();
    } else if (line.startsWith('OS:')) {
      final os = line.substring(3).trim();
      if (os.isNotEmpty) m['os'] = os;
    }
  }
  if (m['mem_total'] != null && m['mem_available'] != null) {
    m['mem_used'] =
        (m['mem_total'] as int) - (m.remove('mem_available') as int);
  }
  if (cpuLines.length == 2) {
    int idle(List<int> v) => v[3] + (v.length > 4 ? v[4] : 0);
    int total(List<int> v) => v.fold(0, (a, b) => a + b);
    final dt = total(cpuLines[1]) - total(cpuLines[0]);
    final di = idle(cpuLines[1]) - idle(cpuLines[0]);
    if (dt > 0) m['cpu'] = ((dt - di) / dt * 100).clamp(0, 100);
  }
  return m;
}

int? _kb(String line) {
  final v = int.tryParse(RegExp(r'(\d+)').firstMatch(line)?.group(1) ?? '');
  return v == null ? null : v * 1024;
}

// ---------------------------------------------------------------------------
// HTTP

Future<ServerStatus> _probeHttp(ServerConfig s) async {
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
