import 'dart:io';

import '../actions/budget.dart';
import '../app_state.dart';

/// Um cliente da Tech Lab.
class ClientInfo {
  ClientInfo({
    required this.id,
    required this.name,
    this.email = '',
    this.phone = '',
    this.taxId = '',
    this.address = '',
    this.notes = '',
  });

  final String id;
  final String name;
  final String email;
  final String phone;

  /// NIF, CPF ou CNPJ.
  final String taxId;
  final String address;
  final String notes;

  String get contact => [email, phone].where((s) => s.isNotEmpty).join(' · ');

  /// Linhas extras no PDF (NIF e morada).
  String get details => [
        if (taxId.isNotEmpty) 'NIF/CPF/CNPJ: $taxId',
        if (address.isNotEmpty) address,
      ].join('\n');

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'phone': phone,
        'taxId': taxId,
        'address': address,
        'notes': notes,
      };

  factory ClientInfo.fromJson(Map<String, dynamic> j) => ClientInfo(
        id: j['id'] as String? ?? newId(),
        name: j['name'] as String? ?? '',
        email: j['email'] as String? ?? '',
        phone: j['phone'] as String? ?? '',
        taxId: j['taxId'] as String? ?? '',
        address: j['address'] as String? ?? '',
        notes: j['notes'] as String? ?? '',
      );

  String describe() => [
        name,
        if (email.isNotEmpty) 'e-mail $email',
        if (phone.isNotEmpty) 'telefone $phone',
        if (taxId.isNotEmpty) 'NIF/CPF $taxId',
        if (address.isNotEmpty) 'morada $address',
        if (notes.isNotEmpty) 'notas: $notes',
      ].join(', ');
}

/// Situação de um orçamento.
enum DocStatus { open, accepted, paid, declined }

extension DocStatusInfo on DocStatus {
  String get label => switch (this) {
        DocStatus.open => 'Em aberto',
        DocStatus.accepted => 'Aceito',
        DocStatus.paid => 'Pago',
        DocStatus.declined => 'Recusado',
      };
}

/// Um orçamento ou recibo já emitido.
class DocRecord {
  DocRecord({
    required this.code,
    required this.kind,
    required this.number,
    required this.client,
    required this.items,
    required this.currency,
    required this.date,
    required this.path,
    this.contact = '',
    this.status = DocStatus.open,
    this.reference = '',
    this.notes = '',
  });

  final String code;
  final DocKind kind;
  final int number;
  final String client;
  final String contact;
  final List<BudgetItem> items;
  final String currency;
  final DateTime date;
  final String path;
  DocStatus status;

  /// Recibo: código do orçamento. Orçamento: código do recibo emitido.
  String reference;
  final String notes;

  double get total => items.fold(0, (a, i) => a + i.total);

  Map<String, dynamic> toJson() => {
        'code': code,
        'kind': kind.name,
        'number': number,
        'client': client,
        'contact': contact,
        'items': [for (final i in items) i.toJson()],
        'currency': currency,
        'date': date.toIso8601String(),
        'path': path,
        'status': status.name,
        'reference': reference,
        'notes': notes,
      };

  factory DocRecord.fromJson(Map<String, dynamic> j) => DocRecord(
        code: j['code'] as String? ?? '',
        kind: j['kind'] == 'receipt' ? DocKind.receipt : DocKind.budget,
        number: j['number'] as int? ?? 0,
        client: j['client'] as String? ?? '',
        contact: j['contact'] as String? ?? '',
        items: [
          for (final i in (j['items'] as List? ?? const []))
            BudgetItem.fromJson(i as Map<String, dynamic>)
        ],
        currency: j['currency'] as String? ?? '€',
        date: DateTime.tryParse(j['date'] as String? ?? '') ?? DateTime.now(),
        path: j['path'] as String? ?? '',
        status: DocStatus.values.firstWhere((s) => s.name == j['status'],
            orElse: () => DocStatus.open),
        reference: j['reference'] as String? ?? '',
        notes: j['notes'] as String? ?? '',
      );
}

/// Clientes e documentos emitidos (orçamentos e recibos).
class ClientBook {
  ClientBook(this._changed);

  final void Function() _changed;
  final clients = <ClientInfo>[];
  final docs = <DocRecord>[];
  int receiptCounter = 1;

  void load(Map<String, dynamic>? j) {
    if (j == null) return;
    clients
      ..clear()
      ..addAll([
        for (final c in (j['clients'] as List? ?? const []))
          ClientInfo.fromJson(c as Map<String, dynamic>)
      ]);
    docs
      ..clear()
      ..addAll([
        for (final d in (j['docs'] as List? ?? const []))
          DocRecord.fromJson(d as Map<String, dynamic>)
      ]);
    receiptCounter = j['receiptCounter'] as int? ?? 1;
  }

  Map<String, dynamic> toJson() => {
        'clients': [for (final c in clients) c.toJson()],
        'docs': [for (final d in docs.take(1000)) d.toJson()],
        'receiptCounter': receiptCounter,
      };

  ClientInfo? find(String name) {
    final n = name.toLowerCase().trim();
    if (n.isEmpty) return null;
    return clients.where((c) => c.name.toLowerCase() == n).firstOrNull ??
        clients.where((c) => c.name.toLowerCase().contains(n)).firstOrNull ??
        clients.where((c) => n.contains(c.name.toLowerCase())).firstOrNull;
  }

  /// Salva o cliente (atualiza se já existir um com o mesmo id ou nome).
  ClientInfo save(ClientInfo c) {
    final i = clients.indexWhere(
        (o) => o.id == c.id || o.name.toLowerCase() == c.name.toLowerCase());
    final id = i >= 0 ? clients[i].id : c.id;
    if (i >= 0) {
      clients[i] = ClientInfo(
        id: clients[i].id,
        // Mesmo id: pode renomear. Só o nome igual: mantém a grafia salva.
        name: clients[i].id == c.id ? c.name : clients[i].name,
        email: c.email.isEmpty ? clients[i].email : c.email,
        phone: c.phone.isEmpty ? clients[i].phone : c.phone,
        taxId: c.taxId.isEmpty ? clients[i].taxId : c.taxId,
        address: c.address.isEmpty ? clients[i].address : c.address,
        notes: c.notes.isEmpty ? clients[i].notes : c.notes,
      );
    } else {
      clients.add(c);
    }
    clients.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _changed();
    return clients.firstWhere((o) => o.id == id);
  }

  void remove(String id) {
    clients.removeWhere((c) => c.id == id);
    _changed();
  }

  List<DocRecord> docsOf(String clientName) => [
        for (final d in docs)
          if (d.client.toLowerCase() == clientName.toLowerCase()) d
      ];

  DocRecord? doc(String code) =>
      docs.where((d) => d.code.toLowerCase() == code.toLowerCase().trim()).firstOrNull;

  void setStatus(String code, DocStatus s) {
    doc(code)?.status = s;
    _changed();
  }

  void _record(Budget b, File file) {
    docs.insert(
        0,
        DocRecord(
          code: b.code,
          kind: b.kind,
          number: b.number,
          client: b.client,
          contact: b.contact,
          items: b.items,
          currency: b.currency,
          date: b.date,
          path: file.path,
          reference: b.reference,
          notes: b.notes,
        ));
    _changed();
  }

  /// Valores em aberto (orçamentos aceitos e ainda não pagos).
  double openTotal(String currency) => docs
      .where((d) =>
          d.kind == DocKind.budget &&
          d.status == DocStatus.accepted &&
          d.currency == currency)
      .fold(0.0, (a, d) => a + d.total);
}

/// Gera o PDF, completa os dados do cliente salvo e guarda no histórico.
/// O cliente novo também é salvo.
Future<File> issueDocument(AppController app, Budget b) async {
  final book = app.features.clients;
  var known = book.find(b.client);
  known ??= book.save(ClientInfo(
      id: newId(),
      name: b.client,
      email: b.contact.contains('@') ? b.contact : '',
      phone: b.contact.contains('@') ? '' : b.contact));
  final full = Budget(
    number: b.number,
    client: known.name,
    contact: b.contact.isNotEmpty ? b.contact : known.contact,
    clientDetails: b.clientDetails.isNotEmpty ? b.clientDetails : known.details,
    items: b.items,
    currency: b.currency,
    validityDays: b.validityDays,
    notes: b.notes,
    kind: b.kind,
    reference: b.reference,
    date: b.date,
  );
  final file = await generateBudgetPdf(full);
  book._record(full, file);
  return file;
}

/// Recibo a partir de um orçamento: marca o orçamento como pago.
Future<File> receiptFromBudget(AppController app, String budgetCode) async {
  final book = app.features.clients;
  final d = book.doc(budgetCode);
  if (d == null || d.kind != DocKind.budget) {
    throw StateError('Orçamento $budgetCode não encontrado.');
  }
  final n = book.receiptCounter++;
  final file = await issueDocument(
      app,
      Budget(
        number: n,
        client: d.client,
        contact: d.contact,
        items: d.items,
        currency: d.currency,
        kind: DocKind.receipt,
        reference: d.code,
        notes: d.notes,
      ));
  d.status = DocStatus.paid;
  d.reference = book.docs.first.code;
  app.changed();
  return file;
}
