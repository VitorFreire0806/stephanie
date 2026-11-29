import 'dart:convert';
import 'dart:io';

import '../app_state.dart';

/// Histórico mostrado em Configurações > Versão.
const kChangelog = <(String, String)>[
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
  const UpdateInfo({this.latest, this.url, this.error});

  final String? latest;
  final String? url;
  final String? error;

  bool get hasUpdate => latest != null && _compare(latest!, kAppVersion) > 0;
}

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
    return UpdateInfo(
      latest: (j['tag_name'] as String? ?? '').replaceFirst(RegExp('^v'), ''),
      url: j['html_url'] as String?,
    );
  } catch (_) {
    return const UpdateInfo(error: 'Sem conexão com o GitHub.');
  } finally {
    client.close(force: true);
  }
}

int _compare(String a, String b) {
  final pa = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  final pb = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0, y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}
