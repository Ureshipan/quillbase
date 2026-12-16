// Run from the trusted branch workflow against a disposable branch only.
import 'dart:convert';
import 'dart:io';

import 'package:quillbase/repository.dart';

Future<void> main() async {
  final env = Platform.environment;
  final repo = normalizeRepo(env['GITHUB_REPOSITORY']!);
  final branch = env['CHECK_BRANCH']!;
  if (!RegExp(r'^quillbase-check-\d+-\d+$').hasMatch(branch)) {
    throw StateError('Expected an isolated branch');
  }
  final p = Project(repo, 'Test', branch, 'fixture', 'assets', '');
  final api = Github(env['GH_TOKEN']!);
  const name = 'Раздел/Мир.md', other = 'index.md';
  try {
    final base = await api.snapshot(p);
    if (base.files.isNotEmpty || base.head != env['GITHUB_SHA']) {
      throw StateError('Unexpected fixture');
    }
    final first = await api.commit(p, base, {
      name: utf8.encode('Карта'),
      'assets/test.bin': [0, 1, 2, 255],
    }, 'Add a page and an attachment');
    final second = await api.commit(p, base, {
      other: utf8.encode('Главная'),
    }, 'Update an unrelated page');
    if (first.head == second.head || second.files[name] != first.files[name]) {
      throw StateError('Concurrent change lost');
    }
    try {
      await api.commit(p, base, {name: utf8.encode('Конфликт')}, 'Stale write');
      throw StateError('Stale save accepted');
    } on Conflict catch (e) {
      if (e.path != name) rethrow;
    }
    final moved = await api.commit(p, second, {
      name: null,
      'Новая.md': utf8.encode('Карта'),
    }, 'Move a page');
    final readBack = await api.snapshot(p);
    if (readBack.head != moved.head ||
        readBack.files.containsKey(name) ||
        await api.text(p, readBack.files['Новая.md']!) != 'Карта' ||
        readBack.files['assets/test.bin'] != blobId([0, 1, 2, 255])) {
      throw StateError('Unexpected contents');
    }
    stdout.writeln(
      'Verified writes, conflicts, deletion and readback on $branch',
    );
  } finally {
    api.client.close();
  }
}
