import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/media/media_part.dart';
import 'package:plezy/media/media_server_client.dart';
import 'package:plezy/media/media_version.dart';
import 'package:plezy/models/hotkey_model.dart';
import 'package:plezy/services/nas/containing_folder.dart';
import 'package:plezy/services/video_deletion.dart';
import 'package:plezy/utils/delete_impact.dart';
import 'package:plezy/widgets/delete_video_dialog.dart';

import '../test_helpers/media_items.dart';

class _UnusedClient implements MediaServerClient {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const x = HotKey(key: PhysicalKeyboardKey.keyX);
  const clipFolder = ContainingFolder.removable(path: '/media/clips/Beach', name: 'Beach', otherFiles: 2, photos: 1);
  const album = ContainingFolder.removable(path: '/photo/2016', name: '2016', otherFiles: 214, photos: 210);
  late DeleteImpact impact;
  late MediaItem item;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.en);
    item = testMediaItem(
      id: 'clip',
      title: 'Beach day',
      kind: MediaKind.clip,
      backend: MediaBackend.plex,
      mediaVersions: const [
        MediaVersion(
          id: 'v',
          parts: [MediaPart(id: 'p', file: '/volume1/media/clips/Beach/beach.mp4')],
        ),
      ],
    );
    impact = await resolveDeleteImpact(item: item, client: _UnusedClient());
  });

  VideoDeletePlan plan(ContainingFolder folder, {bool allowed = true}) =>
      VideoDeletePlan(allowed: allowed, impact: impact, folder: folder);

  /// Opens the dialog, and reports its answer as null while it is open,
  /// `cancelled`, `video` or `folder`.
  Future<String? Function()> open(WidgetTester tester, Future<VideoDeletePlan> plan, {HotKey? hotKey = x}) async {
    String? answered;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              showDeleteVideoDialog(context, item: item, plan: plan, hotKey: hotKey).then((answer) {
                answered = answer == null ? 'cancelled' : (answer.withFolder ? 'folder' : 'video');
              }),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    return () => answered;
  }

  Future<void> shiftX(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('the shortcut confirms the video and its folder', (tester) async {
    final answer = await open(tester, Future.value(plan(clipFolder)));
    expect(find.textContaining('“Beach” is deleted too, with 2 other files'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await tester.pump(const Duration(milliseconds: 400));
    expect(answer(), 'folder');
  });

  testWidgets('the key held down from opening the dialog does not confirm it', (tester) async {
    // The press that opens it, before there is a dialog to confirm.
    await simulateKeyDownEvent(LogicalKeyboardKey.keyX);
    final held = await open(tester, Future.value(plan(clipFolder)));
    await simulateKeyRepeatEvent(LogicalKeyboardKey.keyX);
    await tester.pump(const Duration(milliseconds: 400));
    expect(held(), isNull);
    await simulateKeyUpEvent(LogicalKeyboardKey.keyX);
  });

  testWidgets('pressed while the folder is being checked, it confirms once checked', (tester) async {
    final pending = Completer<VideoDeletePlan>();
    final answer = await open(tester, pending.future);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await tester.pump();
    expect(answer(), isNull);
    expect(find.text(t.deleteVideo.deletingOnceChecked), findsOneWidget);
    pending.complete(plan(clipFolder));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(answer(), 'folder');
  });

  testWidgets('an early confirmation is asked again when the folder could not be checked', (tester) async {
    final pending = Completer<VideoDeletePlan>();
    final answer = await open(tester, pending.future);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    pending.complete(plan(const ContainingFolder.keep(FolderKeepReason.checkFailed)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(answer(), isNull);
    expect(find.text(t.deleteVideo.folderCheckFailed), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await tester.pump(const Duration(milliseconds: 400));
    expect(answer(), 'video');
  });

  testWidgets('in an album the shortcut deletes the video alone', (tester) async {
    final answer = await open(tester, Future.value(plan(album)));
    expect(find.textContaining('210 photos'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await tester.pump(const Duration(milliseconds: 400));
    expect(answer(), 'video');
  });

  testWidgets('in an album Shift and the shortcut delete the whole folder', (tester) async {
    final answer = await open(tester, Future.value(plan(album)));
    await shiftX(tester);
    expect(answer(), 'folder');
  });

  testWidgets('Shift and the shortcut do nothing about a folder that stays', (tester) async {
    final answer = await open(tester, Future.value(plan(const ContainingFolder.keep(FolderKeepReason.otherVideos))));
    await shiftX(tester);
    expect(answer(), isNull);
  });

  testWidgets('Escape cancels, also after an early confirmation', (tester) async {
    final pending = Completer<VideoDeletePlan>();
    final answer = await open(tester, pending.future);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 400));
    expect(answer(), 'cancelled');
    pending.complete(plan(clipFolder));
    await tester.pump(const Duration(milliseconds: 400));
    expect(answer(), 'cancelled');
  });

  testWidgets('nothing confirms a deletion the server does not allow', (tester) async {
    final answer = await open(tester, Future.value(plan(clipFolder, allowed: false)));
    expect(find.text(t.deleteVideo.notAllowed), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
    await shiftX(tester);
    expect(answer(), isNull);
  });

  testWidgets('the buttons do the same by touch', (tester) async {
    final answer = await open(tester, Future.value(plan(album)), hotKey: null);
    await tester.tap(find.text(t.deleteVideo.deleteFolder));
    await tester.pump(const Duration(milliseconds: 400));
    expect(answer(), 'folder');
  });
}
