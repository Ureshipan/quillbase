import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'repository.dart';

/// Local files are scoped to a GitHub account. Tokens never go into the cache.
class Store {
  final Directory directory;
  Store(this.directory);

  static Future<Store> open(String login) async {
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}/quillbase/${sha256.convert(utf8.encode(login))}',
    );
    await dir.create(recursive: true);
    return Store(dir);
  }

  File _entry(String key) =>
      File('${directory.path}/${sha256.convert(utf8.encode(key))}');
  void write(String key, Json? data) {
    final file = _entry(key);
    if (data == null) {
      if (file.existsSync()) file.deleteSync();
      return;
    }
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(data), flush: true);
    tmp.renameSync(file.path);
  }

  Json? read(String key) {
    final f = _entry(key);
    return f.existsSync() ? jsonDecode(f.readAsStringSync()) : null;
  }

  Future<Uint8List> blob(Project project, String sha, Github github) async {
    final file = _entry('blob/$sha');
    if (await file.exists()) {
      final cached = await file.readAsBytes();
      if (blobId(cached) == sha) return cached;
    }
    final bytes = await github.bytes(project, sha);
    await file.writeAsBytes(bytes);
    return bytes;
  }

  Future<String> text(Project project, String sha, Github github) async =>
      utf8.decode(await blob(project, sha, github));
  String cacheUpload(Uint8List bytes) {
    final id = blobId(bytes);
    _entry('blob/$id').writeAsBytesSync(bytes, flush: true);
    return id;
  }

  List<Project> projects() {
    final items = read('projects')?['items'] as List? ?? [];
    return [for (final j in items) Project.from(j, j['repository'])];
  }

  void setProjects(List<Project> items) =>
      write('projects', {'items': items.map((e) => e.toJson()).toList()});
}
