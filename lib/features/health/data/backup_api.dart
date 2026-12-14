import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

typedef AccountSession = ({String email, String token});

class BackupApi {
  const BackupApi();

  static const _address = String.fromEnvironment('ANVIA_BACKUP_URL');
  static Uri? get endpoint {
    final uri = Uri.tryParse(_address);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    if (uri.scheme == 'https' ||
        (kDebugMode &&
            uri.scheme == 'http' &&
            const {'127.0.0.1', 'localhost', '10.0.2.2'}.contains(uri.host))) {
      return uri;
    }
    return null;
  }

  Future<AccountSession> authenticate(
    String email,
    String password, {
    bool register = false,
  }) async {
    if (register) {
      await _request(
        'POST',
        '/v1/accounts',
        body: {'email': email, 'password': password},
      );
    }
    final result = await _request(
      'POST',
      '/v1/sessions',
      authorization: 'Basic ${base64Encode(utf8.encode('$email:$password'))}',
    );
    final token = result['token'];
    final accountEmail = result['email'];
    if (token is! String || token.isEmpty || accountEmail is! String) {
      throw const BackupException('Сервер не подтвердил вход.');
    }
    return (email: accountEmail, token: token);
  }

  Future<void> signOut(AccountSession session) async {
    await _request(
      'DELETE',
      '/v1/sessions/current',
      authorization: 'Bearer ${session.token}',
    );
  }

  Future<String> save(
    AccountSession session,
    Map<String, Object?> snapshot, {
    required String? revision,
  }) async {
    final result = await _request(
      'PUT',
      '/v1/backup',
      authorization: 'Bearer ${session.token}',
      timeout: const Duration(seconds: 8),
      body: {...snapshot, 'ifRevision': revision},
    );
    return result['revision'] as String;
  }

  Future<Map<String, Object?>?> restore(AccountSession session) async {
    try {
      return await _request(
        'GET',
        '/v1/backup',
        authorization: 'Bearer ${session.token}',
        timeout: const Duration(seconds: 8),
      );
    } on BackupException catch (error) {
      if (error.status == 404) return null;
      rethrow;
    }
  }

  Future<Map<String, Object?>> _request(
    String method,
    String path, {
    Map<String, Object?>? body,
    String? authorization,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final base = endpoint;
    if (base == null) {
      throw const BackupException('Сервер резервных копий не настроен.');
    }
    final client = http.Client();
    try {
      final request = http.Request(method, base.resolve(path))
        ..followRedirects = false;
      if (authorization != null) {
        request.headers['Authorization'] = authorization;
      }
      if (body != null) {
        request.headers['Content-Type'] = 'application/json; charset=utf-8';
        request.bodyBytes = utf8.encode(jsonEncode(body));
      }
      final response = await (() async {
        final streamed = await client.send(request);
        final bytes = <int>[];
        await for (final chunk in streamed.stream) {
          if (bytes.length + chunk.length > 10 * 1024 * 1024) {
            throw const BackupException('Резервная копия слишком большая.');
          }
          bytes.addAll(chunk);
        }
        return http.Response.bytes(bytes, streamed.statusCode);
      })().timeout(timeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final json = jsonDecode(utf8.decode(response.bodyBytes));
        if (json is Map<String, Object?>) return json;
      }
      throw BackupException(switch (response.statusCode) {
        400 =>
          'Проверьте почту и пароль. Пароль должен содержать от 12 символов.',
        401 =>
          path == '/v1/sessions'
              ? 'Неверная почта или пароль.'
              : 'Войдите в аккаунт снова.',
        404 => 'На сервере пока нет резервной копии.',
        409 =>
          path == '/v1/accounts' ? 'Аккаунт с такой почтой уже существует.' : 'Копия изменилась на другом устройстве. Повторите синхронизацию.',
        413 => 'Резервная копия слишком большая.',
        _ => 'Сервер не смог обработать запрос. Попробуйте позже.',
      }, status: response.statusCode);
    } finally {
      client.close();
    }
  }
}

class BackupException implements Exception {
  const BackupException(this.message, {this.status});
  final String message;
  final int? status;
}
