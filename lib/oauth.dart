import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'repository.dart';

/// Public registration for the device authorization grant. No client secret.
const clientId = 'Ov23li0X62cSSKmrJ96d';
final verificationUri = Uri.https('github.com', '/login/device');

int? _seconds(Object? v) => v is int
    ? v
    : v is String
    ? int.tryParse(v)
    : null;

bool retryableLoginError(Object e) =>
    e is TimeoutException ||
    e is SocketException ||
    e is HttpException ||
    e is http.ClientException ||
    e is ServiceUnavailable;

/// Do not include exceptions, request bodies or server payloads in the UI.
String loginError(Object e, String host) {
  if (e is Problem) return e.message;
  if (e is TlsException) {
    return 'Не удалось установить защищённое соединение с $host. Проверьте дату и время на устройстве.';
  }
  if (e is TimeoutException) return 'Истекло время ожидания ответа от $host.';
  if (e is FormatException) return 'Получен неожиданный ответ от $host.';
  if (retryableLoginError(e)) {
    return 'Нет соединения с $host. Проверьте сеть или VPN.';
  }
  return 'Не удалось обработать ответ от $host. Повторите попытку.';
}

class DeviceCode {
  final String code;
  final String _device;
  final DateTime expires;
  final Duration interval;
  DeviceCode(this.code, this._device, this.expires, this.interval);
}

class Access {
  final String token;
  final String? refresh;
  final DateTime? expires;
  Access(this.token, {this.refresh, this.expires});
  factory Access.read(Json data) => Access(
    data['token'],
    refresh: data['refresh'],
    expires: DateTime.tryParse(data['expires'] ?? ''),
  );
  Json toJson() => {
    'token': token,
    if (refresh != null) 'refresh': refresh,
    if (expires != null) 'expires': expires!.toUtc().toIso8601String(),
  };
}

/// One object per login attempt or active account.
class OAuth {
  final http.Client _client;
  final Future<void> Function(Duration) _wait;
  final DateTime Function() _now;
  final Future<void> Function()? waitForApp;
  final void Function(String)? onStatus;
  bool _closed = false;
  OAuth({
    this.waitForApp,
    this.onStatus,
    http.Client? transport,
    Future<void> Function(Duration)? wait,
    DateTime Function()? now,
  }) : _client = transport ?? http.Client(),
       _wait = wait ?? Future<void>.delayed,
       _now = now ?? DateTime.now;

  void close() {
    _closed = true;
    _client.close();
  }

  Future<Json> _post(String path, Map<String, String> params) async {
    if (_closed) throw Problem('Вход отменён');
    final request =
        http.Request('POST', Uri.https('github.com', '/login/$path'))
          ..followRedirects = false
          ..persistentConnection = false
          ..headers.addAll({
            'Accept': 'application/json',
            'User-Agent': 'Quillbase',
          })
          ..bodyFields = {'client_id': clientId, ...params};
    final res = await _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 20));
    if (_closed) throw Problem('Вход отменён');
    if (ServiceUnavailable.matches(res.statusCode) && res.statusCode != 429) {
      throw ServiceUnavailable(res.statusCode, res.headers);
    }
    if (![200, 400, 403, 429].contains(res.statusCode)) {
      throw Problem('Ошибка входа на github.com (HTTP ${res.statusCode}).');
    }
    final Object? result;
    try {
      result = jsonDecode(utf8.decode(res.bodyBytes));
    } on FormatException {
      if (res.statusCode != 429) rethrow;
      throw ServiceUnavailable(429, res.headers);
    }
    if (result is! Json) throw const FormatException();
    if (res.statusCode == 429 && result['error'] == null) {
      throw ServiceUnavailable(429, res.headers);
    }
    switch (result['error']) {
      case 'access_denied':
        throw Problem('Вы отклонили вход в GitHub.');
      case 'incorrect_device_code':
        throw Problem('GitHub больше не принимает этот код. Запросите новый.');
      case 'expired_token':
        throw Problem('Срок действия кода истёк. Запросите новый.');
      case 'bad_refresh_token':
        throw Problem('Сеанс истёк. Войдите в GitHub заново.');
      case 'device_flow_disabled':
        throw Problem('В настройках приложения GitHub выключен Device Flow.');
      case 'authorization_pending':
      case 'slow_down':
        return result;
      case null:
        if (res.statusCode != 200) {
          throw Problem(
            'GitHub отклонил запрос входа (HTTP ${res.statusCode}).',
          );
        }
        return result;
      default:
        throw Problem('GitHub не подтвердил вход. Повторите попытку.');
    }
  }

  Future<DeviceCode> start({bool privateRepos = false}) async {
    final data = await _post('device/code', {
      'scope': privateRepos ? 'repo' : 'public_repo',
    });
    if (data['verification_uri'] != verificationUri.toString() ||
        data['user_code'] is! String ||
        data['device_code'] is! String) {
      throw Problem('GitHub вернул некорректный адрес подтверждения.');
    }
    final ttl = _seconds(data['expires_in']);
    if (ttl == null || ttl <= 0) throw const FormatException();
    return DeviceCode(
      data['user_code'],
      data['device_code'],
      _now().add(Duration(seconds: ttl)),
      Duration(seconds: max(1, _seconds(data['interval']) ?? 5)),
    );
  }

  Access _access(Json data) {
    final token = data['access_token'];
    if (token is! String || token.isEmpty) {
      throw Problem('Войдите в GitHub заново.');
    }
    final ttl = _seconds(data['expires_in']);
    return Access(
      token,
      refresh: data['refresh_token'],
      expires: ttl == null ? null : _now().add(Duration(seconds: ttl)),
    );
  }

  Future<Access> authorize(DeviceCode code) async {
    var interval = code.interval.inSeconds;
    var delay = interval;
    while (!_closed && _now().isBefore(code.expires)) {
      final left = code.expires.difference(_now());
      final next = Duration(seconds: delay);
      await _wait(next > left ? left : next);
      if (_closed) break;
      await waitForApp?.call();
      if (_closed || !_now().isBefore(code.expires)) break;
      final Json data;
      try {
        data = await _post('oauth/access_token', {
          'device_code': code._device,
          'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
        });
      } catch (e) {
        if (_closed || !retryableLoginError(e)) rethrow;
        // A suspended mobile connection must not invalidate an active code.
        delay = max(interval, min(60, delay * 2));
        if (e is ServiceUnavailable) delay = max(delay, e.retryAfter);
        onStatus?.call(
          'Нет ответа от github.com. Повторим автоматически через $delay с.',
        );
        continue;
      }
      if (data['error'] == 'slow_down') {
        interval = max(interval + 5, _seconds(data['interval']) ?? 0);
      } else if (data['error'] != 'authorization_pending') {
        return _access(data);
      }
      delay = interval;
      onStatus?.call('Ожидаем подтверждения в браузере');
    }
    throw Problem(
      _closed ? 'Вход отменён' : 'Срок действия кода истёк. Запросите новый.',
    );
  }

  /// The device code has been redeemed. Retry only the read-only profile GET.
  Future<String> profile(Github github) async {
    for (var n = 0; ; n++) {
      if (_closed) throw Problem('Вход отменён');
      await waitForApp?.call();
      if (_closed) throw Problem('Вход отменён');
      try {
        return await github.login();
      } catch (e) {
        if (_closed || n >= 2 || !retryableLoginError(e)) rethrow;
        final delay = max(2 << n, e is ServiceUnavailable ? e.retryAfter : 0);
        if (delay > 10) rethrow;
        onStatus?.call(
          'Ждём ответ от api.github.com. Повторим через $delay с.',
        );
        await _wait(Duration(seconds: delay));
      }
    }
  }

  Future<Access> rotate(String refresh) async => _access(
    await _post('oauth/access_token', {
      'grant_type': 'refresh_token',
      'refresh_token': refresh,
    }),
  );
}

/// Concurrent requests share a refresh, since GitHub rotates the refresh token.
class Session {
  Access _access;
  final Future<void> Function(Access) persist;
  final OAuth _oauth;
  Future<String>? _renewing;
  bool _closed = false;
  Session(this._access, this.persist, {OAuth? oauth})
    : _oauth = oauth ?? OAuth();

  Future<String> token() async {
    if (_closed) throw Problem('Сеанс завершён.');
    final expiry = _access.expires;
    if (expiry == null ||
        DateTime.now().add(const Duration(minutes: 2)).isBefore(expiry)) {
      return _access.token;
    }
    final refresh = _access.refresh;
    if (refresh == null) throw Problem('Сеанс истёк. Войдите в GitHub заново.');
    return _renewing ??= _renew(refresh).whenComplete(() => _renewing = null);
  }

  Future<String> _renew(String value) async {
    final next = await _oauth.rotate(value);
    if (_closed) throw Problem('Сеанс завершён.');
    _access = next;
    await persist(next);
    return next.token;
  }

  Future<void> close() async {
    _closed = true;
    _oauth.close();
    try {
      await _renewing;
    } catch (_) {}
  }
}
