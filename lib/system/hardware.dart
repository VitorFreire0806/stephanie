import 'dart:io';

import 'system_monitor.dart';

/// O que este computador tem para rodar IA local.
class HardwareProfile {
  const HardwareProfile({required this.ramGb, required this.cores, this.gpu, this.vramGb});

  final double ramGb;
  final int cores;
  final String? gpu;

  /// Memória da placa de vídeo NVIDIA (null se não houver).
  final double? vramGb;

  String get summary => [
        '${ramGb.round()} GB de memória',
        '$cores núcleos',
        if (gpu != null) '$gpu${vramGb == null ? '' : ' (${vramGb!.round()} GB)'}',
      ].join(' · ');
}

/// Sugestão de modelo local para a assistente (o "coordenador" leve).
class LocalModelAdvice {
  const LocalModelAdvice(this.model, this.sizeLabel, this.reason);

  /// Nome no Ollama (null = melhor usar um modelo na nuvem).
  final String? model;
  final String sizeLabel;
  final String reason;
}

Future<HardwareProfile> detectHardware() async {
  double ram = 0;
  try {
    final s = await SystemMonitor().sample();
    ram = (s.memTotal ?? 0) / (1024 * 1024 * 1024);
  } catch (_) {}
  String? gpu;
  double? vram;
  try {
    final r = await Process.run(
        'nvidia-smi', ['--query-gpu=name,memory.total', '--format=csv,noheader,nounits']);
    final line = (r.stdout as String).trim().split('\n').first;
    if (r.exitCode == 0 && line.contains(',')) {
      final parts = line.split(',');
      gpu = parts[0].trim();
      vram = (double.tryParse(parts[1].trim()) ?? 0) / 1024;
    }
  } catch (_) {}
  return HardwareProfile(ramGb: ram, cores: Platform.numberOfProcessors, gpu: gpu, vramGb: vram);
}

/// Modelo local leve para a assistente conversar e delegar, conforme a máquina.
/// Todos aceitam ferramentas no Ollama (precisam, para delegar).
LocalModelAdvice adviseLocalModel(HardwareProfile h) {
  final vram = h.vramGb ?? 0;
  if (h.ramGb > 0 && h.ramGb < 6) {
    return const LocalModelAdvice(null, '',
        'Pouca memória para IA local: use um modelo na nuvem (Claude, GPT, Gemini) para a assistente.');
  }
  if (h.ramGb >= 32 || vram >= 10) {
    return const LocalModelAdvice('qwen3:8b', '5,2 GB',
        'Computador forte: um modelo de 8B conversa bem em português e ainda deixa folga.');
  }
  if (h.ramGb >= 12) {
    return const LocalModelAdvice('llama3.2:3b', '2 GB',
        'Rápido o bastante para conversar e delegar; o trabalho pesado vai para o modelo forte.');
  }
  return const LocalModelAdvice('llama3.2:1b', '1,3 GB',
      'Leve para esta máquina; use-o só para conversar e delegar.');
}
