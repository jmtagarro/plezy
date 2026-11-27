import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/utils/platform_detector.dart';
import 'package:plezy/widgets/video_controls/video_control_button.dart';
import 'package:plezy/widgets/video_controls/widgets/sequence_control_bar.dart';

import '../test_helpers/prefs.dart';
import '../test_helpers/theme.dart';

/// The bar's buttons sit in fixed slots, so they stay in place whatever the
/// label says, whether the item is a photo or a clip, and whichever switches
/// the sequence offers.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.en);
    resetSharedPreferencesForTest();
    TvDetectionService.debugSetAppleTVOverride(null);
    await TvDetectionService.getInstance(forceTv: false);
    TvDetectionService.setForceTVSync(false);
  });

  tearDown(() => TvDetectionService.setForceTVSync(false));

  const shortLabel = 'Shuffle · Holidays · Summer';
  const longLabel =
      'Shuffle · Everything from every library on every server, all of it, '
      'in no order at all · An album with a name far too long to fit on any phone';

  /// A phone with a notch on the left in landscape and a gesture bar at the
  /// bottom, so the bar's insets are put to the test.
  Future<void> pumpBar(
    WidgetTester tester, {
    required Orientation orientation,
    required String? label,
    bool clip = false,
    bool album = true,
    bool shuffle = true,
    bool showPlayPause = true,
  }) async {
    final portrait = orientation == Orientation.portrait;
    tester.view
      ..physicalSize = (portrait ? const Size(412, 915) : const Size(915, 412)) * 3
      ..devicePixelRatio = 3
      ..padding = portrait
          ? const FakeViewPadding(top: 24 * 3, bottom: 24 * 3)
          : const FakeViewPadding(left: 32 * 3, bottom: 21 * 3);
    addTearDown(tester.view.reset);
    final focus = SequenceBarFocus(onLeaveUp: () {});
    addTearDown(focus.dispose);
    final bar = SequenceControlBar(
      playing: true,
      onPlayPause: () {},
      onPrevious: () {},
      onNext: () {},
      showPlayPause: showPlayPause,
      // As the player draws it: the clip's timeline above the buttons, and
      // no focus. The photo viewer gives it focus and nothing to seek.
      seek: clip ? const SizedBox(height: 44) : null,
      focus: clip ? null : focus,
      mode: label == null
          ? null
          : SequenceMode(
              label: label,
              album: album ? 'Summer' : null,
              onOpenAlbum: album ? () {} : null,
              shuffling: true,
              onToggleShuffle: shuffle ? () {} : null,
            ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android, extensions: const [testMonoTokens]),
        home: Material(
          color: Colors.black,
          child: Stack(children: [Positioned(left: 0, right: 0, bottom: 0, child: bar)]),
        ),
      ),
    );
  }

  Finder transport(IconData icon) =>
      find.byWidgetPredicate((widget) => widget is VideoControlButton && widget.icon == icon);
  final albumButton = find.byTooltip(t.tooltips.playNamedPhotoAlbum(album: 'Summer'));
  final shuffleToggle = find.byWidgetPredicate((widget) => widget is IconButton && widget.isSelected != null);

  /// Where each button shown is, by name.
  Map<String, Rect> buttons(WidgetTester tester) => {
    for (final (name, finder) in [
      ('previous', transport(Symbols.skip_previous_rounded)),
      ('play', transport(Symbols.pause_rounded).hitTestable()),
      ('next', transport(Symbols.skip_next_rounded)),
      ('album', albumButton),
      ('shuffle', shuffleToggle),
    ])
      if (finder.evaluate().isNotEmpty) name: tester.getRect(finder),
  };

  /// [actual] puts every button it shows where [expected] has it.
  void expectInPlace(Map<String, Rect> actual, Map<String, Rect> expected, String reason) {
    expect(actual, isNotEmpty);
    for (final MapEntry(:key, :value) in actual.entries) {
      expect(value, expected[key], reason: '$key, $reason');
    }
  }

  for (final orientation in Orientation.values) {
    group('on a phone in ${orientation.name}', () {
      late Map<String, Rect> reference;

      Future<void> pumpReference(WidgetTester tester) async {
        await pumpBar(tester, orientation: orientation, label: shortLabel);
        reference = buttons(tester);
        expect(reference.keys, ['previous', 'play', 'next', 'album', 'shuffle']);
      }

      testWidgets('the buttons stay in place for a short and a very long label', (tester) async {
        await pumpReference(tester);
        await pumpBar(tester, orientation: orientation, label: longLabel);
        expectInPlace(buttons(tester), reference, 'with a long label');

        final label = tester.getRect(find.text(longLabel));
        final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
        if (orientation == Orientation.landscape) {
          expect(label.right, lessThanOrEqualTo(reference['previous']!.left), reason: 'the label keeps to the left');
        } else {
          expect(label.right, lessThanOrEqualTo(width - 16), reason: 'the label ellipsizes in its own row');
          expect(label.bottom, lessThanOrEqualTo(reference['album']!.top));
        }
        expect(tester.takeException(), isNull, reason: 'nothing overflows');
      });

      testWidgets('the buttons stay in place for a photo and for a clip', (tester) async {
        await pumpReference(tester);
        await pumpBar(tester, orientation: orientation, label: shortLabel, clip: true);
        expectInPlace(buttons(tester), reference, 'over a clip');
        await pumpBar(tester, orientation: orientation, label: longLabel, clip: true);
        expectInPlace(buttons(tester), reference, 'over a clip with a long label');
      });

      testWidgets('a slot with nothing to offer stays empty', (tester) async {
        await pumpReference(tester);
        await pumpBar(tester, orientation: orientation, label: shortLabel, album: false);
        expect(albumButton, findsNothing);
        expectInPlace(buttons(tester), reference, 'without an album');
        await pumpBar(tester, orientation: orientation, label: shortLabel, shuffle: false);
        expect(shuffleToggle, findsNothing);
        expectInPlace(buttons(tester), reference, 'without a shuffle');
        await pumpBar(tester, orientation: orientation, label: shortLabel, album: false, shuffle: false);
        expect(shuffleToggle, findsNothing);
        expectInPlace(buttons(tester), reference, 'without an album or a shuffle');
        await pumpBar(
          tester,
          orientation: orientation,
          label: '3 / 40',
          album: false,
          shuffle: false,
          showPlayPause: false,
        );
        expect(buttons(tester).keys, ['previous', 'next']);
        expectInPlace(buttons(tester), reference, 'with nothing to play');
        await pumpBar(tester, orientation: orientation, label: null, clip: true);
        expectInPlace(buttons(tester), reference, 'with no mode at all');
      });

      testWidgets('play/pause is exactly in the middle, the switches at the edges', (tester) async {
        await pumpReference(tester);
        final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
        final height = tester.view.physicalSize.height / tester.view.devicePixelRatio;
        final insets = MediaQueryData.fromView(tester.view).padding;
        expect(reference['play']!.center.dx, moreOrLessEquals((insets.left + width - insets.right) / 2));
        expect(reference['shuffle']!.right, moreOrLessEquals(width - insets.right - 16));
        if (orientation == Orientation.portrait) {
          expect(reference['album']!.left, moreOrLessEquals(insets.left + 16));
          expect(reference['album']!.top, reference['shuffle']!.top);
        } else {
          expect(reference['album']!.right, lessThan(reference['shuffle']!.left), reason: 'both on the right');
        }
        // The player's rule: clear the bottom inset in portrait, hug the
        // edge in landscape.
        final bottom = orientation == Orientation.portrait ? insets.bottom : 0.0;
        final rowBottom = reference.values.map((rect) => rect.bottom).reduce((a, b) => a > b ? a : b);
        expect(rowBottom, moreOrLessEquals(height - bottom - 8));
        for (final rect in reference.values) {
          expect(rect.center.dy, moreOrLessEquals(reference['play']!.center.dy), reason: 'one row of buttons');
        }
      });
    });
  }
}
