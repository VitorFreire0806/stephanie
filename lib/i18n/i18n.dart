import 'translations.dart';

/// Idiomas da interface. O texto do código é o português do Brasil; os
/// outros idiomas têm uma tabela "texto em pt-BR → tradução".
enum AppLanguage { ptPT, ptBR, en, es, fr, it, de, uk, ru, ja, zh }

extension AppLanguageInfo on AppLanguage {
  /// Nome do idioma no próprio idioma (como no menu de idiomas).
  String get nativeName => switch (this) {
        AppLanguage.ptPT => 'Português PT',
        AppLanguage.ptBR => 'Português BR',
        AppLanguage.en => 'English',
        AppLanguage.es => 'Español',
        AppLanguage.fr => 'Français',
        AppLanguage.it => 'Italiano',
        AppLanguage.de => 'Deutsch',
        AppLanguage.uk => 'Українська',
        AppLanguage.ru => 'Русский',
        AppLanguage.ja => '日本語',
        AppLanguage.zh => '中文',
      };

  /// Código curto (o que aparece no botão, como "BR").
  String get short => switch (this) {
        AppLanguage.ptPT => 'PT',
        AppLanguage.ptBR => 'BR',
        AppLanguage.en => 'EN',
        AppLanguage.es => 'ES',
        AppLanguage.fr => 'FR',
        AppLanguage.it => 'IT',
        AppLanguage.de => 'DE',
        AppLanguage.uk => 'UA',
        AppLanguage.ru => 'RU',
        AppLanguage.ja => 'JA',
        AppLanguage.zh => 'ZH',
      };

  /// Idioma para a transcrição (whisper) e para pedir resposta ao modelo.
  String get whisperCode => switch (this) {
        AppLanguage.ptPT || AppLanguage.ptBR => 'pt',
        AppLanguage.uk => 'uk',
        _ => name,
      };

  /// Como o modelo deve responder (escrito em inglês: todo modelo entende).
  String get promptName => switch (this) {
        AppLanguage.ptPT => 'European Portuguese (Portugal)',
        AppLanguage.ptBR => 'Brazilian Portuguese',
        AppLanguage.en => 'English',
        AppLanguage.es => 'Spanish',
        AppLanguage.fr => 'French',
        AppLanguage.it => 'Italian',
        AppLanguage.de => 'German',
        AppLanguage.uk => 'Ukrainian',
        AppLanguage.ru => 'Russian',
        AppLanguage.ja => 'Japanese',
        AppLanguage.zh => 'Simplified Chinese',
      };

  /// Idioma para a voz (filtrar vozes e escolher a do Kokoro).
  String get bcp47 => switch (this) {
        AppLanguage.ptPT => 'pt-PT',
        AppLanguage.ptBR => 'pt-BR',
        AppLanguage.en => 'en-US',
        AppLanguage.es => 'es-ES',
        AppLanguage.fr => 'fr-FR',
        AppLanguage.it => 'it-IT',
        AppLanguage.de => 'de-DE',
        AppLanguage.uk => 'uk-UA',
        AppLanguage.ru => 'ru-RU',
        AppLanguage.ja => 'ja-JP',
        AppLanguage.zh => 'zh-CN',
      };

  /// Aceita "en", "inglês", "english", "pt-pt", "português de portugal"…
  static AppLanguage? parse(String s) {
    final t = s.toLowerCase().trim();
    for (final l in AppLanguage.values) {
      if (t == l.name.toLowerCase() || t == l.bcp47.toLowerCase() || t == l.nativeName.toLowerCase()) return l;
    }
    bool has(List<String> w) => w.any(t.contains);
    if (has(['portugal', 'europeu', 'pt-pt', 'pt_pt'])) return AppLanguage.ptPT;
    if (has(['brasil', 'brazil', 'portugu', 'pt'])) return AppLanguage.ptBR;
    if (has(['ingl', 'english', 'anglais'])) return AppLanguage.en;
    if (has(['espanh', 'spanish', 'españ', 'castel'])) return AppLanguage.es;
    if (has(['franc', 'french'])) return AppLanguage.fr;
    if (has(['italian'])) return AppLanguage.it;
    if (has(['alem', 'german', 'deutsch'])) return AppLanguage.de;
    if (has(['ucrani', 'ukrain', 'україн'])) return AppLanguage.uk;
    if (has(['russ', 'русск'])) return AppLanguage.ru;
    if (has(['japon', 'japan', '日本'])) return AppLanguage.ja;
    if (has(['chin', 'mandarim', 'mandarin', '中文'])) return AppLanguage.zh;
    return null;
  }
}

/// Idioma atual da interface.
class I18n {
  static AppLanguage language = AppLanguage.ptBR;
  static Map<String, String> _table = const {};

  static void set(AppLanguage l) {
    language = l;
    _table = translationsFor(l);
  }
}

/// Traduz um texto da interface. [pt] é o texto em português do Brasil
/// (com {0}, {1}… no lugar dos valores de [args]).
String tr(String pt, [List<Object?> args = const []]) {
  var s = I18n._table[pt] ?? pt;
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', '${args[i]}');
  }
  return s;
}


/// Dias da semana abreviados (segunda primeiro), no idioma atual.
List<String> shortWeekdays() => switch (I18n.language) {
      AppLanguage.ptBR || AppLanguage.ptPT => const ['seg', 'ter', 'qua', 'qui', 'sex', 'sáb', 'dom'],
      AppLanguage.en => const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
      AppLanguage.es => const ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'],
      AppLanguage.fr => const ['lun', 'mar', 'mer', 'jeu', 'ven', 'sam', 'dim'],
      AppLanguage.it => const ['lun', 'mar', 'mer', 'gio', 'ven', 'sab', 'dom'],
      AppLanguage.de => const ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'],
      AppLanguage.uk => const ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'нд'],
      AppLanguage.ru => const ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'],
      AppLanguage.ja => const ['月', '火', '水', '木', '金', '土', '日'],
      AppLanguage.zh => const ['周一', '周二', '周三', '周四', '周五', '周六', '周日'],
    };

/// Meses abreviados, no idioma atual.
List<String> shortMonths() => switch (I18n.language) {
      AppLanguage.ptBR || AppLanguage.ptPT =>
        const ['jan', 'fev', 'mar', 'abr', 'mai', 'jun', 'jul', 'ago', 'set', 'out', 'nov', 'dez'],
      AppLanguage.en => const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'],
      AppLanguage.es => const ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'],
      AppLanguage.fr => const ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'],
      AppLanguage.it => const ['gen', 'feb', 'mar', 'apr', 'mag', 'giu', 'lug', 'ago', 'set', 'ott', 'nov', 'dic'],
      AppLanguage.de => const ['Jan.', 'Feb.', 'März', 'Apr.', 'Mai', 'Juni', 'Juli', 'Aug.', 'Sep.', 'Okt.', 'Nov.', 'Dez.'],
      AppLanguage.uk => const ['січ', 'лют', 'бер', 'кві', 'тра', 'чер', 'лип', 'сер', 'вер', 'жов', 'лис', 'гру'],
      AppLanguage.ru => const ['янв', 'фев', 'мар', 'апр', 'мая', 'июн', 'июл', 'авг', 'сен', 'окт', 'ноя', 'дек'],
      AppLanguage.ja => const ['1月', '2月', '3月', '4月', '5月', '6月', '7月', '8月', '9月', '10月', '11月', '12月'],
      AppLanguage.zh => const ['1月', '2月', '3月', '4月', '5月', '6月', '7月', '8月', '9月', '10月', '11月', '12月'],
    };
