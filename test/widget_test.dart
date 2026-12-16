import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quillbase/links.dart';
import 'package:quillbase/repository.dart';
import 'package:quillbase/store.dart';
import 'package:quillbase/workspace.dart';

final p = Project('somebody/garden', 'Сад', 'notes', 'content', 'files', '');
final data = utf8.encode('Привет');
final hash = blobId(data);
http.Response json(dynamic j) =>
    http.Response.bytes(utf8.encode(jsonEncode(j)), 200);

Github fake({void Function(Json)? onCommit, String current = 'h1'}) => Github(
  'test',
  transport: MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('/ref/heads/notes')) {
      return json({
        'object': {'sha': current},
      });
    }
    if (path.endsWith('/trees/$current')) {
      return json({
        'tree': [
          {'mode': '100644', 'path': 'content/index.md', 'sha': hash},
          {'mode': '100644', 'path': 'content/Мир.md', 'sha': hash},
          {'mode': '100644', 'path': 'engine.js', 'sha': hash},
        ],
      });
    }
    if (path.endsWith('/blobs/$hash')) {
      return json({'content': base64Encode(data)});
    }
    if (path == '/graphql') {
      final input = jsonDecode(
        utf8.decode(request.bodyBytes),
      )['variables']['input'];
      onCommit!(input);
      return json({
        'data': {
          'createCommitOnBranch': {
            'commit': {'oid': 'committed'},
          },
        },
      });
    }
    throw StateError(path);
  }),
);

void main() {
  test('reject invalid paths and unexpected hosts', () {
    for (final path in [
      '/index.md',
      'a/../x',
      '..',
      'x/.git/file',
      'a\\b.md',
    ]) {
      expect(() => p.full(path), throwsA(isA<Problem>()));
    }
    expect(
      () => normalizeRepo('https://elsewhere.test/owner/name'),
      throwsA(isA<Problem>()),
    );
  });
  test('preserve other edits and commit attachments with the note', () async {
    Json? sent;
    final api = fake(current: 'h2', onCommit: (i) => sent = i);
    final tip = await api.commit(p, Snapshot('old', {'index.md': hash}), {
      'index.md': utf8.encode('Другое'),
      'files/one.jpg': [42],
    }, 'Правка');
    expect(sent!['branch'], {
      'repositoryNameWithOwner': p.repo,
      'branchName': p.branch,
    });
    expect(sent!['expectedHeadOid'], 'h2');
    expect(sent!['fileChanges']['additions'], hasLength(2));
    expect(tip.files['Мир.md'], hash);
    expect(tip.files.containsKey('engine.js'), false);
  });
  test('same page edit is rejected, lost acknowledgement is safe', () async {
    final api = fake();
    final stale = Snapshot('old', {'index.md': 'stale'});
    await expectLater(
      api.commit(p, stale, {
        'index.md': [0],
      }, 'change'),
      throwsA(isA<Conflict>()),
    );
    expect(
      (await api.commit(p, stale, {'index.md': data}, 'retry')).head,
      'h1',
    );
  });
  test('rewrite links but not code', () {
    const files = ['Samos/Мир.md', 'Samos/a.md', 'files/test map.svg'];
    expect(resolveFile(['дом 2.md'], 'a.md', 'дом%202.md'), 'дом 2.md');
    expect(resolveFile(files, 'Samos/a.md', 'test%20map.svg'), files.last);
    expect(
      moveLinks(
        '[[Мир|дом]] [A](Мир.md) `[[Мир]]`',
        files,
        'Samos/a.md',
        files.first,
        'New.md',
      ),
      '[[New|дом]] [A](../New.md) `[[Мир]]`',
    );
  });
  for (final size in [const Size(340, 710), const Size(1190, 800)]) {
    testWidgets('write, save and confirm at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final local = Store(dir);
      final api = fake(
        onCommit: (i) {
          expect(i['expectedHeadOid'], 'h1');
        },
      );
      final snap = Snapshot('h1', {'index.md': hash});
      local.write('project/${p.key}', snap.toJson());
      local.write('project/${p.key}/drafts', {
        'index.md': {'base': hash, 'text': 'test', 'original': 'Привет'},
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Workspace(project: p, api: api, cache: local),
        ),
      );
      await tester.pumpAndSettle();
      final source = find.byWidgetPredicate((w) => w is TextField && w.expands);
      expect(tester.widget<TextField>(source).controller!.text, 'test');
      await tester.enterText(source, 'Сохранить текст');
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Сохранено в GitHub'), findsOneWidget);
      expect(local.read('project/${p.key}/drafts'), isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
