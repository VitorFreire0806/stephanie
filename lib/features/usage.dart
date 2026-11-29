/// Quanto cada modelo de IA gastou: tokens por dia e custo estimado.
///
/// Preços em dólares por milhão de tokens. Os do Claude vêm da tabela oficial
/// da Anthropic (novembro de 2026). Os dos outros provedores a pessoa informa
/// no painel; modelos locais (Ollama, LM Studio) custam zero.
class ModelPrice {
  const ModelPrice(this.input, this.output);
  final double input;
  final double output;

  Map<String, dynamic> toJson() => {'in': input, 'out': output};
  factory ModelPrice.fromJson(Map<String, dynamic> j) =>
      ModelPrice((j['in'] as num?)?.toDouble() ?? 0, (j['out'] as num?)?.toDouble() ?? 0);
}

/// Preços oficiais dos modelos Claude (US$ por 1M de tokens), por prefixo do id.
const kClaudePrices = <String, ModelPrice>{
  'claude-fable-5-2': ModelPrice(8, 40),
  'claude-mythos-5-2': ModelPrice(8, 40),
  'claude-fable-5-1': ModelPrice(10, 50),
  'claude-mythos-5-1': ModelPrice(10, 50),
  'claude-fable-5': ModelPrice(10, 50),
  'claude-opus-5-5': ModelPrice(4, 20),
  'claude-opus-5': ModelPrice(5, 25),
  'claude-opus-4-8': ModelPrice(5, 25),
  'claude-opus-4-7': ModelPrice(5, 25),
  'claude-opus-4-6': ModelPrice(5, 25),
  'claude-sonnet-5-5': ModelPrice(2, 10),
  'claude-sonnet-5': ModelPrice(2, 10),
  'claude-sonnet-4-6': ModelPrice(3, 15),
  'claude-haiku-5-5': ModelPrice(0.10, 0.50),
  'claude-haiku-4-5': ModelPrice(1, 5),
};

class UsageDay {
  UsageDay(this.day);
  final String day; // AAAA-MM-DD
  final input = <String, int>{};
  final output = <String, int>{};
  final calls = <String, int>{};

  Map<String, dynamic> toJson() => {'day': day, 'in': input, 'out': output, 'calls': calls};
  factory UsageDay.fromJson(Map<String, dynamic> j) {
    final d = UsageDay(j['day'] as String? ?? '');
    Map<String, int> m(Object? v) => {for (final e in (v as Map? ?? const {}).entries) '${e.key}': (e.value as num).toInt()};
    d.input.addAll(m(j['in']));
    d.output.addAll(m(j['out']));
    d.calls.addAll(m(j['calls']));
    return d;
  }
}

class UsageTracker {
  UsageTracker(this._changed);

  final void Function() _changed;
  final days = <UsageDay>[];

  /// Preços informados pela pessoa (sobrepõem a tabela), por id do modelo.
  final customPrices = <String, ModelPrice>{};

  /// Modelos locais (não cobram).
  final localModels = <String>{};

  /// Limite de gasto por mês, em dólares (0 = sem limite).
  double monthlyLimit = 0;

  /// Chamado quando o gasto do mês passa do limite (uma vez por mês).
  void Function(double spent, double limit)? onLimit;
  String _warnedMonth = '';

  static String dayKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  void load(Map<String, dynamic>? j) {
    if (j == null) return;
    days
      ..clear()
      ..addAll([for (final d in (j['days'] as List? ?? const [])) UsageDay.fromJson(d as Map<String, dynamic>)]);
    customPrices
      ..clear()
      ..addAll({
        for (final e in (j['prices'] as Map? ?? const {}).entries)
          '${e.key}': ModelPrice.fromJson(Map<String, dynamic>.from(e.value as Map))
      });
    monthlyLimit = (j['limit'] as num?)?.toDouble() ?? 0;
    _warnedMonth = j['warned'] as String? ?? '';
  }

  Map<String, dynamic> toJson() => {
        'days': [for (final d in days) d.toJson()],
        'prices': {for (final e in customPrices.entries) e.key: e.value.toJson()},
        'limit': monthlyLimit,
        'warned': _warnedMonth,
      };

  /// Preço de um modelo: o informado, senão o da tabela do Claude, senão zero.
  ModelPrice? priceOf(String model) {
    if (localModels.contains(model)) return const ModelPrice(0, 0);
    final c = customPrices[model];
    if (c != null) return c;
    final m = model.toLowerCase();
    String? best;
    for (final k in kClaudePrices.keys) {
      if (m.startsWith(k) && (best == null || k.length > best.length)) best = k;
    }
    return best == null ? null : kClaudePrices[best];
  }

  void setPrice(String model, ModelPrice p) {
    customPrices[model] = p;
    _changed();
  }

  void setLimit(double v) {
    monthlyLimit = v < 0 ? 0 : v;
    _changed();
  }

  void record(String model, int input, int output, {DateTime? at, bool local = false}) {
    if (input <= 0 && output <= 0) return;
    if (local) localModels.add(model);
    final key = dayKey(at ?? DateTime.now());
    var d = days.where((x) => x.day == key).firstOrNull;
    if (d == null) {
      d = UsageDay(key);
      days.add(d);
      // Guarda só os últimos 400 dias.
      if (days.length > 400) days.removeAt(0);
    }
    d.input[model] = (d.input[model] ?? 0) + input;
    d.output[model] = (d.output[model] ?? 0) + output;
    d.calls[model] = (d.calls[model] ?? 0) + 1;
    _changed();
    final month = key.substring(0, 7);
    final spent = costOfMonth(month);
    if (monthlyLimit > 0 && spent >= monthlyLimit && _warnedMonth != month) {
      _warnedMonth = month;
      onLimit?.call(spent, monthlyLimit);
    }
  }

  double costOf(UsageDay d, String model) {
    final p = priceOf(model);
    if (p == null) return 0;
    return ((d.input[model] ?? 0) * p.input + (d.output[model] ?? 0) * p.output) / 1e6;
  }

  double costOfDay(UsageDay d) => d.input.keys.followedBy(d.output.keys).toSet().fold(0.0, (s, m) => s + costOf(d, m));

  double costOfMonth(String month) =>
      days.where((d) => d.day.startsWith(month)).fold(0.0, (s, d) => s + costOfDay(d));

  /// Resumo por modelo num período (dias que começam com [prefix]).
  List<({String model, int input, int output, int calls, double cost, bool priced})> byModel(String prefix) {
    final acc = <String, List<num>>{};
    for (final d in days.where((d) => d.day.startsWith(prefix))) {
      for (final m in {...d.input.keys, ...d.output.keys}) {
        final a = acc[m] ??= [0, 0, 0, 0.0];
        a[0] += d.input[m] ?? 0;
        a[1] += d.output[m] ?? 0;
        a[2] += d.calls[m] ?? 0;
        a[3] += costOf(d, m);
      }
    }
    final list = [
      for (final e in acc.entries)
        (
          model: e.key,
          input: e.value[0].toInt(),
          output: e.value[1].toInt(),
          calls: e.value[2].toInt(),
          cost: e.value[3].toDouble(),
          priced: priceOf(e.key) != null,
        )
    ]..sort((a, b) => b.cost.compareTo(a.cost) != 0 ? b.cost.compareTo(a.cost) : b.input.compareTo(a.input));
    return list;
  }
}
