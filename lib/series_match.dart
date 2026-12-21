import 'bangumi.dart';
import 'catalog.dart';
import 'series_title.dart';

final _version = RegExp(
  r'第\d+季|剧场版|劇場版|movie|ova|oad|特别篇|特別篇|sp\d*$|总集篇|總集篇|前篇|后篇|後篇|\d+$',
);

class SeriesTitles {
  SeriesTitles(Binding ref) {
    final subject = Subject.parse(ref.data['subject']);
    names.add(ref.title);
    if (subject != null && subject.work == ref.work) {
      names.addAll([subject.title, subject.original, ...subject.aliases]);
      names.remove('');
    }
    final primary = normalizeSeriesTitle(ref.title);
    String version(String name) =>
        _version.allMatches(name).map((m) => m[0]).join('/');
    final primaryVersion = version(primary);
    for (final name in names.map(normalizeSeriesTitle)) {
      if (name.isEmpty || version(name) != primaryVersion) continue;
      _exact.add(name);
      // 只有资料明确给出季度，才接受站点省略“第…季”的写法。
      final season = RegExp(r'第(\d+)季$').firstMatch(name);
      if (season != null && season.start > 0) {
        _exact.add(name.substring(0, season.start) + season[1]!);
      }
    }
  }

  final names = <String>{};
  final _exact = <String>{};

  String? get fallback {
    final base = withoutSeason(names.first);
    if (base.length >= 2 && base != names.first) return base;
    return names.skip(1).firstOrNull;
  }

  bool matches(String title) => _exact.contains(normalizeSeriesTitle(title));

  Binding? uniqueEntry(List<Binding> hits, int? declaredSeason) {
    final same = hits.where((e) => e.entry && matches(e.title)).toList();
    if (same.length != 1 || same.single.work.startsWith('bgm:')) return null;
    if (declaredSeason != null &&
        declaredSeason != (titleSeason(names.first) ?? 1)) {
      return null;
    }
    return same.single;
  }

  // 相似度只影响人工核对顺序。关键词、子串命中都不能作为自动关联依据。
  int rank(String title) {
    final key = normalizeSeriesTitle(title);
    if (key.isEmpty) return 0;
    if (_exact.contains(key)) return 3;
    if (_exact.any((s) => s.contains(key) || key.contains(s))) return 2;
    if (key.length >= 2 &&
        _exact.any((s) => s.startsWith(key.substring(0, 2)))) {
      return 1;
    }
    return 0;
  }
}
