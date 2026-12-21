// 保留数字、感叹号和版本词，避免把续作、剧场版等当成正片。
String _compact(String text) => String.fromCharCodes(
  text.runes.map((c) => c >= 0xff01 && c <= 0xff5e ? c - 0xfee0 : c),
).toLowerCase().replaceAll(RegExp(r'[\s·・:_—\-「」『』【】\[\]()]'), '');

final _season = RegExp(
  r'(?:第\s*([一二三四五六七八九十\d]+)\s*[季期]|(?:season|(?<![a-z])s)\s*(\d{1,2})|(\d{1,2})(?:st|nd|rd|th)\s*season)$',
  caseSensitive: false,
);

int? _number(String text) {
  const digits = '零一二三四五六七八九十';
  if (text.length == 1 && digits.contains(text)) return digits.indexOf(text);
  if (text.length == 2 && text.startsWith('十') && digits.contains(text[1])) {
    return 10 + digits.indexOf(text[1]);
  }
  return int.tryParse(text);
}

String normalizeSeriesTitle(String text) {
  final compact = _compact(text);
  final match = _season.firstMatch(text.trim()) ?? _season.firstMatch(compact);
  if (match == null || match.start == 0) return compact;
  final n = _number(match[1] ?? match[2] ?? match[3]!);
  final base = _compact(match.input.substring(0, match.start));
  return n == null || n < 1 ? compact : '$base第$n季';
}

final _normalizedSeason = RegExp(r'第(\d+)季$');

int? titleSeason(String title) {
  final match = _normalizedSeason.firstMatch(normalizeSeriesTitle(title));
  final n = int.tryParse(match?[1] ?? '');
  return n != null && n > 0 && n <= 999 ? n : null;
}

String withoutSeason(String title) => title.replaceFirst(_season, '').trim();
