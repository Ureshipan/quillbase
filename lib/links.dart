import 'repository.dart';

String? resolveFile(Iterable<String> files, String source, String href) {
  String raw;
  try {
    // Markdown accepts both Unicode paths and percent escapes in one link.
    raw = href
        .split('#')
        .first
        .replaceAllMapped(
          RegExp(r'(?:%[A-Fa-f0-9]{2})+'),
          (part) => Uri.decodeComponent(part[0]!),
        );
  } catch (_) {
    return null;
  }
  if (raw.isEmpty || raw.contains(':')) return null;
  final names = [
    raw,
    if (posix.extension(raw).isEmpty) '$raw.md',
    posix.join(raw, 'index.md'),
  ];
  for (final name in names) {
    final local = posix.normalize(posix.join(posix.dirname(source), name));
    if (files.contains(local)) return local;
    if (files.contains(name)) return name;
    final matches = files.where((s) => s.endsWith('/$name')).take(2).toList();
    if (matches.length == 1) return matches.single;
  }
  return null;
}

String linkTo(String from, String to, {Iterable<String> files = const []}) {
  final basename = posix.basename(to);
  final depth = posix.split(from).length - 1;
  final short = posix.relative(to, from: posix.dirname(from));
  // A shortest-path wiki may resolve an ambiguous basename to a root page.
  // Via the root the link also remains valid in a plain Markdown checkout.
  final ambiguous =
      basename == 'index.md' ||
      files.any((s) => s != to && posix.basename(s) == basename);
  final relative =
      depth > 0 && (ambiguous || (depth > 1 && short.startsWith('../')))
      ? '${'../' * depth}$to'
      : short;
  return relative.replaceAllMapped(
    RegExp(r'[\s()]'),
    (m) => switch (m[0]) {
      '(' => '%28',
      ')' => '%29',
      _ => Uri.encodeComponent(m[0]!),
    },
  );
}

String? _wikiFile(Iterable<String> files, String source, String href) {
  final raw = href.split('#').first;
  if (files.contains('$raw.md')) return '$raw.md';
  if (files.contains(raw)) return raw;
  return resolveFile(files, source, href);
}

String wikiPreview(
  String text, {
  String source = 'index.md',
  Iterable<String> files = const [],
}) => text.replaceAllMapped(
  RegExp(
    r'```[\s\S]*?```|~~~[\s\S]*?~~~|`[^`\n]*`|(!?)\[\[([^\]|\n]+)(?:\|([^\]\n]+))?\]\]',
  ),
  (m) {
    final path = m[2];
    if (path == null) return m[0]!;
    final page = _wikiFile(files, source, path);
    final fragment = path.contains('#') ? '#${path.split('#').last}' : '';
    final href = page == null
        ? Uri.encodeFull(path)
        : linkTo(source, page) + Uri.encodeFull(fragment);
    return '${m[1]}[${m[3] ?? path}]($href)';
  },
);

/// Rewrite unambiguous inline and wiki links, excluding literal code.
String moveLinks(
  String text,
  Iterable<String> files,
  String source,
  String old,
  String target,
) {
  final current = source == old ? target : source;
  final syntax = RegExp(
    r'```[\s\S]*?```|~~~[\s\S]*?~~~|`[^`\n]*`|\[\[([^\]|#]+)([^\]]*)\]\]|\]\(([^)#\s]+)(#[^)]*)?\)',
  );
  return text.replaceAllMapped(syntax, (m) {
    final raw = m[1] ?? m[3];
    if (raw == null) return m[0]!;
    final dest = m[1] != null
        ? _wikiFile(files, source, raw)
        : resolveFile(files, source, raw);
    if (dest == null || (dest != old && current == source)) return m[0]!;
    final path = dest == old ? target : dest;
    if (m[1] != null) {
      return '[[${path.endsWith('.md') ? posix.withoutExtension(path) : path}${m[2]}]]';
    }
    return '](${linkTo(current, path, files: files)}${m[4] ?? ''})';
  });
}
