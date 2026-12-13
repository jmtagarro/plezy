import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/media/ids.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/models/plex/plex_config.dart';
import 'package:plezy/services/nas/containing_folder.dart';
import 'package:plezy/services/nas/synology_connection_store.dart';
import 'package:plezy/services/plex_api_cache.dart';
import 'package:plezy/services/plex_client.dart';
import 'package:plezy/services/video_deletion.dart';
import 'package:plezy/utils/deletion_notifier.dart';

import '../test_helpers/backend_client_fixtures.dart';
import '../test_helpers/fake_synology.dart';
import '../test_helpers/media_items.dart';
import '../test_helpers/prefs.dart';

const _video = '/volume1/media/clips/Beach/beach.mp4';
const _thumb = '/volume1/media/clips/Beach/thumb.jpg';
const _other = '/volume1/media/clips/Other/other.mp4';

void main() {
  late FakeSynology nas;
  late List<String> plexDeleted;
  late bool allowDeletion;
  late int deleteStatus;
  late bool librariesNameFolders;
  final clip = testMediaItem(id: 'clip', kind: MediaKind.clip, backend: MediaBackend.plex, serverId: 'plex-1');

  setUp(() async {
    resetSharedPreferencesForTest();
    nas = FakeSynology([_video, _thumb, _other]);
    plexDeleted = [];
    allowDeletion = true;
    deleteStatus = 200;
    librariesNameFolders = true;
    await const SynologyConnectionStore().save(FakeSynology.connection);
  });

  PlexClient plex() {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    PlexApiCache.initialize(db);
    http.Response container(Map<String, Object?> body) =>
        http.Response(jsonEncode({'MediaContainer': body}), 200, headers: {'content-type': 'application/json'});
    final client = testPlexClient(
      config: PlexConfig(
        baseUrl: 'https://plex.example.com',
        token: 'token',
        clientIdentifier: 'client-id',
        product: 'Plezy',
        version: '1',
      ),
      serverId: ServerId('plex-1'),
      httpClient: MockClient((request) async {
        if (request.method == 'DELETE') {
          if (deleteStatus == 200) {
            plexDeleted.add(request.url.path);
            nas.files.remove(_video);
          }
          return http.Response('', deleteStatus);
        }
        return switch (request.url.path) {
          '/' => container({'size': 0, if (allowDeletion) 'allowMediaDeletion': true}),
          '/library/sections' => container({
            'Directory': [
              {
                'key': '1',
                'title': 'Clips',
                if (librariesNameFolders)
                  'Location': [
                    {'id': 1, 'path': '/volume1/media/clips'},
                  ],
              },
            ],
          }),
          '/library/metadata/clip' => container({
            'size': 1,
            'Metadata': [
              {
                'ratingKey': 'clip',
                'key': '/library/metadata/clip',
                'type': 'clip',
                'title': 'Beach',
                'Media': [
                  {
                    'id': 1,
                    'Part': [
                      {'id': 1, 'key': '/library/parts/1/beach.mp4', 'file': _video},
                    ],
                  },
                ],
              },
            ],
          }),
          _ => http.Response('not found', 404),
        };
      }),
    );
    addTearDown(() async {
      client.close();
      await db.close();
    });
    return client;
  }

  Future<(VideoDeletePlan, VideoDeleteOutcome)> delete({bool? withFolder}) async {
    final client = plex();
    final deletion = VideoDeletion(openNas: nas.open);
    final plan = await deletion.plan(item: clip, client: client);
    final outcome = await deletion.run(
      item: clip,
      client: client,
      plan: plan,
      withFolder: withFolder ?? plan.removesFolder,
    );
    return (plan, outcome);
  }

  test('deletes the video through the server and its folder through the NAS', () async {
    final events = <String>[];
    final subscription = DeletionNotifier().stream.listen((event) => events.add(event.itemId));
    addTearDown(subscription.cancel);
    final (plan, outcome) = await delete();
    expect(plan.needsReading, isFalse);
    expect(outcome, VideoDeleteOutcome.deletedWithFolder);
    expect(plexDeleted, ['/library/metadata/clip']);
    expect(nas.files, {_other});
    await Future<void>.delayed(Duration.zero);
    expect(events, ['clip']);
  });

  test('a folder with another video stays', () async {
    nas.files.add('/volume1/media/clips/Beach/second.mp4');
    final (plan, outcome) = await delete();
    expect(plan.folder.keepReason, FolderKeepReason.otherVideos);
    expect(outcome, VideoDeleteOutcome.deleted);
    expect(nas.deleted, isEmpty);
  });

  test('nothing is deleted when the server refuses', () async {
    deleteStatus = 500;
    final (plan, outcome) = await delete();
    expect(plan.removesFolder, isTrue);
    expect(outcome, VideoDeleteOutcome.failed);
    expect(nas.deleted, isEmpty);
    expect(nas.files, {_video, _thumb, _other});
  });

  test('a server with deletion switched off is not asked to delete', () async {
    allowDeletion = false;
    final (plan, outcome) = await delete();
    expect(plan.allowed, isFalse);
    expect(outcome, VideoDeleteOutcome.failed);
    expect(plexDeleted, isEmpty);
  });

  test('the folder stays when a library does not name its folders', () async {
    librariesNameFolders = false;
    final (plan, _) = await delete();
    expect(plan.folder.keepReason, FolderKeepReason.checkFailed);
    expect(plan.needsReading, isTrue);
    expect(nas.deleted, isEmpty);
  });

  test('without a NAS only the video is deleted', () async {
    await const SynologyConnectionStore().clear();
    final (plan, outcome) = await delete();
    expect(plan.folder.keepReason, FolderKeepReason.notConnected);
    expect(plan.needsReading, isTrue);
    expect(outcome, VideoDeleteOutcome.deleted);
  });

  test('says so when the folder could not be removed', () async {
    nas.deletesNothing = true;
    final (_, outcome) = await delete();
    expect(outcome, VideoDeleteOutcome.folderLeft);
    expect(nas.files, contains(_thumb));
  });
}
