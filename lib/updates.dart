import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

const appVersion = '0.2.0';
const releasePage = 'https://github.com/Ureshipan/quillbase/releases/latest';
final _version = RegExp(r'^v?([0-9]+)\.([0-9]+)\.([0-9]+)$');

bool newerVersion(String candidate, String installed) {
  final a = _version.firstMatch(candidate), b = _version.firstMatch(installed);
  if (a == null || b == null) return false;
  for (var i = 1; i <= 3; i++) {
    final av = int.tryParse(a[i]!), bv = int.tryParse(b[i]!);
    if (av == null || bv == null) return false;
    if (av != bv) return av > bv;
  }
  return false;
}

enum Setup { mobile, archive, user, deb, arch }

final _dir = File(Platform.resolvedExecutable).parent;
Setup installation() {
  if (!Platform.isLinux) return Setup.mobile;
  if (_dir.path == '/opt/quillbase') {
    final kind = File('${_dir.path}/INSTALL_KIND');
    if (kind.existsSync()) {
      switch (kind.readAsStringSync().trim()) {
        case 'arch':
          return Setup.arch;
        case 'deb':
          return Setup.deb;
      }
    }
  }
  final root = Directory(
    '${Platform.environment['HOME']}/.local/opt/quillbase/current',
  );
  if (root.existsSync() &&
      root.resolveSymbolicLinksSync() == _dir.resolveSymbolicLinksSync()) {
    return Setup.user;
  }
  return Setup.archive;
}

Future<String> latestVersion() async {
  final response = await http
      .get(
        Uri.https(
          'api.github.com',
          '/repos/Ureshipan/quillbase/releases/latest',
        ),
        headers: {'User-Agent': 'Quillbase'},
      )
      .timeout(const Duration(seconds: 12));
  if (response.statusCode != 200) throw const FormatException();
  final value =
      jsonDecode(utf8.decode(response.bodyBytes))['tag_name'] as String;
  if (!_version.hasMatch(value)) throw const FormatException();
  return value.replaceFirst(RegExp('^v'), '');
}

class UpdateButton extends StatefulWidget {
  const UpdateButton({super.key});
  @override
  State<UpdateButton> createState() => _UpdateButtonState();
}

class _UpdateButtonState extends State<UpdateButton> {
  static Future<String>? cached;
  static bool applying = false;
  static bool restart = false;
  String? latest;
  bool checking = false;

  @override
  void initState() {
    super.initState();
    check();
  }

  Future<void> check({bool force = false}) async {
    if (checking) return;
    checking = true;
    try {
      if (force) cached = null;
      latest = await (cached ??= latestVersion());
    } catch (_) {
      cached = null;
    } finally {
      checking = false;
      if (mounted) setState(() {});
    }
  }

  bool get available => newerVersion(latest ?? '', appVersion);

  Future<void> show() async {
    if (applying || restart) return;
    if (!available) await check(force: true);
    if (!mounted) return;
    final setup = installation();
    final system = setup == Setup.deb || setup == Setup.arch;
    final install = setup == Setup.archive;
    final canApply = install || available && setup != Setup.mobile;
    final info = [
      'Установлена версия $appVersion.',
      if (latest == null)
        'Не удалось проверить обновления.'
      else if (available)
        'Доступна версия $latest.'
      else
        'У вас актуальная версия.',
      if (install) 'Добавить эту версию в меню приложений для текущего пользователя? Права администратора не нужны.',
      if (system && available) 'Подпись будет проверена перед установкой. Система запросит права администратора для обновления пакета.',
      if (setup == Setup.deb) 'Обновления также доступны через APT.',
      if (available && setup == Setup.user)
        'Приложение проверит подпись и обновит локальную копию без sudo.',
    ];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Quillbase для GitHub'),
        content: SingleChildScrollView(child: Text(info.join('\n\n'))),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Закрыть'),
          ),
          TextButton(
            onPressed: () => launchUrl(
              Uri.parse(releasePage),
              mode: LaunchMode.externalApplication,
            ),
            child: const Text('Все выпуски'),
          ),
          if (canApply)
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(install ? 'Установить для меня' : 'Обновить'),
            ),
          if (available && setup == Setup.mobile)
            FilledButton(
              onPressed: () => launchUrl(
                Uri.parse('$releasePage/download/Quillbase-android.apk'),
                mode: LaunchMode.externalApplication,
              ),
              child: const Text('Скачать APK'),
            ),
        ],
      ),
    );
    if (ok != true || !mounted || applying) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => applying = true);
    var message = install
        ? 'Не удалось установить приложение. Проверьте доступ к домашнему каталогу.'
        : 'Обновление не установлено. Проверьте интернет, права и наличие pkexec для системного пакета. Можно скачать выпуск вручную.';
    try {
      final r = await Process.run('/bin/bash', [
        '${_dir.path}/${install ? 'install' : 'update'}.sh',
        if (!install) latest!,
      ], workingDirectory: _dir.path);
      if (r.exitCode == 0) {
        restart = true;
        message = 'Готово. Закройте Quillbase и запустите из меню приложений.';
      }
    } catch (_) {
    } finally {
      applying = false;
      if (mounted) setState(() {});
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final archive = Platform.isLinux && installation() == Setup.archive;
    return IconButton(
      tooltip: restart
          ? 'Перезапустите Quillbase'
          : archive
          ? 'Установка и обновления'
          : available
          ? 'Обновить до $latest'
          : 'Проверить обновления',
      onPressed: applying || restart ? null : show,
      icon: applying
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Badge(
              isLabelVisible: available && !restart,
              child: Icon(
                restart
                    ? Icons.restart_alt
                    : archive
                    ? Icons.install_desktop
                    : Icons.system_update_alt,
              ),
            ),
    );
  }
}
