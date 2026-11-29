import 'dart:convert';
import 'dart:io';

import '../app_state.dart';
import '../system/desktop_shell.dart';

/// Histórico mostrado em Configurações > Versão.
const kChangelog = <(String, String)>[
  (
    '1.1.0',
    'Ícone na bandeja, atalho global (Ctrl+Espaço) e iniciar com o Windows. Instalador. '
        'Voz neural local feminina (Dora) e vozes Piper, com a próxima frase gerada enquanto a '
        'atual toca; falar por cima interrompe a assistente. Transcrição pela placa de vídeo NVIDIA. '
        'Resumo do dia, memória de longo prazo, ver a tela, monitor de sites (no ar, SSL e domínio), '
        'e-mail (lê e grava rascunhos, nunca envia), agenda que a assistente edita, clientes com '
        'recibos, rotinas agendadas e registro de ações. Conhecimento lê PDF e busca por significado.'
  ),
  (
    '1.0.0',
    'Ferramentas: a assistente lê o computador, os servidores, a agenda e as tarefas, cria '
        'tarefas e orçamentos e roda comandos no servidor com aprovação. Respostas aparecem '
        'enquanto são escritas e a voz começa na primeira frase. Conversas salvas. Alertas sem '
        'perguntar. Ações rápidas funcionando (orçamento em PDF, vídeo narrado, publicar site, '
        'backup). Atualização automática pelas releases do GitHub. Acordar com "Ei, Stephanie", '
        'duas palmas ou dois estalos. Conhecimento dos documentos da Tech Lab.'
  ),
  (
    '0.9.0',
    'Vários servidores: o card mostra um por vez e troca pelo menu no nome; cada servidor '
        'salvo pode ser reconectado e editado sem apagar. O servidor na tela é testado a cada '
        '30 s e os outros a cada 2 min.'
  ),
  (
    '0.8.1',
    'Microfone: instalação da transcrição local (whisper.cpp) com um clique, usada '
        'automaticamente. Erros do microfone e da voz agora aparecem na tela, com atalho para '
        'as configurações de privacidade de fala do Windows.'
  ),
  (
    '0.8.0',
    'Loja de modelos: baixa modelos de IA locais pelo Ollama com barra de progresso, mostra o '
        'que cabe na memória do PC, conecta o modelo sozinho e instala o próprio Ollama pelo winget.'
  ),
  (
    '0.7.0',
    'Servidores por SSH (chave ou senha), com CPU, memória, disco, temperatura e sistema '
        'lidos direto do Linux e proteção contra troca da chave do servidor. Transcrição com a '
        'fala nativa do Windows. Preparação para Linux: microfone, vozes, chaveiro e build.'
  ),
  (
    '0.6.0',
    'Microfone para falar com a assistente (Whisper da OpenAI ou do Groq, servidor '
        'compatível ou whisper.cpp local) e modo conversa, em que ela responde falando. '
        'O microfone pausa enquanto ela pensa e fala.'
  ),
  (
    '0.5.0',
    'Histórico da conversa num card ao lado da rede, que abre e fecha pelo botão '
        'junto ao pausar. Sobre a rede fica só a pergunta atual e a resposta dela.'
  ),
  (
    '0.4.0',
    'Conversa: a caixa de texto fala com o modelo ativo e a resposta aparece '
        'sobre a rede, que acelera e brilha mais enquanto a assistente pensa. '
        'Com uma voz ativa, a resposta também é falada.'
  ),
  (
    '0.3.0',
    'Modelos de IA (Claude, GPT, Gemini, Grok, Ollama e servidores locais compatíveis) '
        'com busca e conexão automática do que já existe no computador, '
        'vozes (Windows, Piper, OpenAI, ElevenLabs e Azure), nome da assistente '
        'personalizável e chaves de API criptografadas.'
  ),
  (
    '0.2.0',
    'Cards com dados reais (status, computador, servidores, agenda, '
        'tarefas e ações), arrastar e excluir cards, tema azul royal e '
        'tela de configurações.'
  ),
  (
    '0.1.0',
    'Estrutura inicial: título, rede de partículas 3D, cards vazios, '
        'caixa de texto e três temas.'
  ),
];

class UpdateInfo {
  const UpdateInfo({this.latest, this.url, this.downloadUrl, this.error});

  final String? latest;
  final String? url;

  /// Pacote deste sistema anexado à release (ex.: Stephanie-windows-x64.zip).
  final String? downloadUrl;
  final String? error;

  bool get hasUpdate =>
      latest != null && compareVersions(latest!, kAppVersion) > 0;
  bool get canInstall => hasUpdate && downloadUrl != null;
}

/// Nome do pacote deste sistema nas releases.
String get releaseAssetName => Platform.isWindows
    ? 'Stephanie-windows-x64.zip'
    : 'Stephanie-linux-x64.tar.gz';

/// Consulta a última release publicada no GitHub.
Future<UpdateInfo> checkForUpdates() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final req = await client.getUrl(Uri.parse(
        'https://api.github.com/repos/$kRepoOwner/$kRepoName/releases/latest'));
    req.headers
      ..set(HttpHeaders.userAgentHeader, 'Stephanie/$kAppVersion')
      ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    final resp = await req.close().timeout(const Duration(seconds: 12));
    final body = await resp.transform(utf8.decoder).join();
    if (resp.statusCode == 404) {
      return const UpdateInfo(
          error: 'Ainda não há versões publicadas no GitHub.');
    }
    if (resp.statusCode != 200) {
      return UpdateInfo(error: 'GitHub respondeu ${resp.statusCode}.');
    }
    final j = jsonDecode(body) as Map<String, dynamic>;
    String? asset;
    for (final a in (j['assets'] as List? ?? const [])) {
      if (a['name'] == releaseAssetName) {
        asset = a['browser_download_url'] as String?;
      }
    }
    return UpdateInfo(
      latest: (j['tag_name'] as String? ?? '').replaceFirst(RegExp('^v'), ''),
      url: j['html_url'] as String?,
      downloadUrl: asset,
    );
  } catch (_) {
    return const UpdateInfo(error: 'Sem conexão com o GitHub.');
  } finally {
    client.close(force: true);
  }
}

/// Baixa a versão nova, prepara a troca dos arquivos e fecha o app.
/// Um script espera o app fechar, copia a versão nova por cima e abre de novo.
Future<void> downloadAndInstall(UpdateInfo info,
    void Function(String status, double? progress) onProgress) async {
  final url = info.downloadUrl;
  if (url == null) {
    throw StateError('Esta versão não tem pacote para este sistema.');
  }
  if (!Platform.isWindows) {
    throw StateError(
        'No Linux, baixe o pacote em ${info.url ?? 'github.com/$kRepoOwner/$kRepoName'}.');
  }
  final work = await Directory.systemTemp.createTemp('stephanie_update');
  final zip = File('${work.path}\\pacote.zip');
  final client = HttpClient()..userAgent = 'Stephanie/$kAppVersion';
  try {
    final resp = await (await client.getUrl(Uri.parse(url))).close();
    if (resp.statusCode != 200) {
      throw StateError('Download recusado (${resp.statusCode}).');
    }
    final total = resp.contentLength;
    var got = 0;
    final sink = zip.openWrite();
    await for (final chunk in resp) {
      sink.add(chunk);
      got += chunk.length;
      onProgress(
          'Baixando a versão ${info.latest}… ${(got / 1048576).toStringAsFixed(0)} MB',
          total > 0 ? got / total : null);
    }
    await sink.close();
  } finally {
    client.close(force: true);
  }

  onProgress('Preparando a instalação…', null);
  final unpacked = Directory('${work.path}\\novo');
  final ex = await Process.run('powershell', [
    '-NoProfile',
    '-NonInteractive',
    '-Command',
    "Expand-Archive -LiteralPath '${zip.path.replaceAll("'", "''")}' "
        "-DestinationPath '${unpacked.path.replaceAll("'", "''")}' -Force",
  ]);
  if (ex.exitCode != 0) {
    throw StateError('Não consegui descompactar a versão nova.');
  }
  // O pacote pode vir com uma pasta por fora; procura onde está o .exe.
  final exeName =
      Platform.resolvedExecutable.split(Platform.pathSeparator).last;
  final newExe = unpacked
      .listSync(recursive: true)
      .whereType<File>()
      .firstWhere(
          (f) => f.path.toLowerCase().endsWith('\\${exeName.toLowerCase()}'),
          orElse: () => throw StateError('O pacote não tem o $exeName.'));
  final source = newExe.parent.path;
  final target = File(Platform.resolvedExecutable).parent.path;

  final script = File('${work.path}\\atualizar.cmd');
  await script.writeAsString('''
@echo off
rem UTF-8: pastas com acento (ex.: C:\\Users\\João) funcionam.
chcp 65001 >NUL
rem Espera a Stephanie fechar, copia a versão nova e abre de novo.
:espera
tasklist /FI "PID eq $pid" 2>NUL | find "$pid" >NUL
if not errorlevel 1 (timeout /t 1 /nobreak >NUL & goto espera)
robocopy "$source" "$target" /E /R:3 /W:1 /NFL /NDL /NJH /NJS >NUL
start "" "$target\\$exeName"
''');
  await Process.start('cmd', ['/c', script.path],
      mode: ProcessStartMode.detached);
  onProgress('Reiniciando…', 1);
  // Sem isso, o ícone da bandeja fica "fantasma" até passar o mouse.
  await DesktopShell.removeTray();
  await Future<void>.delayed(const Duration(milliseconds: 400));
  exit(0);
}

int compareVersions(String a, String b) {
  final pa = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  final pb = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0, y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}
