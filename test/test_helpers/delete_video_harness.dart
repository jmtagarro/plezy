import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/ids.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_server_client.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/media/server_capabilities.dart';
import 'package:plezy/models/transcode_quality_preset.dart';
import 'package:plezy/mpv/player/player_base.dart';
import 'package:plezy/providers/account_preferences_controller.dart';
import 'package:plezy/providers/companion_remote_provider.dart';
import 'package:plezy/providers/multi_server_provider.dart';
import 'package:plezy/providers/playback_state_provider.dart';
import 'package:plezy/providers/shader_provider.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/media_part.dart';
import 'package:plezy/media/media_version.dart';
import 'package:plezy/screens/video_player/player_sequence_link.dart';
import 'package:plezy/utils/platform_detector.dart';
import 'package:plezy/screens/video_player_screen.dart';
import 'package:plezy/services/download_storage_service.dart';
import 'package:plezy/services/music/music_playback_service.dart';
import 'package:plezy/services/offline_watch_sync_service.dart';
import 'package:plezy/services/playback_coordinator.dart';
import 'package:plezy/services/playback_initialization_types.dart';
import 'package:plezy/services/playback_launch_observer.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/utils/video_player_navigation.dart';
import 'package:plezy/watch_together/providers/watch_together_provider.dart';
import 'package:provider/provider.dart';

import 'hdr_startup.dart';
import 'io_fakes.dart';
import 'media_items.dart';
import 'mock_player_channels.dart';
import 'multi_server_fixtures.dart';
import 'playback_report_fakes.dart';
import 'pump.dart';
import 'stub_music_playback_service.dart';
import 'theme.dart';

/// An item backed by one file of its own.
MediaItem deletableItem(String id) => testMediaItem(
  id: id,
  serverId: 'srv-1',
  title: id,
  backend: MediaBackend.jellyfin,
  mediaVersions: [
    MediaVersion(
      id: 'v-$id',
      parts: [MediaPart(id: 'p-$id', file: '/clips/$id/$id.mp4')],
    ),
  ],
);

/// Runs the real player screen on a desktop over a mocked mpv that plays
/// whatever it is given, and hands it to [body]. One test per file: a second
/// screen in the same isolate never reaches `initialize` (see
/// [installHdrStartupHarness]).
Future<void> runDeleteVideoPlayer(
  WidgetTester tester, {
  required MediaItem item,
  PlayerSequenceLink? link,
  PlaybackStateProvider? queue,
  required Future<void> Function(GlobalKey<VideoPlayerScreenState> key, DeletingClient client, List<String> loaded)
  body,
}) async {
  LocaleSettings.setLocaleSync(AppLocale.en);
  await tester.runAsync(() => initializeDateFormatting('en'));
  final tmpRoot = Directory.systemTemp.createTempSync('delete_video_test_');
  final previousPathProvider = PathProviderPlatform.instance;
  PathProviderPlatform.instance = FakePathProvider(tmpRoot);
  await installHdrStartupHarness();
  DownloadStorageService.resetForTesting();
  await tester.runAsync(() => DownloadStorageService.instance.initialize(SettingsService.instance));
  PlatformDetector.debugSetIsDesktopOSOverride(true);
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  final client = DeletingClient();
  final multi = testMultiServer(clients: [client]);
  final offlineWatch = OfflineWatchSyncService(database: db, serverManager: multi.manager);
  final accountPreferences = AccountPreferencesController();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const windowChannel = MethodChannel('window_manager');
  const mediaControlMethods = MethodChannel('com.edde746.os_media_controls/methods');
  const mediaControlEvents = MethodChannel('com.edde746.os_media_controls/events');
  messenger.setMockMethodCallHandler(windowChannel, (call) async => call.method.startsWith('is') ? false : null);
  messenger.setMockMethodCallHandler(mediaControlMethods, (call) async => null);
  messenger.setMockMethodCallHandler(mediaControlEvents, (call) async => null);
  messenger.setMockMessageHandler(_wakelockToggleChannel, (message) async => _wakelockCodec.encodeMessage(<Object?>[]));
  tester.view.physicalSize = const Size(1200, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(() async {
    messenger.setMockMethodCallHandler(windowChannel, null);
    messenger.setMockMethodCallHandler(mediaControlMethods, null);
    messenger.setMockMethodCallHandler(mediaControlEvents, null);
    messenger.setMockMessageHandler(_wakelockToggleChannel, null);
    tester.view.reset();
    offlineWatch.dispose();
    accountPreferences.dispose();
    PlatformDetector.debugSetIsDesktopOSOverride(null);
    DownloadStorageService.resetForTesting();
    SettingsService.resetForTesting();
    PathProviderPlatform.instance = previousPathProvider;
    tmpRoot.deleteSync(recursive: true);
    await db.close();
  });

  final navigator = GlobalKey<NavigatorState>();
  final key = GlobalKey<VideoPlayerScreenState>();
  final loaded = <String>[];
  await withMockPlayerChannels(
    methodChannelName: 'com.plezy/mpv_player',
    eventChannelName: 'com.plezy/mpv_player/events',
    methodHandler: (call) async {
      if (call.method == 'initialize') return true;
      if (call.method != 'command') return null;
      final args = (call.arguments as Map?)?['args'];
      if (args is! List || args.isEmpty || args.first != 'loadfile') return null;
      loaded.add((args[1] as String).split('/').last);
      final player = key.currentState!.player! as PlayerBase;
      player.handlePlayerEvent('start-file', {'sourceId': loaded.length});
      player.handlePlayerEvent('file-loaded', {'sourceId': loaded.length});
      player.handlePlayerEvent('playback-restart', {'sourceId': loaded.length, 'positionSeconds': 0.0});
      return null;
    },
    testBody: () async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => queue ?? PlaybackStateProvider()),
            ChangeNotifierProvider<MultiServerProvider>.value(value: multi.provider),
            ChangeNotifierProvider<OfflineWatchSyncService>.value(value: offlineWatch),
            ChangeNotifierProvider<AccountPreferencesController>.value(value: accountPreferences),
            ChangeNotifierProvider(create: (_) => CompanionRemoteProvider()),
            ChangeNotifierProvider(create: (_) => WatchTogetherProvider()),
            ChangeNotifierProvider(create: (_) => ShaderProvider()),
            ChangeNotifierProvider<MusicPlaybackService>(create: (_) => StubMusicPlaybackService()),
            Provider<AppDatabase>.value(value: db),
          ],
          child: MaterialApp(
            theme: ThemeData(extensions: const [testMonoTokens]),
            navigatorKey: navigator,
            home: const Scaffold(body: Text('Browse')),
          ),
        ),
      );
      unawaited(
        VideoPlayerRoute(
          builder: (_) => VideoPlayerScreen(
            key: key,
            metadata: item,
            selectedQualityPreset: TranscodeQualityPreset.original,
            launchObserver: PlaybackLaunchObserver(isCurrent: () => true),
            sequenceLink: link,
          ),
        ).push(navigator.currentState!),
      );
      await pumpUntil(tester, () => loaded.isNotEmpty, describe: () => 'nothing was played');
      await tester.pump(const Duration(milliseconds: 500));

      await body(key, client, loaded);

      var shutdownDone = false;
      final shutdown = PlaybackCoordinator.instance.shutdownVideo().whenComplete(() => shutdownDone = true);
      await pumpUntil(tester, () => shutdownDone);
      await shutdown;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    },
  );
}

const _wakelockToggleChannel = 'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';

/// The wakelock plugin's pigeon codec: its messages ride custom type ids
/// wrapping a plain list of fields.
const _wakelockCodec = _PigeonListCodec();

class _PigeonListCodec extends StandardMessageCodec {
  const _PigeonListCodec();

  @override
  Object? readValueOfType(int type, ReadBuffer buffer) =>
      type >= 128 ? readValue(buffer) : super.readValueOfType(type, buffer);
}

/// Streams anything, and records what it is asked to delete.
class DeletingClient with PlaybackReportRecorder implements MediaServerClient {
  @override
  ServerId get serverId => ServerId('srv-1');
  @override
  String get serverName => 'Server';
  @override
  MediaBackend get backend => MediaBackend.jellyfin;
  @override
  ServerCapabilities get capabilities => ServerCapabilities.jellyfin;
  @override
  double get watchedThreshold => 0.9;
  @override
  bool get marksWatchedOnPlaybackStopped => true;
  @override
  Map<String, String> get streamHeaders => const {};

  @override
  Future<PlaybackInitializationResult> getPlaybackInitialization(PlaybackInitializationOptions options) async =>
      PlaybackInitializationResult(
        availableVersions: const [],
        videoUrl: 'https://example.invalid/${options.metadata.id}',
      );

  @override
  Future<PlaybackExtras> fetchPlaybackExtras(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
    bool forceRefresh = false,
  }) async => PlaybackExtras(chapters: const [], markers: const []);

  @override
  Future<PlaybackExtras?> fetchPlaybackExtrasFromCacheOnly(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
  }) async => null;

  @override
  Future<void> onPlaybackReport(PlaybackReportCall call) async {}

  final List<String> deleted = [];

  @override
  Future<bool> deleteMediaItem(MediaItem item) async {
    deleted.add(item.id);
    return true;
  }

  @override
  Future<MediaItem?> fetchItem(String id) async => deletableItem(id);

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
