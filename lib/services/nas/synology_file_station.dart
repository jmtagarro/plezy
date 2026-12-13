import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../utils/abortable_http_request.dart';
import '../../utils/app_logger.dart';
import '../../utils/log_redaction_manager.dart';
import '../../utils/platform_http_client_stub.dart'
    if (dart.library.io) '../../utils/platform_http_client_io.dart'
    as platform;

/// Where a Synology NAS answers, and the DSM account to sign in with.
class SynologyConnection {
  const SynologyConnection({required this.baseUrl, required this.account, required this.password});

  final String baseUrl;
  final String account;
  final String password;

  /// Trims [input] to the form requests are built on. An address without a
  /// scheme gets plain HTTP, and one without a port gets DSM's own.
  static String? normalizeBaseUrl(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed.contains('://') ? trimmed : 'http://$trimmed');
    if (uri == null || uri.host.isEmpty || (uri.scheme != 'http' && uri.scheme != 'https')) return null;
    final port = uri.hasPort
        ? uri.port
        : uri.scheme == 'https'
        ? 5001
        : 5000;
    return Uri(scheme: uri.scheme, host: uri.host, port: port).toString();
  }
}

/// A request File Station refused, with DSM's error code.
class SynologyException implements Exception {
  const SynologyException(this.code, this.operation);

  final int code;
  final String operation;

  /// The sign-in itself was refused, whatever the reason.
  bool get isLoginRefused => operation == 'login';

  /// The account has 2-step verification, which an unattended sign-in cannot
  /// answer.
  bool get needsTwoFactor => isLoginRefused && (code == 403 || code == 404 || code == 406);

  bool get isNotFound => !isLoginRefused && code == 408;

  @override
  String toString() => 'SynologyException($operation: $code)';
}

/// One entry of a folder, by its File Station path.
typedef SynologyEntry = ({String path, String name, bool isFolder});

/// A shared folder, by its File Station path and its path on the NAS's disk.
typedef SynologyShare = ({String path, String realPath});

/// The parts of DSM's File Station API that removing a folder needs.
///
/// Signs in on the first request. Requests go in the body, so neither the
/// password nor a file name ends up in an address that gets logged.
class SynologyFileStation {
  SynologyFileStation(
    this.connection, {
    http.Client? httpClient,
    this.requestTimeout = const Duration(seconds: 15),
    this.deleteTimeout = const Duration(minutes: 2),
    this.deletePollInterval = const Duration(milliseconds: 400),
  }) : _http = httpClient ?? platform.createPlatformClient(connectTimeout: const Duration(seconds: 4)) {
    LogRedactionManager.registerServerUrl(connection.baseUrl);
    LogRedactionManager.registerCustomValue(connection.password);
  }

  static const _session = 'FileStation';

  final SynologyConnection connection;
  final http.Client _http;
  final Duration requestTimeout;
  final Duration deleteTimeout;
  final Duration deletePollInterval;

  String? _sid;

  Future<Map<String, dynamic>> _send(String operation, Map<String, String> fields) async {
    final response = await sendAbortableHttpRequest(
      _http,
      'POST',
      Uri.parse('${connection.baseUrl}/webapi/entry.cgi'),
      body: fields,
      timeout: requestTimeout,
      operation: 'File Station $operation',
      followRedirects: false,
    );
    if (response.statusCode != 200) {
      throw http.ClientException('File Station $operation answered HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) throw const FormatException('File Station answered without an object');
    if (decoded['success'] != true) {
      final error = decoded['error'];
      final details = error is Map ? error['errors'] : null;
      // A file operation wraps the reason for its one path in a generic code.
      final detail = details is List && details.isNotEmpty && details.first is Map ? details.first['code'] : null;
      final code = detail ?? (error is Map ? error['code'] : null);
      throw SynologyException(code is int ? code : 100, operation);
    }
    final data = decoded['data'];
    return data is Map<String, dynamic> ? data : const {};
  }

  /// Signs in, and throws when DSM refuses the account.
  Future<void> login() async {
    final data = await _send('login', {
      'api': 'SYNO.API.Auth',
      'version': '6',
      'method': 'login',
      'account': connection.account,
      'passwd': connection.password,
      'session': _session,
      'format': 'sid',
    });
    final sid = data['sid'];
    if (sid is! String || sid.isEmpty) throw const FormatException('DSM signed in without a session id');
    LogRedactionManager.registerCustomValue(sid);
    _sid = sid;
  }

  Future<void> logout() async {
    final sid = _sid;
    if (sid == null) return;
    _sid = null;
    try {
      await _send('logout', {
        'api': 'SYNO.API.Auth',
        'version': '6',
        'method': 'logout',
        'session': _session,
        '_sid': sid,
      });
    } catch (e) {
      appLogger.d('File Station logout failed', error: e);
    }
  }

  /// Signs out and lets go of the connection.
  Future<void> close() async {
    await logout();
    _http.close();
  }

  Future<Map<String, dynamic>> _call(String operation, String api, String method, Map<String, String> fields) async {
    if (_sid == null) await login();
    return _send(operation, {'api': api, 'version': '2', 'method': method, ...fields, '_sid': _sid!});
  }

  Future<List<SynologyShare>> listShares() async {
    final data = await _call('list shares', 'SYNO.FileStation.List', 'list_share', {
      'additional': jsonEncode(['real_path']),
    });
    final shares = data['shares'];
    if (shares is! List) throw const FormatException('File Station listed no shares');
    return [
      for (final share in shares)
        if (share case {'path': final String path, 'additional': {'real_path': final String realPath}})
          (path: path, realPath: realPath),
    ];
  }

  /// Everything directly inside [folder]. Throws when the answer is not the
  /// whole folder, as what is missing could be a reason to keep it.
  Future<List<SynologyEntry>> list(String folder) async {
    final data = await _call('list', 'SYNO.FileStation.List', 'list', {
      'folder_path': jsonEncode(folder),
      'offset': '0',
      'limit': '0',
    });
    final files = data['files'];
    if (files is! List) throw const FormatException('File Station listed no files');
    final entries = <SynologyEntry>[];
    for (final file in files) {
      if (file case {'path': final String path, 'name': final String name, 'isdir': final bool isFolder}) {
        entries.add((path: path, name: name, isFolder: isFolder));
      } else {
        throw const FormatException('File Station listed an entry without a path');
      }
    }
    final total = data['total'];
    if (total is! int || total != entries.length) {
      throw const FormatException('File Station listed only part of a folder');
    }
    return entries;
  }

  /// Deletes [folder] and everything in it, and completes once it is gone.
  Future<void> deleteFolder(String folder) async {
    final started = await _call('delete', 'SYNO.FileStation.Delete', 'start', {
      'path': jsonEncode([folder]),
      'recursive': 'true',
      'accurate_progress': 'false',
    });
    final taskId = started['taskid'];
    if (taskId is! String) throw const FormatException('File Station started no delete task');
    final waited = Stopwatch()..start();
    while (true) {
      final status = await _call('delete status', 'SYNO.FileStation.Delete', 'status', {'taskid': jsonEncode(taskId)});
      if (status['finished'] == true) break;
      if (waited.elapsed > deleteTimeout) throw TimeoutException('File Station delete did not finish', deleteTimeout);
      await Future<void>.delayed(deletePollInterval);
    }
    // A finished task is not a successful one; only the folder's absence is.
    try {
      await list(folder);
    } on SynologyException catch (e) {
      if (e.isNotFound) return;
      rethrow;
    }
    throw const SynologyException(900, 'delete');
  }
}
