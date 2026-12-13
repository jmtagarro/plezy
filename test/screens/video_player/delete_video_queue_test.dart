import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/play_queue.dart';
import 'package:plezy/providers/playback_state_provider.dart';

import '../../test_helpers/delete_video_harness.dart';
import '../../test_helpers/pump.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('in a playlist, Escape keeps the video and x x deletes it and plays the next one', (tester) async {
    final items = [deletableItem('one'), deletableItem('two'), deletableItem('three')];
    final queue = PlaybackStateProvider()
      ..setPlaybackFromLocalQueue(LocalPlayQueue(items: items, currentIndex: 0), contextKey: 'playlist');
    await runDeleteVideoPlayer(
      tester,
      item: items.first,
      queue: queue,
      body: (key, client, loaded) async {
        final question = find.text(t.deleteVideo.folderUnknown);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
        await pumpUntil(tester, () => question.evaluate().isNotEmpty);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await pumpUntil(tester, () => question.evaluate().isEmpty);
        await tester.pump(const Duration(milliseconds: 500));
        expect(client.deleted, isEmpty);
        expect(key.currentState, isNotNull, reason: 'Escape only closes the question');

        await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
        await pumpUntil(tester, () => question.evaluate().isNotEmpty);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
        await pumpUntil(tester, () => client.deleted.isNotEmpty && loaded.contains('two'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(client.deleted, ['one']);
        expect(loaded, ['one', 'two']);
        expect(queue.loadedItems.map((item) => item.id), ['two', 'three']);
        expect(queue.currentQueueItem?.id, 'two');
      },
    );
  });
}
