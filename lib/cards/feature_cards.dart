import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../actions/budget.dart';
import '../actions/quick_actions.dart';
import '../app_state.dart';
import '../features/features.dart';
import '../settings/settings_dialog.dart';
import '../theme.dart';
import '../widgets/panels.dart';
import 'package:stephanie/i18n/i18n.dart';

// ---------------------------------------------------------------------------
// Sites

class SitesCard extends StatelessWidget {
  const SitesCard({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final f = app.features;
    if (f.sites.isEmpty) {
      return EmptyHint(
        tr('Acompanhe os sites da Tech Lab: se estão no ar, o certificado e o domínio.'),
        action: tr('Adicionar site'),
        onAction: () => showSettings(context, tab: SettingsTab.sites),
        palette: p,
      );
    }
    return ListenableBuilder(
      listenable: f.siteMonitor,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final s in f.sites.take(6)) _SiteRow(site: s, palette: p),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: f.siteMonitor.checking ? null : f.siteMonitor.checkAll,
              icon: Icon(Icons.refresh_rounded, size: 16, color: p.accent),
              label: Text(f.siteMonitor.checking ? tr('Verificando…') : tr('Verificar agora'),
                  style: TextStyle(color: p.accent, fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }
}

class _SiteRow extends StatelessWidget {
  const _SiteRow({required this.site, required this.palette});

  final SiteConfig site;
  final StephaniePalette palette;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final st = AppScope.of(context).features.siteMonitor.statusOf(site.id);
    final color = st == null
        ? p.mutedText
        : !st.online || st.sslProblem != null
            ? StephaniePalette.bad
            : ((st.sslDays ?? 99) <= 14 || (st.domainDays ?? 99) <= 30)
                ? StephaniePalette.warn
                : StephaniePalette.ok;
    final detail = st == null
        ? tr('aguardando…')
        : !st.online
            ? (st.error ?? tr('fora do ar'))
            : [
                '${st.latencyMs} ms',
                if (st.sslDays != null) tr('SSL {0} d', [st.sslDays]),
                if (st.domainDays != null) tr('domínio {0} d', [st.domainDays]),
              ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          Expanded(
            child: Text(site.name.isEmpty ? site.host : site.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.text, fontSize: 13)),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(color: p.mutedText, fontSize: 11)),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Clientes

class ClientsCard extends StatelessWidget {
  const ClientsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    final book = app.features.clients;
    if (book.clients.isEmpty && book.docs.isEmpty) {
      return EmptyHint(
        tr('Os clientes aparecem aqui ao criar orçamentos, ou cadastre em Configurações.'),
        action: tr('Novo orçamento'),
        onAction: () => runQuickAction(context, QuickAction.budget),
        palette: p,
      );
    }
    final open = book.docs.where((d) => d.kind == DocKind.budget && d.status == DocStatus.open).length;
    final accepted = book.docs.where((d) => d.kind == DocKind.budget && d.status == DocStatus.accepted).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
            tr('{0} cliente(s) · {1} orçamento(s) em aberto{2}', [book.clients.length, open, accepted > 0 ? ' · $accepted aceito(s) a receber' : '']),
            style: TextStyle(color: p.mutedText, fontSize: 12)),
        const SizedBox(height: 6),
        for (final d in book.docs.take(4))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: InkWell(
              onTap: () => openUrl(d.path),
              child: Row(
                children: [
                  Icon(d.kind == DocKind.budget ? Icons.request_quote_outlined : Icons.receipt_long_outlined,
                      size: 15, color: p.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('${d.client} · ${money(d.total, d.currency)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.text, fontSize: 13)),
                  ),
                  Text(d.status.label, style: TextStyle(color: p.mutedText, fontSize: 11)),
                ],
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => showSettings(context, tab: SettingsTab.clientes),
            child: Text(tr('Ver clientes e documentos'), style: TextStyle(color: p.accent, fontSize: 12)),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// E-mail

class EmailCard extends StatefulWidget {
  const EmailCard({super.key});

  @override
  State<EmailCard> createState() => _EmailCardState();
}

class _EmailCardState extends State<EmailCard> {
  Map<String, List<EmailSummary>>? _mail;
  bool _loading = false;
  String _sig = '';
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final sig = app.features.emailAccounts.map((a) => '${a.id}${a.host}${a.user}').join();
    if (sig != _sig && app.live) {
      _sig = sig;
      scheduleMicrotask(_load);
      _timer ??= Timer.periodic(const Duration(minutes: 10), (_) => _load());
    }
  }

  Future<void> _load() async {
    if (!mounted || _loading) return;
    final f = AppScope.read(context).features;
    if (f.emailAccounts.isEmpty) return;
    setState(() => _loading = true);
    final m = await f.unreadMail(limit: 6);
    if (mounted) {
      setState(() {
        _mail = m;
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.palette;
    if (app.features.emailAccounts.isEmpty) {
      return EmptyHint(
        tr('Conecte o e-mail (IMAP): a assistente lê os não lidos e escreve rascunhos. Ela nunca envia.'),
        action: tr('Conectar e-mail'),
        onAction: () => showSettings(context, tab: SettingsTab.email),
        palette: p,
      );
    }
    final all = (_mail?.values.expand((l) => l).toList() ?? [])
      ..sort((a, b) => (b.date ?? DateTime(2000)).compareTo(a.date ?? DateTime(2000)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
            _mail == null
                ? (_loading ? tr('Lendo a caixa de entrada…') : '—')
                : all.isEmpty
                    ? tr('Nenhum e-mail não lido.')
                    : tr('{0}{1} não lido(s)', [all.length, all.length >= 6 ? '+' : '']),
            style: TextStyle(color: p.mutedText, fontSize: 12)),
        const SizedBox(height: 6),
        for (final m in all.take(4))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(m.from.replaceAll(RegExp(r'\s*<[^>]*>'), '').replaceAll('"', ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.text, fontSize: 12, fontWeight: FontWeight.w600)),
                Text(m.subject,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.mutedText, fontSize: 12)),
              ],
            ),
          ),
      ],
    );
  }
}
