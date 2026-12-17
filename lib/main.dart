import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'credentials.dart';
import 'oauth.dart';
import 'updates.dart';
import 'repository.dart';
import 'store.dart';
import 'workspace.dart';

void main() => runApp(const Quillbase());

class Quillbase extends StatelessWidget {
  const Quillbase({super.key});
  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) {
      final colors = ColorScheme.fromSeed(
        seedColor: const Color(0xff146047),
        brightness: b,
      );
      return ThemeData(
        colorScheme: colors,
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
        appBarTheme: AppBarTheme(
          backgroundColor: colors.surface,
          scrolledUnderElevation: 0,
        ),
        listTileTheme: ListTileThemeData(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      );
    }

    return MaterialApp(
      title: 'Quillbase',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: const Account(),
    );
  }
}

class Account extends StatefulWidget {
  const Account({super.key});
  @override
  State<Account> createState() => _AccountState();
}

class _AccountState extends State<Account> with WidgetsBindingObserver {
  static final secret = Credentials();
  final field = TextEditingController();
  Github? github;
  Store? cache;
  Session? session;
  OAuth? attempt;
  DeviceCode? challenge;
  // Retain redeemed access in memory until the profile and local store are ready.
  Access? pending;
  String? pendingLogin;
  String? status;
  Completer<void>? paused;
  String? user, error;
  bool busy = true, remember = true, stored = false, privateRepos = false;
  bool manual = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    restore();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) resumeLogin();
  }

  void resumeLogin() {
    paused?.complete();
    paused = null;
  }

  Future<void> waitForApp() async {
    // When the browser covers the app, Android can freeze its network sockets.
    final state = WidgetsBinding.instance.lifecycleState;
    if (Platform.isAndroid &&
        state != null &&
        state != AppLifecycleState.resumed) {
      await (paused ??= Completer<void>()).future;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    resumeLogin();
    field.dispose();
    attempt?.close();
    session?.close();
    github?.client.close();
    super.dispose();
  }

  Future<void> persist(String name, Access access) async {
    if (!remember) return;
    try {
      await secret.write(jsonEncode({'user': name, ...access.toJson()}));
      stored = true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось сохранить вход. Сеанс действует до закрытия приложения.',
            ),
          ),
        );
      }
    }
  }

  void startSession(String name, Store local, Access access) {
    final active = Session(access, (next) => persist(name, next));
    pending = null;
    pendingLogin = null;
    session = active;
    cache = local;
    user = name;
    github = Github.session(active.token);
  }

  static const storageError =
      'Не удалось открыть папку Quillbase на устройстве. Проверьте свободное место и повторите попытку.';

  Future<void> restore() async {
    try {
      final raw = await secret.read();
      if (raw != null) {
        stored = true;
        final data = jsonDecode(raw) as Json;
        final name = data['user'] as String;
        final access = Access.read(data);
        try {
          final local = await Store.open(name);
          if (mounted) startSession(name, local, access);
        } catch (_) {
          pendingLogin = name;
          pending = access;
          error = storageError;
        }
      }
    } catch (_) {
      remember = false;
      error = 'Хранилище ключей недоступно. Можно войти на один сеанс.';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> connect() async {
    if (busy || (manual && pending == null && field.text.trim().isEmpty)) {
      return;
    }
    setState(() {
      busy = true;
      status = null;
      error = null;
    });
    late final OAuth flow;
    bool active() => mounted && attempt == flow;
    flow = OAuth(
      waitForApp: waitForApp,
      onStatus: (value) {
        if (active()) setState(() => status = value);
      },
    );
    attempt = flow;
    try {
      Access? access = pending;
      if (access == null) {
        if (manual) {
          access = Access(field.text.trim());
        } else {
          final code = await flow.start(privateRepos: privateRepos);
          if (!active()) return;
          setState(() => challenge = code);
          access = await flow.authorize(code);
        }
        if (!active()) return;
        setState(() {
          challenge = null;
          pending = access;
          status = null;
        });
      }
      var name = pendingLogin;
      if (name == null) {
        final client = Github(access.token);
        try {
          name = await flow.profile(client);
        } finally {
          client.client.close();
        }
        if (!active()) return;
        setState(() => pendingLogin = name);
      }
      final local = await Store.open(name);
      if (!active()) return;
      await persist(name, access);
      if (!active()) return;
      field.clear();
      startSession(name, local, access);
    } catch (e) {
      if (!active()) return;
      if (pendingLogin != null) {
        error = storageError;
      } else {
        final profile = pending != null;
        error = loginError(e, profile ? 'api.github.com' : 'github.com');
        if (e is Problem && e is! ServiceUnavailable) pending = null;
      }
    } finally {
      flow.close();
      if (active()) {
        setState(() {
          busy = false;
          attempt = null;
          challenge = null;
          status = null;
        });
      }
    }
  }

  Future<void> cancel() async {
    attempt?.close();
    resumeLogin();
    if (stored) {
      await logout();
      if (!mounted) return;
    }
    setState(() {
      busy = false;
      attempt = null;
      challenge = null;
      pending = null;
      pendingLogin = null;
      status = null;
      error = null;
    });
  }

  Future<void> openBrowser(DeviceCode code) async {
    try {
      await Clipboard.setData(ClipboardData(text: code.code));
    } catch (_) {}
    try {
      if (await launchUrl(
        verificationUri,
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {}
    if (mounted && challenge == code) {
      setState(() => error = 'Откройте github.com/login/device и введите код.');
    }
  }

  Future<void> logout() async {
    await session?.close();
    try {
      if (stored) await secret.delete();
      stored = false;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось удалить сохранённый вход. Отзовите доступ в настройках GitHub.',
            ),
          ),
        );
      }
    }
    github?.client.close();
    if (mounted) {
      setState(() {
        session = null;
        user = null;
        github = null;
        cache = null;
        manual = false;
        privateRepos = false;
        error = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (github != null) {
      return Projects(
        api: github!,
        store: cache!,
        login: user!,
        logout: logout,
      );
    }
    final theme = Theme.of(context);
    final code = challenge;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_stories_outlined,
                        size: 46,
                        color: theme.colorScheme.primary,
                      ),
                      const Spacer(),
                      const UpdateButton(),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Quillbase',
                    style: theme.textTheme.displaySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Ваши базы знаний на GitHub',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 24),
                  if (code != null) ...[
                    const Text(
                      'Вставьте этот одноразовый код на github.com/login/device и подтвердите вход. Затем вернитесь в Quillbase.',
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: SelectableText(
                        code.code,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => openBrowser(code),
                      icon: const Icon(Icons.open_in_browser),
                      label: const Text('Скопировать код и открыть GitHub'),
                    ),
                    const SizedBox(height: 14),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    Center(
                      child: Text(status ?? 'Ожидаем подтверждения в браузере'),
                    ),
                    TextButton(onPressed: cancel, child: const Text('Отмена')),
                  ] else if (pending != null) ...[
                    Text(
                      pendingLogin != null
                          ? (busy
                                ? 'Открываем данные Quillbase на устройстве…'
                                : 'Профиль GitHub загружен.')
                          : status ??
                                (busy
                                    ? 'Загружаем профиль GitHub…'
                                    : 'Не удалось загрузить профиль. Можно повторить запрос без нового кода.'),
                    ),
                    const SizedBox(height: 16),
                    if (busy)
                      const LinearProgressIndicator()
                    else
                      FilledButton(
                        onPressed: connect,
                        child: const Text('Повторить'),
                      ),
                    if (!busy || pendingLogin == null)
                      TextButton(
                        onPressed: cancel,
                        child: const Text('Отмена'),
                      ),
                  ] else ...[
                    if (manual) ...[
                      const Text(
                        'Для доступа только к выбранным базам укажите токен с правами Contents → Read and write.',
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => launchUrl(
                            Uri.parse(
                              'https://github.com/settings/personal-access-tokens/new?name=Quillbase&contents=write',
                            ),
                          ),
                          icon: const Icon(Icons.open_in_new, size: 18),
                          label: const Text('Создать токен в GitHub'),
                        ),
                      ),
                      TextField(
                        controller: field,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(
                          labelText: 'Токен GitHub',
                          prefixIcon: Icon(Icons.key),
                        ),
                        onSubmitted: (_) => connect(),
                      ),
                    ] else ...[
                      Text(
                        privateRepos
                            ? 'Вы разрешите Quillbase доступ ко всем доступным вам репозиториям, включая закрытые (repo).'
                            : 'Подтвердите в браузере доступ к публичным репозиториям для чтения и записи (public_repo).',
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: privateRepos,
                        onChanged: busy
                            ? null
                            : (v) => setState(() => privateRepos = v!),
                        title: const Text('Включить закрытые репозитории'),
                        controlAffinity: ListTileControlAffinity.leading,
                      ),
                    ],
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: remember,
                      onChanged: busy
                          ? null
                          : (v) => setState(() => remember = v!),
                      title: const Text('Запомнить на этом устройстве'),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                    FilledButton(
                      onPressed: busy ? null : connect,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          busy
                              ? 'Подключение…'
                              : manual
                              ? 'Войти с токеном'
                              : 'Войти через GitHub',
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                              manual = !manual;
                              field.clear();
                              error = null;
                            }),
                      child: Text(
                        manual
                            ? 'Войти через браузер'
                            : 'Использовать персональный токен',
                      ),
                    ),
                  ],
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class Projects extends StatefulWidget {
  final Github api;
  final Store store;
  final String login;
  final VoidCallback logout;
  const Projects({
    super.key,
    required this.api,
    required this.store,
    required this.login,
    required this.logout,
  });
  @override
  State<Projects> createState() => _ProjectsState();
}

class _ProjectsState extends State<Projects> {
  late final projects = widget.store.projects();
  void open(Project project) {
    projects.removeWhere((p) => p.key == project.key);
    projects.insert(0, project);
    widget.store.setProjects(projects);
    setState(() {});
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            Workspace(project: project, api: widget.api, cache: widget.store),
      ),
    );
  }

  Future<void> add() async {
    final p = await showDialog<Project>(
      context: context,
      builder: (_) => AddProject(api: widget.api),
    );
    if (p != null && mounted) open(p);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Quillbase'),
        actions: [
          Flexible(
            child: Text('@${widget.login}', overflow: TextOverflow.ellipsis),
          ),
          const UpdateButton(),
          IconButton(
            tooltip: 'Выйти',
            onPressed: widget.logout,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                'Базы знаний',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 20),
              for (final p in projects)
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: const Icon(Icons.book_outlined),
                    title: Text(p.name),
                    subtitle: Text('${p.repo} · ${p.branch}'),
                    trailing: PopupMenuButton<String>(
                      onSelected: (_) {
                        setState(() {
                          projects.remove(p);
                          widget.store.setProjects(projects);
                        });
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: 'remove',
                          child: Text('Убрать из списка'),
                        ),
                      ],
                    ),
                    onTap: () => open(p),
                  ),
                ),
              if (projects.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 18),
                  child: Text(
                    'Подключите репозиторий с Markdown. Настройки базы загрузятся из quillbase.json, если он есть.',
                  ),
                ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: add,
                  icon: const Icon(Icons.add),
                  label: const Text('Подключить проект'),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => launchUrl(
                    Uri.parse(
                      'https://github.com/Ureshipan/dris_tecky/tree/v5#новая-база',
                    ),
                  ),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Шаблон новой базы'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AddProject extends StatefulWidget {
  final Github api;
  const AddProject({super.key, required this.api});
  @override
  State<AddProject> createState() => _AddProjectState();
}

class _AddProjectState extends State<AddProject> {
  final name = TextEditingController(),
      branch = TextEditingController(text: 'main'),
      folder = TextEditingController(text: 'content');
  bool manual = false, busy = false;
  String? error;
  List<String> repos = [];
  @override
  void initState() {
    super.initState();
    widget.api
        .repositories()
        .then((items) {
          if (mounted) setState(() => repos = items);
        })
        .catchError((_) {});
  }

  @override
  void dispose() {
    for (final c in [name, branch, folder]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final repo = normalizeRepo(name.text);
      final project = manual
          ? Project.from({
              'version': 1,
              'name': repo.split('/').last,
              'branch': branch.text.trim(),
              'root': folder.text.trim(),
              'attachments': 'attachments',
            }, repo)
          : await widget.api.discover(repo);
      if (project == null) {
        manual = true;
        return;
      }
      final snapshot = await widget.api.snapshot(project);
      if (snapshot.pages.isEmpty) {
        throw Problem('В этой папке нет страниц Markdown');
      }
      if (mounted) Navigator.pop(context, project);
    } catch (e) {
      error = e is Problem
          ? e.message
          : 'Не удалось прочитать проект. Проверьте конфигурацию и сеть.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Подключение базы'),
    content: SizedBox(
      width: 430,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              onChanged: (_) => setState(() {
                manual = false;
              }),
              decoration: const InputDecoration(
                labelText: 'Владелец/репозиторий',
              ),
            ),
            if (!manual)
              for (final r
                  in repos
                      .where(
                        (r) =>
                            r.toLowerCase().contains(name.text.toLowerCase()),
                      )
                      .take(6))
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(r),
                  onTap: () {
                    name.text = r;
                    submit();
                  },
                ),
            if (manual) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Конфигурация не найдена. Укажите ветку и папку со статьями.',
                ),
              ),
              TextField(
                controller: branch,
                decoration: const InputDecoration(labelText: 'Ветка'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: folder,
                decoration: const InputDecoration(labelText: 'Папка'),
              ),
            ],
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (busy) const LinearProgressIndicator(),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(
        onPressed: busy ? null : submit,
        child: const Text('Открыть'),
      ),
    ],
  );
}
