import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yaml/yaml.dart';

import 'links.dart';
import 'page_links.dart';
import 'page_picker.dart';
import 'repository.dart';
import 'store.dart';

class Workspace extends StatefulWidget {
  final Project project;
  final Github api;
  final Store cache;
  const Workspace({
    super.key,
    required this.project,
    required this.api,
    required this.cache,
  });
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> with WidgetsBindingObserver {
  Project get p => widget.project;
  Github get api => widget.api;
  Store get cache => widget.cache;
  final editor = TextEditingController(), focus = FocusNode();
  final scaffold = GlobalKey<ScaffoldState>();
  final assets = <String, Future<Uint8List>>{};
  final drafts = <String, Json>{};
  final collapsed = <String>{};
  Snapshot? tree;
  String? file, base;
  String search = '', message = 'Подключение…';
  String original = '';
  bool busy = false,
      preview = false,
      sideBySide = true,
      dirty = false,
      offline = false;
  bool pending = false;
  Map<String, String> pictures = {};
  Timer? timer, saveTimer;
  int ticket = 0;
  String get key => 'project/${p.key}';
  List<String> get pages =>
      ({...?tree?.pages, ...drafts.keys}).toList()..sort();
  String get title =>
      file == null ? p.name : posix.basenameWithoutExtension(file!);
  bool get changed =>
      file != null && (dirty || pictures.isNotEmpty || base == null);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final data = cache.read(key);
    if (data != null) tree = Snapshot.from(data);
    final records = cache.read('$key/drafts') ?? {};
    for (final item in records.entries) {
      drafts[item.key] = item.value as Json;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) refresh();
    });
    timer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted && !busy) checkForChanges();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      refresh();
    } else {
      flush();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    saveTimer?.cancel();
    flush();
    editor.dispose();
    focus.dispose();
    super.dispose();
  }

  void flush() {
    saveTimer?.cancel();
    if (file == null) return;
    if (changed) {
      drafts[file!] = {
        'base': base,
        'text': editor.text,
        'original': original,
        'images': pictures,
        'pending': pending,
      };
    } else {
      drafts.remove(file);
    }
    cache.write('$key/drafts', drafts);
    cache.write('$key/last', {'path': file});
  }

  void edit(String text) {
    dismissed = null;
    setState(() {
      dirty = text != original;
      pending = false;
      message = changed ? 'Черновик на устройстве' : 'Без изменений';
    });
    saveTimer?.cancel();
    saveTimer = Timer(const Duration(milliseconds: 400), flush);
  }

  void notify(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void setTree(Snapshot next) {
    tree = next;
    cache.write(key, next.toJson());
  }

  // Checking the branch must not take away the keyboard while the user types.
  bool checking = false;
  Future<void> checkForChanges() async {
    if (checking) return;
    if (file == null || pending || tree == null) return refresh();
    checking = true;
    final previous = tree;
    try {
      final latest = await api.snapshot(p, known: previous);
      if (!mounted || busy || tree != previous) return;
      if (latest != previous) setTree(latest);
      if (base != latest.files[file] &&
          !changed &&
          latest.files.containsKey(file)) {
        offline = false;
        await open(file!);
      } else {
        setState(() {
          if (base != latest.files[file]) {
            message = 'Версия на GitHub изменилась';
          } else if (offline) {
            message = changed ? 'Черновик на устройстве' : 'Актуальная версия';
          }
          offline = false;
        });
      }
    } catch (e) {
      if (!mounted || busy || tree != previous) return;
      setState(() {
        offline = true;
        message = e is Problem ? e.message : 'Нет связи · локальная копия';
      });
    } finally {
      checking = false;
    }
  }

  Future<void> refresh() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      try {
        final latest = await api.snapshot(p, known: tree);
        if (!mounted) return;
        setTree(latest);
        offline = false;
      } catch (e) {
        if (!mounted) return;
        offline = true;
        if (e is Problem) notify(e.message);
        message = 'Нет связи · локальная копия';
      }
      if (tree == null && drafts.isEmpty) {
        message = 'Не удалось загрузить базу. Повторите синхронизацию.';
        return;
      }
      if (file == null) {
        final last = cache.read('$key/last')?['path'];
        final initial = pages.contains(last)
            ? last
            : pages.contains('index.md')
            ? 'index.md'
            : pages.firstOrNull;
        if (initial != null) await load(initial);
      } else if (base != tree?.files[file]) {
        if (changed || !pages.contains(file)) {
          message = 'Версия на GitHub изменилась';
        } else {
          await load(file!);
        }
      } else if (!changed && !offline) {
        message = 'Актуальная версия';
      }
    } catch (e) {
      if (mounted) notify('Не удалось открыть страницу. Проверьте соединение.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted && pending && !offline) await save();
  }

  Future<void> load(String path) async {
    flush();
    final d = drafts[path];
    final hash = tree?.files[path];
    final text = d != null
        ? d['text'] as String
        : await cache.text(p, hash!, api);
    if (!mounted) return;
    ticket++;
    setState(() {
      file = path;
      dismissed = null;
      base = d == null ? hash : d['base'];
      original = d == null ? text : d['original'];
      editor.text = text;
      pictures = Map<String, String>.from(d?['images'] ?? {});
      pending = d?['pending'] == true;
      dirty = text != original;
      message = offline
          ? 'Локальная копия'
          : pending
          ? 'Ожидает отправки'
          : changed
          ? 'Черновик на устройстве'
          : 'Актуальная версия';
    });
    cache.write('$key/last', {'path': path});
  }

  Future<void> open(String path) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await load(path);
    } catch (e) {
      notify('Не удалось открыть $path');
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted && pending && !offline) await save();
  }

  Future<String?> askPath(String caption, String value) async {
    final field = TextEditingController(text: value);
    String? error;
    final path = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          void submit() {
            var next = field.text.trim();
            if (!next.endsWith('.md')) next += '.md';
            String slug(String s) => s.toLowerCase().replaceAll(' ', '-');
            if (!validPath(next) || pages.any((e) => slug(e) == slug(next))) {
              update(() => error = 'Недопустимый или занятый путь');
              return;
            }
            Navigator.pop(ctx, next);
          }

          return AlertDialog(
            title: Text(caption),
            content: TextField(
              controller: field,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Путь внутри базы',
                hintText: 'Раздел/Статья',
                errorText: error,
              ),
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Отмена'),
              ),
              FilledButton(onPressed: submit, child: const Text('Продолжить')),
            ],
          );
        },
      ),
    );
    return path;
  }

  Future<void> create({bool copy = false}) async {
    flush();
    final parent = file == null ? '.' : posix.dirname(file!);
    final name = await askPath(
      copy ? 'Копия страницы' : 'Новая страница',
      parent == '.' ? '' : '$parent/',
    );
    if (name == null || !mounted) return;
    drafts[name] = {
      'base': null,
      'original': '',
      'text': copy
          ? editor.text
          : '# ${posix.basenameWithoutExtension(name)}\n\n',
      'images': copy ? {...pictures} : {},
    };
    cache.write('$key/drafts', drafts);
    preview = false;
    await open(name);
    focus.requestFocus();
  }

  Future<bool> confirm(String question, String detail, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(question),
          content: SingleChildScrollView(child: Text(detail)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> move({bool remove = false}) async {
    if (changed) {
      notify('Сначала сохраните или отмените правку');
      return;
    }
    final old = file!;
    if (old == 'index.md') {
      notify('Главную страницу нужно сохранить в корне базы');
      return;
    }
    final next = remove
        ? null
        : await askPath('Переместить или переименовать', old);
    if (!mounted || (!remove && next == null)) return;
    setState(() => busy = true);
    try {
      final start = tree!;
      if (start.files[old] != base) {
        throw Problem('Обновите страницу перед перемещением');
      }
      final changes = <String, List<int>?>{old: null};
      final affected = <String>[];
      for (final name in start.pages) {
        final text = name == old
            ? editor.text
            : await cache.text(p, start.files[name]!, api);
        final fixed = moveLinks(
          text,
          start.files.keys,
          name,
          old,
          next ?? 'deleted.md',
        );
        if (name != old && fixed != text) {
          affected.add(name);
          if (next != null) {
            if (drafts.containsKey(name)) {
              throw Problem('Сохраните черновик $name перед перемещением');
            }
            changes[name] = utf8.encode(fixed);
          }
        }
        if (name == old && next != null) changes[next] = utf8.encode(fixed);
      }
      if (!mounted) return;
      if (!await confirm(
        remove ? 'Удалить $old?' : 'Переместить в $next?',
        (remove
                ? 'Страницу можно восстановить через GitHub. Ссылки могут перестать работать.'
                : 'Изменения попадут в один коммит. Будут обновлены распознанные ссылки.') +
            (affected.isEmpty ? '' : '\n\n${affected.join('\n')}'),
        remove ? 'Удалить' : 'Переместить',
      )) {
        return;
      }
      final tip = await api.commit(
        p,
        start,
        changes,
        remove ? 'Delete $old' : 'Move $old to $next',
      );
      setTree(tip);
      if (!mounted) return;
      file = null;
      editor.clear();
      final dest =
          next ?? (pages.contains('index.md') ? 'index.md' : pages.firstOrNull);
      if (dest != null) await load(dest);
      publication(tip.head);
    } catch (e) {
      notify(
        e is Problem
            ? e.message
            : 'Операция не подтверждена. Сверьте версию с GitHub.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> conflict(Conflict e) async {
    if (e.path != file) {
      notify('Имя вложения уже занято. Вставьте файл под другим именем.');
      return;
    }
    final sha = e.remote.files[file];
    final other = sha == null ? '' : await cache.text(p, sha, api);
    if (!mounted) return;
    final merged = TextEditingController(text: editor.text);
    final picked = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Страница изменилась на другом устройстве'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ExpansionTile(
                  title: const Text('Исходная версия'),
                  children: [SelectableText(original)],
                ),
                Text(
                  sha == null ? 'Страница удалена' : 'Сейчас на GitHub',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                SelectableText(other),
                const SizedBox(height: 14),
                TextField(
                  controller: merged,
                  minLines: 5,
                  maxLines: 14,
                  decoration: const InputDecoration(labelText: 'Мой результат'),
                ),
                const Text(
                  'Проверьте результат. Для отправки нажмите «Сохранить» ещё раз.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Позже'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Принять в редактор'),
          ),
        ],
      ),
    );
    if (picked == true && mounted) {
      setTree(e.remote);
      base = sha;
      original = other;
      editor.text = merged.text;
      edit(merged.text);
      flush();
    }
  }

  Future<void> save() async {
    if (busy || file == null) return;
    if (!changed) {
      await refresh();
      return;
    }
    final path = file!;
    final text = editor.text;
    final fields = RegExp(r'^---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)')
        .firstMatch(text);
    if (fields != null) {
      try {
        loadYaml(fields[1]!);
      } catch (_) {
        notify('Ошибка YAML в свойствах страницы');
        return;
      }
    }
    setState(() {
      busy = true;
      message = 'Отправляем на GitHub…';
    });
    pending = false;
    flush();
    try {
      cache.cacheUpload(utf8.encode(text));
      final baseline = tree ?? Snapshot('', {});
      // Draft contents may be older than the current workspace snapshot.
      final expectations = Map<String, String>.from(baseline.files);
      if (base == null) {
        expectations.remove(path);
      } else {
        expectations[path] = base!;
      }
      final changes = <String, List<int>?>{path: utf8.encode(text)};
      for (final asset in pictures.entries) {
        // Do not publish a pending upload after its link was removed.
        if (!text.contains(posix.basename(asset.key))) continue;
        expectations.remove(asset.key);
        changes[asset.key] = await cache.blob(p, asset.value, api);
      }
      final tip = await api.commit(
        p,
        Snapshot('', expectations),
        changes,
        'Update $path',
      );
      setTree(tip);
      if (!mounted) {
        drafts.remove(path);
        cache.write('$key/drafts', drafts);
        return;
      }
      base = tip.files[path];
      original = text;
      dirty = editor.text != original;
      pictures = {};
      offline = false;
      flush();
      publication(tip.head);
    } on Conflict catch (e) {
      if (mounted) {
        message = 'Нужно сверить версии';
        try {
          await conflict(e);
        } catch (_) {
          notify('Не удалось загрузить вторую версию');
        }
      }
    } catch (e) {
      if (!mounted) return;
      if (e is SocketException ||
          e is TimeoutException ||
          e is http.ClientException) {
        offline = true;
        pending = true;
        message = 'Нет связи · отправим при синхронизации';
      } else {
        message = 'Черновик сохранён';
        notify(
          e is Problem
              ? e.message
              : 'Сохранение не подтверждено. Повторите попытку.',
        );
      }
      flush();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> publication(String sha) async {
    final current = ++ticket;
    message = 'Сохранено в GitHub · ${sha.substring(0, 7)}';
    if (p.site.isEmpty) return;
    for (int n = 0; n < 24; n++) {
      if (!mounted || ticket != current || changed) return;
      try {
        final s = await api.status(p);
        if (!mounted || ticket != current || changed) return;
        if (s['sha'] == sha) {
          setState(() => message = 'На сайте · ${sha.substring(0, 7)}');
          return;
        }
        if (s['failed'] == sha) {
          setState(() => message = 'В GitHub · ошибка публикации');
          return;
        }
        if (n == 0) setState(() => message = 'В GitHub · обновляем сайт…');
      } catch (_) {}
      await Future<void>.delayed(const Duration(seconds: 3));
    }
    if (mounted && current == ticket && !changed) {
      setState(() => message = 'В GitHub · публикация не подтверждена');
    }
  }

  Future<void> discard() async {
    if (!await confirm(
          'Убрать черновик?',
          'Локальные правки и неотправленные вложения будут потеряны.',
          'Убрать',
        ) ||
        !mounted) {
      return;
    }
    final old = file;
    drafts.remove(old);
    file = null;
    dirty = false;
    pictures = {};
    pending = false;
    editor.clear();
    cache.write('$key/drafts', drafts);
    setState(() => message = 'Черновик удалён');
    if (old != null && pages.contains(old)) {
      await open(old);
    } else if (pages.isNotEmpty) {
      await open(pages.first);
    }
  }

  Future<void> history() async {
    final path = file!;
    try {
      final items = await api.history(p, path);
      if (!mounted) return;
      final sha = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('История статьи'),
          children: [
            for (final item in items)
              ListTile(
                title: Text(
                  item['commit']['message'],
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${item['commit']['author']['date']} · ${item['sha'].substring(0, 7)}',
                ),
                onTap: () => Navigator.pop(ctx, item['sha']),
              ),
            if (items.isEmpty) const Text('Пока нет коммитов'),
          ],
        ),
      );
      if (sha == null) return;
      final body = await api.past(p, path, sha);
      if (!mounted || file != path) return;
      if (await confirm('Заменить текст в редакторе?', body, 'Восстановить') &&
          mounted) {
        editor.text = body;
        edit(body);
        flush();
      }
    } catch (_) {
      notify('Не удалось прочитать историю');
    }
  }

  void wrap(String before, [String after = '', String fallback = '']) {
    final sel = editor.selection;
    final a = sel.isValid ? sel.start : editor.text.length;
    final b = sel.isValid ? sel.end : editor.text.length;
    final mid = a == b ? fallback : editor.text.substring(a, b);
    final next = editor.text.replaceRange(a, b, before + mid + after);
    editor.value = TextEditingValue(
      text: next,
      selection: TextSelection(
        baseOffset: a + before.length,
        extentOffset: a + before.length + mid.length,
      ),
    );
    edit(next);
    focus.requestFocus();
  }

  void insert(String value) {
    final selection = editor.selection;
    final start = selection.isValid ? selection.start : editor.text.length;
    final end = selection.isValid ? selection.end : start;
    editor.value = TextEditingValue(
      text: editor.text.replaceRange(start, end, value),
      selection: TextSelection.collapsed(offset: start + value.length),
    );
    edit(editor.text);
    focus.requestFocus();
  }

  final hints = GlobalKey<PageChoicesState>();
  TextEditingValue? dismissed;

  LinkPrompt? get prompt {
    final value = editor.value;
    if (busy ||
        file == null ||
        value == dismissed ||
        !value.selection.isCollapsed) {
      return null;
    }
    return LinkPrompt.at(value.text, value.selection.extentOffset);
  }

  void applyLink(String path, TextEditingValue prior, LinkPrompt? match) {
    if (file == null ||
        busy ||
        editor.text != prior.text ||
        !pages.contains(path)) {
      notify('Текст или список страниц изменился. Выберите ссылку ещё раз.');
      return;
    }
    final selection = prior.selection;
    final start =
        match?.start ??
        (selection.isValid ? selection.start : prior.text.length);
    final end = match?.end ?? (selection.isValid ? selection.end : start);
    final label = selection.isValid ? selection.textInside(prior.text) : '';
    final value =
        match?.complete(file!, path, files: pages) ??
        pageLink(file!, path, label: label, files: pages);
    editor.value = TextEditingValue(
      text: prior.text.replaceRange(start, end, value),
      selection: TextSelection.collapsed(offset: start + value.length),
    );
    edit(editor.text);
    focus.requestFocus();
  }

  Future<void> link() async {
    if (busy || file == null) return;
    final source = file!;
    final prior = editor.value;
    final match = prompt;
    final path = await showDialog<String>(
      context: context,
      builder: (_) =>
          LinkDialog(pages: pages, source: source, initial: match?.query ?? ''),
    );
    if (!mounted || path == null || source != file) return;
    if (preview) setState(() => preview = false);
    applyLink(path, prior, match);
  }

  Widget editingArea(bool wide, Widget field) {
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (!focus.hasFocus || prompt == null) return KeyEventResult.ignored;
        return hints.currentState?.handle(event) ?? KeyEventResult.ignored;
      },
      child: LayoutBuilder(
        builder: (ctx, bounds) => ValueListenableBuilder<TextEditingValue>(
          valueListenable: editor,
          child: field,
          builder: (context, value, child) {
            final match = prompt;
            final options = match == null
                ? const <String>[]
                : matchPages(pages, file!, match.query);
            final height = (46.0 * options.length.clamp(1, 3)).clamp(
              0.0,
              bounds.maxHeight * 0.43,
            );
            return Column(
              children: [
                if (wide) formatting(),
                Expanded(child: child!),
                if (match != null)
                  TextFieldTapRegion(
                    child: SizedBox(
                      height: height,
                      child: PageChoices(
                        key: hints,
                        compact: true,
                        paths: options,
                        choose: (path) => applyLink(path, value, match),
                        dismiss: () => setState(() => dismissed = value),
                      ),
                    ),
                  )
                else if (!wide)
                  formatting(),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> attach() async {
    final current = file!;
    try {
      final selected = await FilePicker.pickFiles(type: FileType.image);
      if (selected.isEmpty || !mounted || current != file) return;
      final first = selected.first;
      final ext = first.extension?.toLowerCase();
      if (!['jpg', 'jpeg', 'png', 'gif', 'webp', 'avif'].contains(ext)) {
        throw Problem('Поддерживаются PNG, JPEG, GIF, WebP и AVIF');
      }
      if ((await first.length() ?? 0) > 8 * 1024 * 1024) {
        throw Problem('Размер изображения ограничен 8 МБ');
      }
      final bytes = await first.readAsBytes();
      if (bytes.length > 8 * 1024 * 1024) {
        throw Problem('Размер изображения ограничен 8 МБ');
      }
      if (!mounted || current != file) return;
      final id = cache.cacheUpload(bytes);
      final path = '${p.attachments}/${id.substring(0, 16)}.$ext';
      if (tree?.files[path] != id) pictures[path] = id;
      insert('![](${linkTo(current, path)})');
      flush();
    } catch (e) {
      notify(e is Problem ? e.message : 'Не удалось прикрепить изображение');
    }
  }

  Widget image(Uri uri, String? imageTitle, String? alt) {
    final all = {...?tree?.files, ...pictures};
    final path = resolveFile(all.keys, file!, uri.toString());
    if (path == null) {
      return Text(alt?.isNotEmpty == true ? alt! : '[Изображение]');
    }
    final hash = all[path]!;
    return FutureBuilder<Uint8List>(
      future: assets.putIfAbsent(hash, () => cache.blob(p, hash, api)),
      builder: (ctx, s) {
        if (s.hasError) return Text(path);
        if (!s.hasData) return const LinearProgressIndicator();
        return ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 340),
          child: path.toLowerCase().endsWith('.svg')
              ? SvgPicture.memory(s.data!, fit: BoxFit.contain)
              : Image.memory(
                  s.data!,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => Text(path),
                ),
        );
      },
    );
  }

  Widget reader() {
    return Markdown(
      data: wikiPreview(
        editor.text,
        source: file!,
        files: {...?tree?.files.keys, ...drafts.keys, ...pictures.keys},
      ),
      selectable: true,
      imageBuilder: image,
      padding: const EdgeInsets.all(22),
      onTapLink: (label, href, _) async {
        if (href == null) return;
        final target = resolveFile(pages, file!, href);
        if (target != null) {
          await open(target);
          return;
        }
        if (Uri.tryParse(href)?.scheme == 'https') {
          await launchUrl(Uri.parse(href));
          return;
        }
        notify('Ссылка не найдена в базе');
      },
    );
  }

  Widget tool(IconData icon, String name, VoidCallback onTap) => IconButton(
    icon: Icon(icon, size: 21),
    tooltip: name,
    onPressed: busy ? null : onTap,
  );
  Widget formatting() => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          tool(Icons.title, 'Заголовок', () => wrap('## ', '', 'Заголовок')),
          tool(
            Icons.format_bold,
            'Полужирный',
            () => wrap('**', '**', 'Текст'),
          ),
          tool(Icons.format_italic, 'Курсив', () => wrap('_', '_', 'Текст')),
          tool(Icons.link, 'Ссылка на страницу', link),
          tool(Icons.image_outlined, 'Добавить изображение', attach),
          tool(Icons.format_list_bulleted, 'Список', () => wrap('- ')),
          tool(Icons.check_box_outlined, 'Задача', () => wrap('- [ ] ')),
          tool(Icons.format_quote, 'Цитата', () => wrap('> ')),
          tool(Icons.code, 'Код', () => wrap('`', '`', 'код')),
          tool(
            Icons.table_chart_outlined,
            'Таблица',
            () => insert('\n| A | B |\n|---|---|\n|   |   |\n'),
          ),
          tool(Icons.functions, 'Формула', () => wrap(r'$', r'$', 'x')),
          tool(Icons.data_object, 'Свойства страницы', () {
            if (editor.text.startsWith('---')) {
              notify('Свойства уже есть в начале статьи');
              return;
            }
            editor.selection = const TextSelection.collapsed(offset: 0);
            insert('---\ntags: []\naliases: []\n---\n\n');
          }),
        ],
      ),
    ),
  );
  Widget writer(bool wide) {
    final area = TextField(
      key: ValueKey(file),
      controller: editor,
      focusNode: focus,
      readOnly: busy,
      textAlignVertical: TextAlignVertical.top,
      expands: true,
      maxLines: null,
      minLines: null,
      keyboardType: TextInputType.multiline,
      smartQuotesType: SmartQuotesType.disabled,
      smartDashesType: SmartDashesType.disabled,
      autocorrect: false,
      style: TextStyle(
        fontFamily: 'monospace',
        height: 1.55,
        fontSize: wide ? 15 : 16,
      ),
      decoration: const InputDecoration(
        border: InputBorder.none,
        contentPadding: EdgeInsets.all(18),
        hintText: 'Начните писать…',
      ),
      onChanged: edit,
    );
    return editingArea(wide, area);
  }

  Widget navigation(bool wide) {
    final items = <Widget>[];
    final seen = <String>{};
    for (final path in pages.where(
      (name) => name.toLowerCase().contains(search.toLowerCase()),
    )) {
      final segments = path.split('/');
      var visible = true;
      for (int i = 0; i < segments.length - 1; i++) {
        final dir = segments.take(i + 1).join('/');
        final folded = collapsed.contains(dir) && search.isEmpty;
        if (seen.add(dir)) {
          items.add(
            ListTile(
              contentPadding: EdgeInsets.only(left: 8 + 12.0 * i.clamp(0, 4)),
              leading: Icon(
                folded ? Icons.folder_outlined : Icons.folder_open_outlined,
              ),
              title: Text(segments[i]),
              onTap: () => setState(() {
                if (!collapsed.remove(dir)) collapsed.add(dir);
              }),
            ),
          );
        }
        if (folded) {
          visible = false;
          break;
        }
      }
      if (!visible) continue;
      final draft = path == file ? changed : drafts.containsKey(path);
      items.add(
        ListTile(
          selected: path == file,
          selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
          contentPadding: EdgeInsets.only(
            left: 8 + 12.0 * (segments.length - 1).clamp(0, 4),
            right: 8,
          ),
          leading: Icon(
            draft ? Icons.edit_note : Icons.description_outlined,
            size: 20,
          ),
          title: Text(
            posix.basenameWithoutExtension(path),
            overflow: TextOverflow.ellipsis,
          ),
          onTap: busy
              ? null
              : () {
                  if (!wide) scaffold.currentState?.closeDrawer();
                  open(path);
                },
        ),
      );
    }
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    p.name,
                    style: Theme.of(context).textTheme.titleLarge,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                tool(Icons.note_add_outlined, 'Новая страница', () {
                  if (!wide) scaffold.currentState?.closeDrawer();
                  create();
                }),
              ],
            ),
            const SizedBox(height: 8),
            TextFormField(
              initialValue: search,
              onChanged: (v) => setState(() => search = v),
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'Найти страницу',
                prefixIcon: Icon(Icons.search),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(child: ListView(children: items)),
            ListTile(
              leading: const Icon(Icons.library_books_outlined),
              title: const Text('Сменить проект'),
              onTap: busy
                  ? null
                  : () {
                      if (!wide) scaffold.currentState?.closeDrawer();
                      Navigator.of(context).pop();
                    },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 850;
    final split = wide && sideBySide;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): save,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): link,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): link,
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): save,
      },
      child: PopScope(
        canPop: !busy,
        child: Scaffold(
          key: scaffold,
          drawer: wide ? null : Drawer(child: navigation(false)),
          appBar: AppBar(
            titleSpacing: 0,
            title: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium,
            ),
            actions: [
              if (wide)
                tool(
                  Icons.vertical_split_outlined,
                  split ? 'Одна панель' : 'Две панели',
                  () => setState(() {
                    sideBySide = !sideBySide;
                    preview = false;
                  }),
                ),
              if (!split)
                tool(
                  preview ? Icons.edit_outlined : Icons.visibility_outlined,
                  preview ? 'Редактор' : 'Просмотр',
                  () => setState(() => preview = !preview),
                ),
              FilledButton(
                onPressed: busy || file == null ? null : save,
                child: const Text('Сохранить'),
              ),
              PopupMenuButton<String>(
                enabled: !busy,
                onSelected: (item) {
                  switch (item) {
                    case 'new':
                      create();
                    case 'sync':
                      refresh();
                    case 'copy':
                      create(copy: true);
                    case 'move':
                      move();
                    case 'delete':
                      move(remove: true);
                    case 'history':
                      history();
                    case 'discard':
                      discard();
                    case 'site':
                      launchUrl(Uri.parse(p.site));
                    case 'exit':
                      Navigator.pop(context);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'new',
                    child: Text('Новая страница'),
                  ),
                  const PopupMenuItem(
                    value: 'sync',
                    child: Text('Синхронизировать'),
                  ),
                  if (file != null) ...[
                    const PopupMenuItem(
                      value: 'history',
                      child: Text('История изменений'),
                    ),
                    const PopupMenuItem(
                      value: 'copy',
                      child: Text('Создать копию'),
                    ),
                    if (changed)
                      const PopupMenuItem(
                        value: 'discard',
                        child: Text('Удалить черновик'),
                      ),
                    if (file != 'index.md')
                      const PopupMenuItem(
                        value: 'move',
                        child: Text('Переместить'),
                      ),
                    if (file != 'index.md')
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Удалить статью'),
                      ),
                  ],
                  if (p.site.isNotEmpty)
                    const PopupMenuItem(
                      value: 'site',
                      child: Text('Открыть сайт'),
                    ),
                  const PopupMenuItem(
                    value: 'exit',
                    child: Text('Сменить проект'),
                  ),
                ],
              ),
            ],
          ),
          body: SafeArea(
            child: Row(
              children: [
                if (wide) ...[
                  SizedBox(width: 256, child: navigation(true)),
                  const VerticalDivider(width: 1),
                ],
                Expanded(
                  child: Column(
                    children: [
                      if (busy) const LinearProgressIndicator(minHeight: 2),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              offline
                                  ? Icons.cloud_off_outlined
                                  : changed
                                  ? Icons.edit_outlined
                                  : Icons.cloud_done_outlined,
                              size: 17,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                message,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            if (wide && file != null)
                              Flexible(
                                child: Text(
                                  file!,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            tool(Icons.sync, 'Синхронизировать', refresh),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: file == null
                            ? Center(
                                child: busy
                                    ? const CircularProgressIndicator()
                                    : TextButton(
                                        onPressed: refresh,
                                        child: const Text(
                                          'Повторить подключение',
                                        ),
                                      ),
                              )
                            : Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (!preview || split)
                                    Expanded(child: writer(wide)),
                                  if (split) const VerticalDivider(width: 1),
                                  if (split || preview)
                                    Expanded(child: reader()),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
