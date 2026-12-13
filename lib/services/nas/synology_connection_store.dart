import 'dart:convert';

import '../../utils/serial_future_queue.dart';
import '../base_shared_preferences_service.dart';
import '../credential_vault.dart';
import '../sensitive_prefs.dart';
import 'synology_file_station.dart';

/// Keeps the NAS connection on this device. The password goes through
/// [CredentialVault], like every other credential the app stores.
class SynologyConnectionStore {
  const SynologyConnectionStore();

  static final SerialFutureQueue _persistence = SerialFutureQueue();

  Future<SynologyConnection?> load() => _persistence.run(() async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    final raw = readTolerantString(prefs, synologyConnectionPref);
    if (raw == null) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (decoded case {'url': final String url, 'account': final String account, 'password': final String stored}) {
      final password = await CredentialVault.reveal(stored);
      if (password == null) return null;
      return SynologyConnection(baseUrl: url, account: account, password: password);
    }
    return null;
  });

  Future<void> save(SynologyConnection connection) => _persistence.run(() async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    await prefs.setString(
      synologyConnectionPref,
      jsonEncode({
        'url': connection.baseUrl,
        'account': connection.account,
        'password': await CredentialVault.protect(connection.password),
      }),
    );
  });

  Future<void> clear() => _persistence.run(() async {
    final prefs = await BaseSharedPreferencesService.sharedCache();
    await prefs.remove(synologyConnectionPref);
  });
}
