import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/screens/video_player/player_sequence_link.dart';

import '../../test_helpers/delete_video_harness.dart';
import '../../test_helpers/pump.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('x x on a clip of a shuffle deletes it and asks the shuffle for the next one', (tester) async {
    final link = PlayerSequenceLink(hasNext: true);
    await runDeleteVideoPlayer(
      tester,
      item: deletableItem('one'),
      link: link,
      body: (key, client, loaded) async {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
        await pumpUntil(tester, () => find.text(t.deleteVideo.folderUnknown).evaluate().isNotEmpty);
        expect(client.deleted, isEmpty, reason: 'one press only asks');

        await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
        await pumpUntil(tester, () => client.deleted.isNotEmpty && key.currentState == null);
        expect(client.deleted, ['one']);
        expect(link.requestedStep, 1);
      },
    );
  });
}
