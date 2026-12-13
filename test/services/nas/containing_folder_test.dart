import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/nas/containing_folder.dart';
import 'package:plezy/services/nas/synology_connection_store.dart';
import 'package:plezy/services/nas/synology_file_station.dart';
import 'package:plezy/services/base_shared_preferences_service.dart';
import 'package:plezy/services/sensitive_prefs.dart';

import '../../test_helpers/fake_synology.dart';
import '../../test_helpers/prefs.dart';

const _library = '/volume1/media/clips';
const _video = '$_library/Beach/beach.mp4';

void main() {
  Future<ContainingFolder> find(
    FakeSynology nas, {
    Set<String> videoFiles = const {_video},
    List<String> libraryRoots = const [_library],
  }) => findContainingFolder(nas: nas.open(), videoFiles: videoFiles, libraryRoots: libraryRoots);

  group('the folder goes with its video', () {
    test('when the video is the only one', () async {
      final folder = await find(
        FakeSynology([_video, '$_library/Beach/thumb.jpg', '$_library/Beach/info.nfo', '$_library/Other/other.mp4']),
      );
      expect(folder.path, '/media/clips/Beach');
      expect(folder.name, 'Beach');
      expect(folder.otherFiles, 2);
      expect(folder.photos, 1);
      expect(folder.isAlbum, isFalse);
    });

    for (final sample in ['sample.mkv', 'beach-SAMPLE.avi', 'Beach.Sample.mp4', 'Sample/beach-sample.mkv']) {
      test('when the only other video is $sample', () async {
        expect((await find(FakeSynology([_video, '$_library/Beach/$sample']))).isRemovable, isTrue);
      });
    }

    test('when the video is in several files of that folder', () async {
      const parts = {'$_library/Beach/beach-cd1.avi', '$_library/Beach/beach-cd2.avi'};
      expect((await find(FakeSynology(parts), videoFiles: parts)).isRemovable, isTrue);
    });

    test('and names with spaces, brackets and accents are found', () async {
      const video = '$_library/Día [1080p] & más/vídeo 1.mkv';
      final folder = await find(FakeSynology([video]), videoFiles: {video});
      expect(folder.path, '/media/clips/Día [1080p] & más');
    });
  });

  group('the folder stays', () {
    Future<void> expectKept(Future<ContainingFolder> folder, FolderKeepReason reason) async {
      final found = await folder;
      expect(found.keepReason, reason);
      expect(found.isRemovable, isFalse);
    }

    test(
      'when it has another video',
      () => expectKept(find(FakeSynology([_video, '$_library/Beach/second.MP4'])), FolderKeepReason.otherVideos),
    );

    test(
      'when it has a sample and another video',
      () => expectKept(
        find(FakeSynology([_video, '$_library/Beach/sample.mp4', '$_library/Beach/second.mp4'])),
        FolderKeepReason.otherVideos,
      ),
    );

    test(
      'when it has two samples',
      () => expectKept(
        find(FakeSynology([_video, '$_library/Beach/sample1.mp4', '$_library/Beach/sample2.mp4'])),
        FolderKeepReason.otherVideos,
      ),
    );

    test(
      'when the sample is the video being deleted',
      () => expectKept(
        find(FakeSynology([_video, '$_library/Beach/sample.mp4']), videoFiles: {'$_library/Beach/sample.mp4'}),
        FolderKeepReason.otherVideos,
      ),
    );

    test(
      'when a folder inside it has another video',
      () => expectKept(
        find(FakeSynology([_video, '$_library/Beach/more/deep/second.mkv'])),
        FolderKeepReason.otherVideos,
      ),
    );

    test(
      'when it is the library itself',
      () => expectKept(
        find(FakeSynology(['$_library/loose.mp4']), videoFiles: {'$_library/loose.mp4'}, libraryRoots: ['$_library/']),
        FolderKeepReason.libraryFolder,
      ),
    );

    test(
      'when a library is inside it',
      () => expectKept(
        find(FakeSynology([_video]), libraryRoots: [_library, '$_library/Beach/nested']),
        FolderKeepReason.libraryFolder,
      ),
    );

    test(
      'when it is a shared folder',
      () => expectKept(
        find(
          FakeSynology(['/volume1/media/loose.mp4']),
          videoFiles: {'/volume1/media/loose.mp4'},
          libraryRoots: ['/volume1/elsewhere'],
        ),
        FolderKeepReason.libraryFolder,
      ),
    );

    test(
      'when the libraries are unknown',
      () => expectKept(find(FakeSynology([_video]), libraryRoots: const []), FolderKeepReason.checkFailed),
    );

    test(
      'when no share holds it',
      () => expectKept(
        find(FakeSynology([_video], shares: const {'/media': '/volume1/med'})),
        FolderKeepReason.unknownLocation,
      ),
    );

    test(
      'when the video is not in it',
      () => expectKept(find(FakeSynology(['$_library/Beach/renamed.txt'])), FolderKeepReason.unknownLocation),
    );

    test('when the path is not a plain absolute one', () async {
      for (final path in ['$_library/Beach/../beach.mp4', 'clips/beach.mp4', r'D:\clips\beach.mp4']) {
        await expectKept(find(FakeSynology([_video]), videoFiles: {path}), FolderKeepReason.unknownLocation);
      }
    });

    test(
      'when the video spreads over two folders',
      () => expectKept(
        find(FakeSynology([_video]), videoFiles: {_video, '$_library/Other/beach.mp4'}),
        FolderKeepReason.severalFolders,
      ),
    );
  });

  test('a listing that is not the whole folder is an error, not an answer', () {
    expect(find(FakeSynology([_video])..unlistedEntries = 1), throwsFormatException);
  });

  test('more than twenty photos make the folder an album', () async {
    List<String> photos(int n) => [for (var i = 0; i < n; i++) '$_library/Beach/IMG_$i.JPG'];
    expect((await find(FakeSynology([_video, ...photos(20)]))).isAlbum, isFalse);
    expect((await find(FakeSynology([_video, ...photos(21)]))).isAlbum, isTrue);
  });

  group('removing the folder', () {
    test('deletes that folder only', () async {
      final nas = FakeSynology([_video, '$_library/Beach/a/thumb.jpg', '$_library/Beach 2/keep.mp4']);
      final folder = await find(nas);
      nas.files.remove(_video);
      await removeContainingFolder(nas: nas.open(), folder: folder);
      expect(nas.deleted, ['/media/clips/Beach']);
      expect(nas.files, {'$_library/Beach 2/keep.mp4'});
    });

    test('is done when the server already removed it', () async {
      final nas = FakeSynology([_video]);
      final folder = await find(nas);
      nas.files.clear();
      await removeContainingFolder(nas: nas.open(), folder: folder);
      expect(nas.deleted, isEmpty);
    });

    for (final added in ['second.mp4', 'notes.txt']) {
      test('is refused once $added has been added', () async {
        final nas = FakeSynology([_video, '$_library/Beach/thumb.jpg']);
        final folder = await find(nas);
        nas.files
          ..remove(_video)
          ..add('$_library/Beach/$added');
        await expectLater(removeContainingFolder(nas: nas.open(), folder: folder), throwsStateError);
        expect(nas.deleted, isEmpty);
      });
    }

    test('reports a task that finished without deleting it', () async {
      final nas = FakeSynology([_video, '$_library/Beach/thumb.jpg'])..deletesNothing = true;
      final folder = await find(nas);
      nas.files.remove(_video);
      await expectLater(removeContainingFolder(nas: nas.open(), folder: folder), throwsA(isA<SynologyException>()));
    });
  });

  test('a refused sign-in says why, and no secret is in an address', () async {
    final nas = FakeSynology([_video])..loginError = 403;
    await expectLater(
      nas.open().listShares(),
      throwsA(isA<SynologyException>().having((e) => e.needsTwoFactor, 'needsTwoFactor', isTrue)),
    );
    expect(nas.requested.map((uri) => uri.toString()).toSet(), {'http://nas.invalid:5000/webapi/entry.cgi'});
  });

  test('an address is completed with DSM defaults', () {
    expect(SynologyConnection.normalizeBaseUrl(' 192.168.0.10 '), 'http://192.168.0.10:5000');
    expect(SynologyConnection.normalizeBaseUrl('https://nas.local/'), 'https://nas.local:5001');
    expect(SynologyConnection.normalizeBaseUrl('http://nas.local:8080/x'), 'http://nas.local:8080');
    expect(SynologyConnection.normalizeBaseUrl('ftp://nas.local'), isNull);
    expect(SynologyConnection.normalizeBaseUrl('  '), isNull);
  });

  test('the connection is kept with its password protected', () async {
    resetSharedPreferencesForTest();
    const store = SynologyConnectionStore();
    expect(await store.load(), isNull);
    await store.save(FakeSynology.connection);
    final raw = (await BaseSharedPreferencesService.sharedCache()).getString(synologyConnectionPref)!;
    expect(raw, isNot(contains('"pw"')));
    final loaded = await store.load();
    expect((loaded!.baseUrl, loaded.account, loaded.password), ('http://nas.invalid:5000', 'plezy', 'pw'));
    expect(isSensitivePrefKey(synologyConnectionPref), isTrue);
    await store.clear();
    expect(await store.load(), isNull);
  });
}
