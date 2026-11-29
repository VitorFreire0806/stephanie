import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import 'server_probe.dart';

/// Acompanha todos os servidores salvos. O card e as Configurações usam o
/// mesmo status, e "Reconectar" funciona em qualquer um dos dois.
class ServerMonitor extends ChangeNotifier {
  ServerMonitor(this._servers, {required this.onHostKey});

  /// Lista atual de servidores (lida a cada rodada).
  final List<ServerConfig> Function() _servers;

  /// Grava a impressão digital da chave na primeira conexão SSH.
  final void Function(String id, String fingerprint) onHostKey;

  final _status = <String, ServerStatus>{};
  final _testing = <String>{};
  final _lastCheck = <String, DateTime>{};
  Timer? _timer;

  /// O servidor que está na tela é testado a cada 30 s; os outros, a cada 2 min.
  String? focusId;

  ServerStatus? statusOf(String id) => _status[id];
  bool isTesting(String id) => _testing.contains(id);
  DateTime? lastCheck(String id) => _lastCheck[id];

  int get onlineCount =>
      _servers().where((s) => _status[s.id]?.online == true).length;

  void start() {
    if (_timer != null) return;
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _tick());
  }

  void _tick() {
    final now = DateTime.now();
    for (final s in _servers()) {
      final last = _lastCheck[s.id];
      final every = s.id == focusId
          ? const Duration(seconds: 30)
          : const Duration(minutes: 2);
      if (last == null ||
          now.difference(last) >= every - const Duration(seconds: 2)) {
        check(s);
      }
    }
  }

  /// Testa (ou reconecta) um servidor agora.
  Future<ServerStatus?> check(ServerConfig s) async {
    if (_testing.contains(s.id)) return _status[s.id];
    _testing.add(s.id);
    notifyListeners();
    try {
      final st = await probeServer(s);
      if (st.newHostKey != null) onHostKey(s.id, st.newHostKey!);
      _status[s.id] = st;
      _lastCheck[s.id] = DateTime.now();
      return st;
    } finally {
      _testing.remove(s.id);
      notifyListeners();
    }
  }

  /// Guarda um resultado já obtido (ex.: o teste feito ao salvar).
  void record(String id, ServerStatus st) {
    _status[id] = st;
    _lastCheck[id] = DateTime.now();
    notifyListeners();
  }

  /// Esquece o status de um servidor removido ou editado.
  void forget(String id) {
    _status.remove(id);
    _lastCheck.remove(id);
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
