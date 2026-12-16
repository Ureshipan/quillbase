import 'links.dart';
import 'repository.dart';

String pageName(String path) {
  final leaf = posix.basenameWithoutExtension(path);
  if (leaf != 'index') return leaf;
  return path == 'index.md' ? 'Главная' : posix.basename(posix.dirname(path));
}

String _normal(String text) => text
    .toLowerCase()
    .replaceAll('ё', 'е')
    .replaceAll(RegExp(r'[_\s-]+'), ' ')
    .trim();

/// Work only with the current project snapshot. No requests while typing.
List<String> matchPages(Iterable<String> pages, String source, String query) {
  final key = _normal(
    query.replaceFirst(RegExp(r'\.md$', caseSensitive: false), ''),
  );
  final words = key.split(' ');
  final folder = posix.dirname(source);
  final hits = <(int, String)>[];
  for (final path in pages) {
    if (path == source) continue;
    final title = _normal(pageName(path));
    final location = _normal(path);
    if (!words.every((w) => title.contains(w) || location.contains(w))) {
      continue;
    }
    final score = key.isEmpty
        ? 0
        : title == key || location == '$key.md'
        ? 0
        : title.startsWith(key)
        ? 1
        : title.contains(key)
        ? 2
        : 3;
    hits.add((score * 2 + (posix.dirname(path) == folder ? 0 : 1), path));
  }
  hits.sort(
    (a, b) => a.$1 == b.$1 ? a.$2.compareTo(b.$2) : a.$1.compareTo(b.$1),
  );
  return hits.map((p) => p.$2).toList();
}

String pageLink(
  String source,
  String path, {
  String label = '',
  Iterable<String> files = const [],
}) {
  final caption = (label.isEmpty ? pageName(path) : label).replaceAllMapped(
    RegExp(r'[\\\[\]]'),
    (m) => '\\${m[0]}',
  );
  return '[$caption](${linkTo(source, path, files: files)})';
}

class LinkPrompt {
  final int start, end;
  final String query, caption;
  final bool wiki;
  const LinkPrompt(this.start, this.end, this.query, this.caption, this.wiki);

  static final _trigger = RegExp(
    r'\[\[([^\[\]|\n#:]*)$|\[([^\[\]\n]*)\]\(([^()\n:#]*)$',
  );
  static final _fences = RegExp(r'^ {0,3}(`{3,}|~{3,})', multiLine: true);
  static LinkPrompt? at(String text, int cursor) {
    if (cursor < 0 || cursor > text.length) return null;
    final prefix = text.substring(0, cursor);
    final line = prefix.substring(prefix.lastIndexOf('\n') + 1);
    final m = _trigger.firstMatch(line);
    if (m == null) return null;
    final start = cursor - line.length + m.start;
    if (start > 0 && (text[start - 1] == '!' || text[start - 1] == '\\')) {
      return null;
    }
    final before = line.substring(0, m.start);
    if ('`'.allMatches(before).length.isOdd || before.startsWith('    ')) {
      return null;
    }
    String? fence;
    for (final item in _fences.allMatches(prefix)) {
      final marker = item[1]!;
      if (fence == null) {
        fence = marker;
      } else if (marker.startsWith(fence)) {
        fence = null;
      }
    }
    if (fence != null) return null;
    final wiki = m[1] != null;
    final close = wiki ? ']]' : ')';
    final suffix = text.substring(cursor);
    var end = cursor;
    var caption = m[2] ?? '';
    if (suffix.startsWith(close)) {
      end += close.length;
    } else if (wiki && suffix.startsWith('|')) {
      final alias = RegExp(r'^\|([^\]\n]*)\]\]').firstMatch(suffix);
      if (alias == null) return null;
      caption = alias[1]!;
      end += alias.end;
    } else if (suffix.isNotEmpty && !RegExp(r'^[\s.,;:!?]').hasMatch(suffix)) {
      return null;
    }
    return LinkPrompt(start, end, m[1] ?? m[3]!, caption, wiki);
  }

  String complete(
    String source,
    String path, {
    Iterable<String> files = const [],
  }) {
    if (!wiki) return pageLink(source, path, label: caption, files: files);
    final target = posix.withoutExtension(path);
    final label = caption.isEmpty ? pageName(path) : caption;
    return target == label ? '[[$target]]' : '[[$target|$label]]';
  }
}
