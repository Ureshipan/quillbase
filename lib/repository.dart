import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as paths;

typedef Json = Map<String, dynamic>;
final posix = paths.posix;
final repoPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+$');

class Problem implements Exception {
  final String message;
  Problem(this.message);
  @override
  String toString() => message;
}

/// Retry only explicitly transient responses, and only during sign-in.
class ServiceUnavailable extends Problem {
  final int status;
  final int retryAfter;
  ServiceUnavailable(this.status, Map<String, String> headers)
    : retryAfter = int.tryParse(headers['retry-after'] ?? '') ?? 0,
      super('GitHub временно недоступен (HTTP $status). Попробуйте позже.');

  static bool matches(int status) =>
      status == 408 || status == 429 || (status >= 500 && status < 600);
}

bool validPath(String path) =>
    path.length <= 480 &&
    path
        .split('/')
        .every(
          (s) =>
              s.isNotEmpty &&
              !s.startsWith('.') &&
              s == s.trim() &&
              !RegExp(r'[\\:*?"<>|\x00-\x1f#%\[\]]').hasMatch(s),
        );

String normalizeRepo(String raw) {
  final repo = raw
      .trim()
      .replaceFirst(RegExp(r'^https://github\.com/'), '')
      .replaceFirst(RegExp(r'(\.git|/)$'), '');
  if (!repoPattern.hasMatch(repo) ||
      ['.', '..'].contains(repo.split('/').last)) {
    throw Problem('Укажите адрес GitHub или имя вида владелец/репозиторий');
  }
  return repo;
}

class Project {
  final String repo, name, branch, root, attachments, site;
  Project(
    this.repo,
    this.name,
    this.branch,
    this.root,
    this.attachments,
    this.site,
  );
  String get key => '$repo@$branch/$root';
  String full(String page) {
    if (!validPath(page)) throw Problem('Недопустимый путь к файлу');
    return '$root/$page';
  }

  Json toJson() => {
    'repository': repo,
    'name': name,
    'branch': branch,
    'root': root,
    'attachments': attachments,
    'site': site,
    'version': 1,
  };

  factory Project.from(Json j, String repo) {
    final name = j['name'] as String;
    final branch = j['branch'] as String;
    final root = j['root'] as String;
    final assets = j['attachments'] as String;
    final site = j['site'] as String? ?? '';
    final uri = Uri.tryParse(site);
    if (j['version'] != 1 ||
        name.trim().isEmpty ||
        !validPath(branch) ||
        !validPath(root) ||
        !validPath(assets) ||
        (site.isNotEmpty &&
            (uri == null ||
                uri.scheme != 'https' ||
                uri.userInfo.isNotEmpty ||
                uri.host.isEmpty ||
                uri.hasQuery ||
                uri.hasFragment))) {
      throw Problem('Проверьте настройки проекта в quillbase.json');
    }
    return Project(
      normalizeRepo(repo),
      name,
      branch,
      root,
      assets,
      site.replaceFirst(RegExp(r'/$'), ''),
    );
  }
}

class Snapshot {
  final String head;
  final Map<String, String> files;
  Snapshot(this.head, this.files);
  List<String> get pages =>
      files.keys.where((p) => p.endsWith('.md')).toList()..sort();
  Json toJson() => {'head': head, 'files': files};
  factory Snapshot.from(Json j) =>
      Snapshot(j['head'], Map<String, String>.from(j['files']));
}

class Conflict implements Exception {
  final String path;
  final Snapshot remote;
  Conflict(this.path, this.remote);
}

String blobId(List<int> data) => sha1.convert([
  ...utf8.encode('blob ${data.length}\x00'),
  ...data,
]).toString();

class Github {
  final http.Client client;
  final Future<String> Function() _token;
  Github(String token, {http.Client? transport})
    : this.session(() async => token, transport: transport);
  Github.session(this._token, {http.Client? transport})
    : client = transport ?? http.Client();

  Future<dynamic> _request(
    String path, {
    Json? body,
    bool allowMissing = false,
  }) async {
    final uri = Uri.parse('https://api.github.com/$path');
    if (uri.host != 'api.github.com') throw Problem('Неверный адрес');
    final token = await _token();
    final request = http.Request(body == null ? 'GET' : 'POST', uri)
      ..followRedirects = false
      ..headers.addAll({
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'Quillbase',
        'Content-Type': 'application/json',
      });
    if (body != null) request.bodyBytes = utf8.encode(jsonEncode(body));
    final r = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 35));
    if (r.statusCode == 404 && allowMissing) return null;
    if (ServiceUnavailable.matches(r.statusCode)) {
      throw ServiceUnavailable(r.statusCode, r.headers);
    }
    if (r.statusCode == 401) {
      throw Problem('Сеанс GitHub завершён. Войдите заново.');
    }
    if (r.statusCode == 403) {
      throw Problem(
        'GitHub отказал в доступе. Проверьте права Contents и лимит запросов.',
      );
    }
    if (r.statusCode == 404) {
      throw Problem(
        'Репозиторий или ветка недоступны. Проверьте адрес и права токена.',
      );
    }
    if (r.statusCode != 200 && r.statusCode != 201) {
      throw Problem('Ошибка GitHub · HTTP ${r.statusCode}');
    }
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  Future<String> login() async {
    final data = await _request('user');
    if (data is Json && data['login'] is String && data['login'].isNotEmpty) {
      return data['login'];
    }
    throw const FormatException('Missing login');
  }

  Future<List<String>> repositories() async {
    final list = await _request('user/repos?per_page=100&sort=pushed');
    return [
      for (final r in list)
        if (r['permissions']?['push'] == true) r['full_name'] as String,
    ];
  }

  Future<Project?> discover(String input) async {
    final repo = normalizeRepo(input);
    final res = await _request(
      'repos/$repo/contents/quillbase.json',
      allowMissing: true,
    );
    if (res == null) return null;
    final j = jsonDecode(
      utf8.decode(
        base64Decode((res['content'] as String).replaceAll('\n', '')),
      ),
    );
    return Project.from(j, repo);
  }

  Future<String> _head(Project p) async {
    final ref = p.branch.split('/').map(Uri.encodeComponent).join('/');
    return (await _request(
      'repos/${p.repo}/git/ref/heads/$ref',
    ))['object']['sha'];
  }

  Future<Snapshot> snapshot(Project p, {Snapshot? known}) async {
    final head = await _head(p);
    if (known != null && head == known.head) return known;
    final r = await _request('repos/${p.repo}/git/trees/$head?recursive=1');
    if (r['truncated'] == true) {
      throw Problem('GitHub вернул неполное дерево. Запись отключена.');
    }
    final prefix = '${p.root}/';
    final files = <String, String>{};
    for (final item in r['tree']) {
      final key = item['path'] as String;
      if (key.startsWith(prefix) && item['mode'] == '100644') {
        final name = key.substring(prefix.length);
        if (validPath(name)) files[name] = item['sha'];
      }
    }
    return Snapshot(head, files);
  }

  Future<Uint8List> bytes(Project p, String sha) async {
    if (!RegExp(r'^[a-f0-9]{40}$').hasMatch(sha)) {
      throw Problem('Неизвестная версия');
    }
    final r = await _request('repos/${p.repo}/git/blobs/$sha');
    final raw = base64Decode((r['content'] as String).replaceAll('\n', ''));
    if (blobId(raw) != sha) throw Problem('Неполный ответ GitHub');
    return raw;
  }

  Future<String> text(Project p, String sha) async =>
      utf8.decode(await bytes(p, sha));

  Future<List<Json>> history(Project p, String file) async {
    final q = Uri(
      queryParameters: {
        'sha': p.branch,
        'path': p.full(file),
        'per_page': '30',
      },
    ).query;
    return (await _request('repos/${p.repo}/commits?$q') as List).cast<Json>();
  }

  Future<String> past(Project p, String file, String sha) async {
    final path = p.full(file).split('/').map(Uri.encodeComponent).join('/');
    final r = await _request('repos/${p.repo}/contents/$path?ref=$sha');
    return text(p, r['sha']);
  }

  // One compare-and-swap for every touched path, including new images and moves.
  Future<Snapshot> commit(
    Project p,
    Snapshot base,
    Map<String, List<int>?> changes,
    String description,
  ) async {
    if (changes.isEmpty) return base;
    final hashes = <String, String?>{};
    for (final entry in changes.entries) {
      p.full(entry.key);
      hashes[entry.key] = entry.value == null ? null : blobId(entry.value!);
    }
    for (var attempt = 0; attempt < 3; attempt++) {
      final tip = await snapshot(p, known: base);
      if (hashes.entries.every((e) => tip.files[e.key] == e.value)) return tip;
      for (final name in changes.keys) {
        if (tip.files[name] != base.files[name]) throw Conflict(name, tip);
      }
      final input = {
        'branch': {'repositoryNameWithOwner': p.repo, 'branchName': p.branch},
        'expectedHeadOid': tip.head,
        'message': {'headline': description},
        'fileChanges': {
          'additions': [
            for (final e in changes.entries)
              if (e.value != null)
                {'path': p.full(e.key), 'contents': base64Encode(e.value!)},
          ],
          'deletions': [
            for (final e in changes.entries)
              if (e.value == null && tip.files.containsKey(e.key))
                {'path': p.full(e.key)},
          ],
        },
      };
      final result = await _request(
        'graphql',
        body: {
          'query': r'mutation Save($input: CreateCommitOnBranchInput!) { createCommitOnBranch(input: $input) { commit { oid } } }',
          'variables': {'input': input},
        },
      );
      final sha = result['data']?['createCommitOnBranch']?['commit']?['oid'];
      if (sha != null) {
        final files = {...tip.files};
        for (final e in hashes.entries) {
          if (e.value == null) {
            files.remove(e.key);
          } else {
            files[e.key] = e.value!;
          }
        }
        return Snapshot(sha, files);
      }
      if (await _head(p) == tip.head) {
        final reason = result['errors']?[0]?['message'] as String?;
        if (reason?.contains('Resource not accessible') == true) {
          throw Problem(
            'Проверьте доступ токена к репозиторию и право Contents → Read and write.',
          );
        }
        throw Problem(reason ?? 'Не удалось записать изменения');
      }
    }
    throw Problem('Ветка изменилась во время сохранения. Повторите запись.');
  }

  // Publication checks never receive GitHub credentials.
  Future<Json> status(Project p) async {
    final result = await http
        .get(Uri.parse('${p.site}/_release.json'))
        .timeout(const Duration(seconds: 8));
    if (result.statusCode != 200) throw Problem('Статус сайта недоступен');
    return jsonDecode(utf8.decode(result.bodyBytes));
  }
}
