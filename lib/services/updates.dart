import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../app_state.dart';
import '../system/desktop_shell.dart';

/// Opções de verificação automática, em minutos (0 = nunca).
const kUpdateCheckChoices = [15, 60, 0];

/// Procura versão nova no GitHub de tempos em tempos. Quando acha, [available]
/// passa a ter a versão, e o selo "Atualização" aparece ao lado do nome.
class UpdateWatcher {
  UpdateWatcher({required this.minutes, Future<UpdateInfo> Function()? check})
      : _check = check ?? checkForUpdates;

  /// Intervalo escolhido nas configurações (0 = nunca).
  final int Function() minutes;
  final Future<UpdateInfo> Function() _check;

  /// Versão nova encontrada (null = está em dia ou ainda não verificou).
  final available = ValueNotifier<UpdateInfo?>(null);

  /// Quando foi a última verificação que conseguiu falar com o GitHub.
  final lastChecked = ValueNotifier<DateTime?>(null);

  Timer? _first, _every;

  /// Liga (ou religa, depois de mudar o intervalo) a verificação automática.
  /// A primeira acontece pouco depois de abrir, para não atrasar a abertura.
  void start({Duration firstDelay = const Duration(seconds: 20)}) {
    stop();
    final m = minutes();
    if (kStoreBuild || m <= 0) return; // na loja quem atualiza é a Store
    _first = Timer(firstDelay, checkNow);
    _every = Timer.periodic(Duration(minutes: m), (_) => checkNow());
  }

  void stop() {
    _first?.cancel();
    _every?.cancel();
    _first = _every = null;
  }

  /// Verifica agora (também usado pelo botão das configurações).
  Future<UpdateInfo> checkNow() async {
    final info = await _check();
    if (info.error == null) {
      lastChecked.value = DateTime.now();
      available.value = info.hasUpdate ? info : null;
    }
    return info;
  }

  void dispose() {
    stop();
    available.dispose();
    lastChecked.dispose();
  }
}

/// Histórico mostrado em Configurações > Atualizações.
const kChangelog = <(String, String)>[
  (
    '1.6.2',
    'Fechar direto no modo notch: a ilha aberta tem um X que faz o mesmo que o da janela normal. Os botões da '
        'ilha agora ficam no canto direito, com as dicas inteiras.'
  ),
  (
    '1.6.1',
    'Stephanie bem mais leve: a rede de pontos agora usa cerca de um quarto do processador que usava na '
        'janela normal, e a ilha parada usa cerca de metade. A aparência continua a mesma.'
  ),
  (
    '1.6.0',
    'Widgets na área de trabalho (Windows): relógio com horários do mundo, agenda, tarefas, computador e '
        'foco sobre o papel de parede, sempre atrás dos programas. Vêm desligados; ligue em Configurações. '
        'Respostas ricas: gráficos de barras, linha e pizza, tabelas e código colorido com botão de '
        'copiar dentro da conversa. É só pedir "mostra num gráfico".'
  ),
  (
    '1.5.0',
    'Ditado em qualquer programa (Windows): segure o Ctrl direito (ou F8, F9), fale e solte, e o texto '
        'aparece onde está o cursor. Vem desligado; ligue em Configurações. A ilha mostra "Ouvindo…". '
        'Os programas de assinatura agora só são instalados com a sua permissão, numa tela dos primeiros '
        'passos. O Painel da ilha mostra o uso de cada assinatura.'
  ),
  (
    '1.4.1',
    'Suas assinaturas: o Claude Code, o Codex CLI, o Gemini CLI e o Copilot CLI se instalam sozinhos na '
        'primeira abertura, e a Stephanie conversa pela assinatura que você já paga, sem chave de API. '
        'Anéis de uso ao lado do sininho: 5 horas e semana do Claude e do ChatGPT; o anel com "!" pede '
        'para entrar com a conta (um clique abre o login). O modo notch agora é o padrão ao abrir '
        '(desliga em Configurações > Recursos).'
  ),
  (
    '1.4.0',
    'Modo notch virou uma ilha, como o notch do MacBook: janela transparente no topo da tela, animação '
        'de mola, e os cliques fora da ilha passam para os programas de baixo. Fechada, mostra a hora (ou o '
        'timer, ou "Pensando…"); com o mouse parado em cima, abre em três páginas: Conversa, Painel (Meu PC, '
        'Foco e Agentes) e Relógios, com Ctrl+1, 2 e 3. Avisos abrem a ilha sozinhos: fim do timer, agente '
        'que terminou e resposta pronta.'
  ),
  (
    '1.3.6',
    'Card Tempo no lugar de Ações rápidas (que continua em Configurações > Cards): relógio local, '
        'relógios mundiais com busca de cidades e horário de verão, cronômetro e timer de 5, 15 ou 25 '
        'minutos que avisa quando acaba. Modo notch (beta, Windows): o ícone ao lado do sininho transforma '
        'a Stephanie numa pílula no topo da tela que cresce para conversar. Cards com tamanho ajustável: '
        'arraste a alça entre dois cards; duplo clique iguala.'
  ),
  (
    '1.3.5',
    'Copiar mensagem: cada mensagem tem um botão de copiar (fica mais forte com o mouse em cima e '
        'mostra um ✓ ao copiar). Fixar conversa: no menu "..." de cada chat, "Fixar no topo" deixa a '
        'conversa sempre em cima da lista, com um alfinete. Ctrl+N abre uma conversa nova.'
  ),
  (
    '1.3.4',
    'Atualização dentro do app: a Stephanie procura versão nova no GitHub sozinha (a cada 15 minutos, '
        'a cada hora ou nunca) e mostra o botão "Atualização" ao lado do nome. Um clique baixa, troca a '
        'versão e reabre o app, sem perder configurações nem conversas. A aba Versão virou Atualizações, '
        'com a escolha do intervalo e a hora da última verificação.'
  ),
  (
    '1.3.3',
    'Exportar conversa: no menu "..." de cada chat, a conversa vira um arquivo Markdown (.md) em '
        'Documentos\\Stephanie\\Conversas, com título, data, modelo, mensagens e ferramentas usadas, e '
        'um botão para abrir a pasta. Links de download no topo do README e pacote para a Microsoft Store '
        'em preparação.'
  ),
  (
    '1.3.2',
    'A Stephanie agora roda no Linux: pacote Stephanie-linux-x64.tar.gz com instalador (sem sudo, com '
        'atalho no menu e ícone), compilado e testado automaticamente no GitHub a cada versão. Correções '
        'de segurança: no Linux, a trava da pasta do projeto não pode mais ser contornada por uma pasta '
        'vizinha com o nome em maiúsculas diferentes nem com barras invertidas. "Levar para outro '
        'computador" ajusta a pasta do usuário também no Linux.'
  ),
  (
    '1.3.1',
    'A Stephanie agora é uma plataforma para qualquer pessoa: saíram clientes, orçamentos e recibos, '
        'o vídeo narrado ficou genérico e os textos não citam mais uma empresa específica. A logo da '
        'Tech Lab Development, quem desenvolve, aparece antes da faixa de memória (preta no tema claro, '
        'branca nos escuros). O nome da assistente vem primeiro em Geral, com sugestões (Jarvis, Ultron, '
        'Sexta-feira) e um cartão para voltar à Stephanie. Ações rápidas empilhadas e mais testes automáticos.'
  ),
  (
    '1.3.0',
    'Primeiros passos para quem instala, paleta de comandos (Ctrl+K), painel de agentes com botão '
        'de parar, arquivos arrastados para a conversa, busca no histórico (Ctrl+F), modo mini '
        '(Ctrl+M), tamanho da letra, modo compacto e tema que segue o Windows. Avisos do Windows, aba '
        'Custo com limite mensal, acesso pelo celular na rede de casa e conectores Logseq, Mem0 e '
        'Notion. Modelos pequenos passam sozinhos para o modo coordenadora, e os Bastidores seguem o idioma.'
  ),
  (
    '1.2.0',
    '11 idiomas com bandeiras (interface, respostas, transcrição e voz). A Stephanie muda o próprio '
        'software conversando (idioma, tema, cor, modelos, voz, avisos…) e cria projetos com agentes '
        'que trabalham ao mesmo tempo. Tema personalizável (rosa por padrão) com paleta de hexágonos. '
        'Memória configurável com instruções permanentes e conectores para Obsidian, Graphiti e Code '
        'Graph. Painel Bastidores, modo coordenadora, levar para outro computador e modo claro corrigido.'
  ),
  (
    '1.1.1',
    'Atualização automática corrigida: a troca de versão não abre mais janelas pretas na tela '
        '(o script antigo chamava programas de console que abriam uma janela cada). Agora a troca '
        'roda escondida e foi testada de ponta a ponta. A aba Versão não diz mais que está na '
        'versão mais recente quando há uma nova.'
  ),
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

/// Versão da Microsoft Store (flutter build windows --dart-define=STEPHANIE_STORE=true).
/// Na loja quem atualiza é a própria Store: o app não baixa nem troca os arquivos.
const kStoreBuild = bool.fromEnvironment('STEPHANIE_STORE');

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

  final script = File('${work.path}\\atualizar.ps1');
  await writeUpdateScript(script,
      pid: pid, source: source, target: target, exeName: exeName);
  await launchUpdateScript(script);
  onProgress('Reiniciando…', 1);
  // Sem isso, o ícone da bandeja fica "fantasma" até passar o mouse.
  await DesktopShell.removeTray();
  await Future<void>.delayed(const Duration(milliseconds: 400));
  exit(0);
}

/// Script que espera o app fechar, copia a versão nova por cima e abre de novo.
///
/// É PowerShell e faz tudo dentro dele mesmo (Wait-Process, Copy-Item), sem
/// chamar programas de console: na versão 1.0 o script .cmd chamava tasklist,
/// find e timeout, e cada um abria uma janela preta nova na tela.
Future<void> writeUpdateScript(File script,
    {required int pid,
    required String source,
    required String target,
    required String exeName}) async {
  String q(String s) => "'${s.replaceAll("'", "''")}'";
  final text = '''
\$ErrorActionPreference = 'SilentlyContinue'
\$log = Join-Path (Split-Path -Parent \$MyInvocation.MyCommand.Path) 'atualizar.log'
"inicio \$(Get-Date -Format s)" | Out-File \$log -Encoding utf8
# Espera a Stephanie fechar (no máximo 2 minutos).
Wait-Process -Id $pid -Timeout 120
Start-Sleep -Milliseconds 500
# Copia a versão nova; tenta de novo se algum arquivo ainda estiver preso.
\$ok = \$false
for (\$i = 0; \$i -lt 10 -and -not \$ok; \$i++) {
  try {
    Copy-Item -Path (Join-Path ${q(source)} '*') -Destination ${q(target)} -Recurse -Force -ErrorAction Stop
    \$ok = \$true
  } catch {
    "tentativa \$(\$i): \$(\$_.Exception.Message)" | Out-File \$log -Append -Encoding utf8
    Start-Sleep -Seconds 1
  }
}
"copiado: \$ok" | Out-File \$log -Append -Encoding utf8
Start-Process -FilePath (Join-Path ${q(target)} ${q(exeName)})
''';
  // BOM: o PowerShell 5.1 lê o arquivo como UTF-8 (pastas com acento).
  await script.writeAsBytes([0xEF, 0xBB, 0xBF, ...utf8.encode(text)]);
}

/// Roda o script escondido (não aparece nenhuma janela).
///
/// Modo normal de propósito: lançado "desanexado", o PowerShell 5.1 fica sem
/// console e nem chega a rodar (testado). O processo continua vivo depois
/// que o app fecha, porque o Windows não fecha os filhos junto.
Future<void> launchUpdateScript(File script) => Process.start(
    'powershell',
    [
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      script.path,
    ]);

int compareVersions(String a, String b) {
  final pa = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  final pb = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0, y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}
