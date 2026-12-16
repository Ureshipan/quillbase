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

String linkTo(String from, String to) {
  final relative = posix.relative(to, from: posix.dirname(from));
  return relative.split('/').map(Uri.encodeComponent).join('/');
}

String wikiPreview(String text) =>
    text.replaceAllMapped(RegExp(r'(!?)\[\[([^\]|]+)(?:\|([^\]]+))?\]\]'), (m) {
      final path = m[2]!;
      return '${m[1]}[${m[3] ?? path}](${Uri.encodeFull(path)})';
    });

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
    final dest = resolveFile(files, source, raw);
    if (dest == null || (dest != old && current == source)) return m[0]!;
    final path = dest == old ? target : dest;
    if (m[1] != null) {
      return '[[${path.endsWith('.md') ? posix.withoutExtension(path) : path}${m[2]}]]';
    }
    return '](${linkTo(current, path)}${m[4] ?? ''})';
  });
}
