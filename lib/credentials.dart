import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keep the Linux keyring operation in a separate process. Some libsecret
/// backends abort the native plugin when no session bus or collection exists.
class Credentials {
  static const _platform = FlutterSecureStorage();
  static const _tool = '/usr/bin/secret-tool';
  static const _attributes = [
    'application',
    'app.quillbase.quillbase',
    'key',
    'account',
  ];

  Future<String?> read() async {
    if (!Platform.isLinux) return _platform.read(key: 'account');
    final result = await Process.run(_tool, ['lookup', ..._attributes]);
    if (result.exitCode == 0) return (result.stdout as String).trim();
    if (result.exitCode == 1 && result.stderr.toString().isEmpty) return null;
    throw StateError('Secret Service unavailable');
  }

  Future<void> write(String value) async {
    if (!Platform.isLinux) return _platform.write(key: 'account', value: value);
    final process = await Process.start(_tool, [
      'store',
      '--label=Quillbase · GitHub',
      ..._attributes,
    ]);
    // Keep credentials out of process arguments and environment variables.
    final streams = Future.wait([
      process.stdout.drain<void>(),
      process.stderr.drain<void>(),
    ]);
    process.stdin.add(utf8.encode(value));
    await process.stdin.close();
    await streams;
    if (await process.exitCode != 0) {
      throw StateError('Cannot store credentials');
    }
  }

  Future<void> delete() async {
    if (!Platform.isLinux) return _platform.delete(key: 'account');
    final result = await Process.run(_tool, ['clear', ..._attributes]);
    if (result.exitCode != 0) throw StateError('Cannot clear credentials');
  }
}
