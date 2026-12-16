import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'credentials.dart';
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

class _AccountState extends State<Account> {
  static final secret = Credentials();
  bool stored = false;
  final field = TextEditingController();
  Github? github;
  Store? cache;
  String? user, error;
  bool busy = true, remember = true;
  @override
  void initState() {
    super.initState();
    restore();
  }

  @override
  void dispose() {
    field.dispose();
    github?.client.close();
    super.dispose();
  }

  Future<void> restore() async {
    try {
      final raw = await secret.read();
      if (raw != null) {
        stored = true;
        final credentials = jsonDecode(raw);
        cache = await Store.open(credentials['user']);
        user = credentials['user'];
        github = Github(credentials['token']);
      }
    } catch (_) {
      remember = false;
      error = 'Хранилище ключей недоступно. Можно войти на один сеанс.';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> connect() async {
    final token = field.text.trim();
    if (token.isEmpty || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    final client = Github(token);
    try {
      final name = await client.login();
      final local = await Store.open(name);
      if (remember) {
        try {
          await secret.write(jsonEncode({'user': name, 'token': token}));
          stored = true;
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Не удалось сохранить токен. Вход на один сеанс.',
                ),
              ),
            );
          }
        }
      }
      field.clear();
      cache = local;
      user = name;
      github = client;
    } catch (e) {
      client.client.close();
      error = e is Problem ? e.message : 'Проверьте интернет и повторите вход';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> logout() async {
    try {
      if (stored) await secret.delete();
      stored = false;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось удалить токен из связки ключей. Отзовите его в GitHub.',
            ),
          ),
        );
      }
    }
    github?.client.close();
    if (mounted) {
      setState(() {
        user = null;
        github = null;
        cache = null;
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
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Icon(
                      Icons.auto_stories_outlined,
                      size: 46,
                      color: theme.colorScheme.primary,
                    ),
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
                  const SizedBox(height: 26),
                  const Text(
                    'Выберите свои репозитории при создании токена и разрешите чтение и запись Contents.',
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
                  const SizedBox(height: 12),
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
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: remember,
                    onChanged: (v) => setState(() => remember = v!),
                    title: const Text('Запомнить на этом устройстве'),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Text(
                        error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  FilledButton(
                    onPressed: busy ? null : connect,
                    child: Padding(
                      padding: const EdgeInsets.all(13),
                      child: Text(busy ? 'Подключение…' : 'Войти'),
                    ),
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
