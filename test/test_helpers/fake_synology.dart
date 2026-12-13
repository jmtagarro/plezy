import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plezy/services/nas/synology_file_station.dart';

/// A NAS whose File Station answers the way Synology's API guide documents,
/// over a set of files kept in memory by their path on its disk.
class FakeSynology {
  FakeSynology(Iterable<String> files, {this.shares = const {'/media': '/volume1/media'}}) : files = {...files};

  static const connection = SynologyConnection(baseUrl: 'http://nas.invalid:5000', account: 'plezy', password: 'pw');

  final Set<String> files;
  final Map<String, String> shares;

  /// Folders deleted, by File Station path.
  final List<String> deleted = [];

  /// Error code the sign-in is refused with.
  int? loginError;

  /// Whether a delete task finishes without deleting anything.
  bool deletesNothing = false;

  /// Reported on top of the entries a listing holds.
  int unlistedEntries = 0;

  final List<Uri> requested = [];

  SynologyFileStation open([SynologyConnection connection = connection]) =>
      SynologyFileStation(connection, httpClient: MockClient(_answer), deletePollInterval: Duration.zero);

  String? _realPath(String path) {
    for (final MapEntry(key: share, value: real) in shares.entries) {
      if (path == share || path.startsWith('$share/')) return '$real${path.substring(share.length)}';
    }
    return null;
  }

  Future<http.Response> _answer(http.Request request) async {
    requested.add(request.url);
    final fields = request.bodyFields;
    http.Response ok(Map<String, Object?> data) =>
        http.Response.bytes(utf8.encode(jsonEncode({'success': true, 'data': data})), 200);
    http.Response fail(int code, [int? detail]) => http.Response(
      jsonEncode({
        'success': false,
        'error': {
          'code': code,
          if (detail != null)
            'errors': [
              {'code': detail},
            ],
        },
      }),
      200,
    );
    if (fields['api'] == 'SYNO.API.Auth') {
      if (fields['method'] == 'logout') return ok({});
      return loginError != null || fields['passwd'] != 'pw' ? fail(loginError ?? 400) : ok({'sid': 'session-1'});
    }
    if (fields['_sid'] != 'session-1') return fail(119);
    switch ((fields['api'], fields['method'])) {
      case ('SYNO.FileStation.List', 'list_share'):
        return ok({
          'shares': [
            for (final MapEntry(key: share, value: real) in shares.entries)
              {
                'path': share,
                'isdir': true,
                'additional': {'real_path': real},
              },
          ],
        });
      case ('SYNO.FileStation.List', 'list'):
        final folder = jsonDecode(fields['folder_path']!) as String;
        final prefix = '${_realPath(folder)}/';
        final entries = <String, bool>{
          for (final file in files.where((file) => file.startsWith(prefix)))
            file.substring(prefix.length).split('/').first: file.substring(prefix.length).contains('/'),
        };
        if (entries.isEmpty) return fail(400, 408);
        return ok({
          'total': entries.length + unlistedEntries,
          'offset': 0,
          'files': [
            for (final MapEntry(key: name, value: isFolder) in entries.entries)
              {'path': '$folder/$name', 'name': name, 'isdir': isFolder},
          ],
        });
      case ('SYNO.FileStation.Delete', 'start'):
        final folder = (jsonDecode(fields['path']!) as List).single as String;
        deleted.add(folder);
        if (!deletesNothing) files.removeWhere((file) => file.startsWith('${_realPath(folder)}/'));
        return ok({'taskid': 'task-1'});
      case ('SYNO.FileStation.Delete', 'status'):
        return ok({'finished': jsonDecode(fields['taskid']!) == 'task-1'});
      default:
        return fail(103);
    }
  }
}
