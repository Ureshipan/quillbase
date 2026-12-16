import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quillbase/page_links.dart';
import 'package:quillbase/links.dart';
import 'package:quillbase/repository.dart';
import 'package:quillbase/store.dart';
import 'package:quillbase/workspace.dart';

import 'widget_test.dart' show fake, hash, p;

final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

final class TestImage extends PlatformFile {
  @override
  String get name => 'Карта.PNG';
  @override
  Future<int?> length() async => png.length;
  @override
  Future<Uint8List> readAsBytes() async => png;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class TestPicker extends FilePickerPlatform {
  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(type, FileType.image);
    return [TestImage()];
  }
}

class PictureStore extends Store {
  PictureStore(super.directory);
  @override
  Future<Uint8List> blob(Project project, String sha, Github github) async {
    expect(sha, blobId(png));
    return png;
  }
}

final source = find.byWidgetPredicate((w) => w is TextField && w.expands);
Future<void> setup(
  WidgetTester tester,
  Size size, {
  void Function(Json)? onCommit,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final dir = Directory.systemTemp.createTempSync();
  addTearDown(() => dir.deleteSync(recursive: true));
  final store = PictureStore(dir);
  final snap = Snapshot('h1', {
    'index.md': hash,
    'Мир.md': hash,
    'Samos/Мир.md': hash,
    'Samos/Войды.md': hash,
    'Samos/index.md': hash,
  });
  store.write('project/${p.key}', snap.toJson());
  store.write('project/${p.key}/drafts', {
    'index.md': {'base': hash, 'text': 'test', 'original': 'Привет'},
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Workspace(
        project: p,
        api: fake(onCommit: onCommit),
        cache: store,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('disambiguate the root, folder index and duplicate article names', () {
    const pages = ['index.md', 'Samos/index.md', 'Samos/Мир.md', 'Мир.md'];
    expect(
      wikiPreview('[[index|Главная]]', source: 'Samos/Мир.md', files: pages),
      '[Главная](../index.md)',
    );
    expect(
      pageLink('Samos/Мир.md', 'Samos/index.md', files: pages),
      '[Samos](../Samos/index.md)',
    );
    expect(
      pageLink('Samos/index.md', 'Samos/Мир.md', files: pages),
      '[Мир](../Samos/Мир.md)',
    );
  });
  test('search by path and Cyrillic fragments, prefer the nearby page', () {
    const files = [
      'Мир.md',
      'Samos/Мир.md',
      'Samos/Полёт.md',
      'Samos/index.md',
    ];
    expect(matchPages(files, files.last, 'МИР'), ['Samos/Мир.md', 'Мир.md']);
    expect(matchPages(files, files.last, 'поле sam'), ['Samos/Полёт.md']);
    expect(pageName(files.last), 'Samos');
    expect(pageName('index.md'), 'Главная');
  });
  test(
    'ignore code, images and external URLs, keep existing closing brackets',
    () {
      for (final text in [
        '`[[Ми',
        '```js\n[[M',
        '~~~\n[[',
        '![картинка](',
        '[сайт](https://',
        '\\[[Ми',
        '[[Мир]]',
      ]) {
        expect(LinkPrompt.at(text, text.length), isNull, reason: text);
      }
      const text = 'в [[ми|доме]] тут';
      final prompt = LinkPrompt.at(text, text.indexOf('|'))!;
      expect(
        text.replaceRange(
          prompt.start,
          prompt.end,
          prompt.complete('index.md', 'Samos/Мир.md'),
        ),
        'в [[Samos/Мир|доме]] тут',
      );
      expect(
        pageLink('Samos/a.md', 'Карта мира.md', label: 'мир'),
        '[мир](../Карта%20мира.md)',
      );
    },
  );
  for (final size in [const Size(340, 710), const Size(1190, 800)]) {
    testWidgets('inline choice and preserved selection at $size', (
      tester,
    ) async {
      await setup(tester, size);
      final field = tester.widget<TextField>(source).controller!;
      await tester.enterText(source, 'См. [[мИ');
      await tester.pumpAndSettle();
      expect(find.text('Samos/Мир.md'), findsOneWidget);
      if (size.width > 800) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      } else {
        await tester.tap(find.text('Samos/Мир.md'));
      }
      await tester.pumpAndSettle();
      expect(field.text, 'См. [[Samos/Мир|Мир]]');
      await tester.enterText(source, 'наш мир');
      field.selection = const TextSelection(baseOffset: 4, extentOffset: 7);
      await tester.pump();
      if (size.width > 800) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      } else {
        await tester.tap(find.byTooltip('Ссылка на страницу'));
      }
      await tester.pumpAndSettle();
      final filter = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'Название или папка',
      );
      await tester.enterText(filter, 'вой');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Samos/Войды.md'));
      await tester.pumpAndSettle();
      expect(field.text, 'наш [мир](Samos/Войды.md)');
      await tester.enterText(source, '[далее](вой');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Samos/Войды.md'));
      await tester.pumpAndSettle();
      expect(field.text, '[далее](Samos/Войды.md)');
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('select PNG and send one commit with Markdown and image bytes', (
    tester,
  ) async {
    final old = FilePickerPlatform.instance;
    FilePickerPlatform.instance = TestPicker();
    addTearDown(() => FilePickerPlatform.instance = old);
    final sent = <Json>[];
    await setup(tester, const Size(360, 750), onCommit: sent.add);
    await tester.enterText(source, 'Карта\n');
    await tester.tap(find.byTooltip('Добавить изображение'));
    await tester.pumpAndSettle();
    final name = 'files/${blobId(png).substring(0, 16)}.png';
    final markdown = 'Карта\n![]($name)';
    expect(tester.widget<TextField>(source).controller!.text, markdown);
    expect(sent, isEmpty);
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    final items = sent.single['fileChanges']['additions'] as List;
    expect(items, [
      {
        'path': 'content/index.md',
        'contents': base64Encode(utf8.encode(markdown)),
      },
      {'path': 'content/$name', 'contents': base64Encode(png)},
    ]);
    await tester.pumpWidget(const SizedBox());
  });
}
