import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stephanie/ai/chat_session.dart';
import 'package:stephanie/theme.dart';
import 'package:stephanie/widgets/chat_overlay.dart';
import 'package:stephanie/widgets/reply_chart.dart';
import 'package:stephanie/widgets/rich_reply.dart';

String _plain(List<InlineSpan2> s) => s.map((x) => x.text).join();

void main() {
  test('blocos: título, parágrafo, listas, citação, tabela, código e linha', () {
    final b = parseReply('# Oi\nLinha 1\nLinha 2\n\n- um\n  - dois\n1. três\n- [x] feito\n> nota\n\n'
        '| A | B |\n|---|--:|\n| 1 | 2 |\n| 3 |\n\n---\n```dart\nfinal x = 1;\n```\nfim');
    expect((b[0] as TextBlock).heading, 1);
    expect((b[1] as TextBlock).text, 'Linha 1\nLinha 2');
    expect((b[3] as ListItemBlock).depth, 1);
    expect((b[4] as ListItemBlock).marker, '1.');
    expect((b[5] as ListItemBlock).marker, '☑');
    expect((b[6] as TextBlock).quote, isTrue);
    final t = b[7] as TableBlock;
    expect(t.rows, [['1', '2'], ['3', '']]);
    expect(t.align[1], TextAlign.right);
    expect(b[8], isA<RuleBlock>());
    expect((b[9] as CodeBlock).code, 'final x = 1;');
    expect((b[10] as TextBlock).text, 'fim');
  });

  test('texto pela metade (a resposta chegando) nunca quebra nem trava', () {
    const full = '## T\n**a** `b`\n| A | B |\n|---|---|\n| 1 | 2 |\n```grafico\ntipo: linha\nJan: 1\nFev: 2\n```\n- [a](https://x.pt)';
    for (var i = 0; i <= full.length; i++) {
      for (final b in parseReply(full.substring(0, i))) {
        if (b is TextBlock) parseInline(b.text);
        if (b is CodeBlock) ChartSpec.parse(b.code);
      }
    }
    expect((parseReply('```py\nx = 1').single as CodeBlock).closed, isFalse);
  });

  test('estilos no meio do texto; contas e nomes_com_traço ficam como estão', () {
    final s = parseInline('**forte** e *leve* e `cod` e [site](https://a.pt/x)');
    expect(s.first.bold, isTrue);
    expect(s.any((x) => x.italic && x.text == 'leve'), isTrue);
    expect(s.any((x) => x.code && x.text == 'cod'), isTrue);
    expect(s.last.link, 'https://a.pt/x');
    for (final t in ['2 * 3 * 4', 'nome_de_arquivo_x', 'a*b*c', '5 ** 2']) {
      final r = parseInline(t);
      expect(_plain(r), t);
      expect(r.any((x) => x.italic || x.bold), isFalse, reason: t);
    }
    // Só endereços da web viram link.
    expect(parseInline('[x](file:///C:/a.exe)').any((x) => x.link != null), isFalse);
  });

  test('realce não perde nenhum caractere do código', () {
    const code = 'def f(a):  # nota\n    return "x#y" + str(12.5)\n';
    final h = highlight(code, 'python');
    expect(h.map((x) => x.$1).join(), code);
    expect(h.any((x) => x.$2 == CodeKind.comment && x.$1 == '# nota'), isTrue);
    expect(h.any((x) => x.$2 == CodeKind.string && x.$1 == '"x#y"'), isTrue);
  });

  test('gráfico: texto simples vira dados', () {
    final c = ChartSpec.parse('tipo: linha\ntitulo: Vendas\nunidade: €\nseries: 2025; 2026\nJan: 1.200,50; 98\n08:00: 3; 4')!;
    expect(c.kind, ChartKind.line);
    expect(c.labels, ['Jan', '08:00']);
    expect(c.values, [[1200.5, 98], [3, 4]]);
    expect(c.format(1200.5), '1.200,5 €');
    expect(ChartSpec.parse('tipo: barras\nsem números'), isNull);
    expect(ChartSpec.parseNumber('1.234'), 1234);
    expect(ChartSpec.parseNumber('0.125'), 0.125);
    expect(ChartSpec.parseNumber('45%'), 45);
    expect(ChartSpec.parseNumber('1,234.5'), 1234.5);
    // Pizza não aceita negativos: vira barras.
    expect(ChartSpec.parse('tipo: pizza\na: 3\nb: -1')!.kind, ChartKind.bars);
  });

  testWidgets('na conversa: desenha tabela, código e gráficos, e copia o código', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    for (final theme in [StephanieTheme.limao, StephanieTheme.claro]) {
      for (final w in [320.0, 600.0]) {
        await tester.pumpWidget(MaterialApp(
            home: Scaffold(
                body: SingleChildScrollView(
                    child: ChatBubble(
          palette: StephaniePalette.of(theme),
          maxWidth: w,
          message: const ChatMessage(
              'assistant',
              '**Oi**\n\n| Produto | Preço |\n|---|--:|\n| Placa | 12 € |\n\n```dart\nfinal x = 1;\n```\n'
                  '```grafico\ntipo: barras\nJan: 1\nFev: 5\n```\n```grafico\ntipo: pizza\na: 1\nb: 3\n```\n'
                  '```grafico\ntipo: linha\nseries: x; y\n1: 1; 2\n2: 0; -3\n```'),
        )))));
        await tester.pump();
        expect(find.byType(ReplyChart), findsNWidgets(3));
        expect(find.byType(Table), findsOneWidget);
        expect(find.textContaining('**'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    }
    await tester.tap(find.text('Copiar código'));
    await tester.pump();
    expect(copied, 'final x = 1;');
    await tester.pump(const Duration(seconds: 2));
  });
}
