import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../focus/dpad_navigator.dart';
import '../../../focus/focusable_button.dart';
import '../../../i18n/strings.g.dart';
import '../../../utils/platform_detector.dart';
import '../../app_icon.dart';
import '../video_control_button.dart';

/// What a sequence goes through, and the ways to switch it, as its bar shows
/// them. Built by the screen that owns the sequence, and handed to the player
/// of its clips so both draw the same bar.
@immutable
class SequenceMode {
  const SequenceMode({
    required this.label,
    this.album,
    this.onOpenAlbum,
    this.shuffling = false,
    this.switching = false,
    this.onToggleShuffle,
  });

  /// What the sequence goes through, and where in it: "Shuffle · Holidays ·
  /// Summer", "Album · Summer · 3 / 40", or just "3 / 40".
  final String label;

  /// The album the item shown is directly in, which [onOpenAlbum] switches
  /// to. Null when there is none to offer.
  final String? album;

  final VoidCallback? onOpenAlbum;

  /// Whether the shuffle plays, rather than an album opened from it.
  final bool shuffling;

  /// An album is being opened.
  final bool switching;

  /// Switches between the shuffle and the album of the item shown. Null when
  /// the sequence is not a shuffle.
  final VoidCallback? onToggleShuffle;

  @override
  bool operator ==(Object other) =>
      other is SequenceMode &&
      other.label == label &&
      other.album == album &&
      other.onOpenAlbum == onOpenAlbum &&
      other.shuffling == shuffling &&
      other.switching == switching &&
      other.onToggleShuffle == onToggleShuffle;

  @override
  int get hashCode => Object.hash(label, album, onOpenAlbum, shuffling, switching, onToggleShuffle);
}

/// The focus nodes of a [SequenceControlBar], for the D-pad and keyboard.
/// The bar moves focus among them itself, and hands it to [onLeaveUp] on Up.
class SequenceBarFocus {
  SequenceBarFocus({required this.onLeaveUp});

  final VoidCallback onLeaveUp;

  final previous = FocusNode(debugLabel: 'sequence_bar_previous');
  final playPause = FocusNode(debugLabel: 'sequence_bar_play_pause');
  final next = FocusNode(debugLabel: 'sequence_bar_next');
  final album = FocusNode(debugLabel: 'sequence_bar_album');
  final shuffle = FocusNode(debugLabel: 'sequence_bar_shuffle');

  List<FocusNode> get _nodes => [previous, playPause, next, album, shuffle];

  bool get hasFocus => _nodes.any((node) => node.hasFocus);

  void dispose() {
    for (final node in _nodes) {
      node.dispose();
    }
  }
}

/// The compact bar a sequence of photos and clips shows at the bottom: what
/// it goes through ([mode]), an optional seek row, and a row of buttons.
///
/// The row of buttons has fixed slots: the album jump on the left, previous,
/// play/pause and next exactly in the middle, and the shuffle toggle on the
/// right. A slot with nothing to offer stays empty, and the label above never
/// moves them, so the buttons sit in the same place for every item of the
/// sequence, photo or clip. The bar also keeps its own distance from the
/// screen's edges, so the screens that show it cannot move it either.
///
/// It knows nothing of the player or the photo viewer. It is given the
/// sequence's state and what each control does, so both build the same bar.
class SequenceControlBar extends StatelessWidget {
  const SequenceControlBar({
    super.key,
    required this.playing,
    this.onPlayPause,
    this.onPrevious,
    this.onNext,
    this.seek,
    this.mode,
    this.showPlayPause = true,
    this.focus,
  });

  /// Whether the sequence is playing. The middle button offers the opposite.
  final bool playing;

  /// Null disables the middle button.
  final VoidCallback? onPlayPause;

  /// Moves to the item before. Null when there is none: the button stays in
  /// its place, disabled, so the others never shift.
  final VoidCallback? onPrevious;

  /// Moves to the item after. Null when there is none, as for [onPrevious].
  final VoidCallback? onNext;

  /// Shown right above the buttons, such as a clip's timeline.
  final Widget? seek;

  /// The row above everything else, when the sequence names what it goes
  /// through, with the switches between shuffle and album.
  final SequenceMode? mode;

  /// False for a sequence that only moves by hand, which has nothing to play.
  /// The middle slot then stays empty, so previous and next do not move
  /// when a clip of the sequence offers play/pause.
  final bool showPlayPause;

  /// Makes the controls reachable with the D-pad. Without it they take no
  /// focus at all, as on the touch controls of the player.
  final SequenceBarFocus? focus;

  static const _stepIconSize = 28.0;
  static const _playIconSize = 36.0;

  /// The side of the album and shuffle slots, whether they hold a button or
  /// not.
  static const _switchSize = 48.0;

  /// Between the album and shuffle slots, where they sit side by side.
  static const _switchGap = 8.0;

  /// Around the bar, over a photo and over a clip alike.
  static const _edgePadding = EdgeInsets.fromLTRB(16, 0, 16, 8);

  /// On a phone in landscape, where a clip's three rows would take over a
  /// third of the height, the mode row and the buttons share one row.
  static bool _oneRow(BuildContext context) =>
      PlatformDetector.isPhone(context) && MediaQuery.orientationOf(context) == Orientation.landscape;

  @override
  Widget build(BuildContext context) {
    final mode = this.mode;
    final oneRow = mode != null && _oneRow(context);
    final Widget rows;
    if (oneRow) {
      rows = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?seek,
          // Equal sides keep the transport exactly in the middle.
          Row(
            children: [
              Expanded(
                child: Padding(padding: const EdgeInsets.only(right: 8), child: _buildLabel(context, mode)),
              ),
              _buildTransport(),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildAlbumSlot(mode),
                      const SizedBox(width: _switchGap),
                      _buildShuffleSlot(mode),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    } else {
      rows = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (mode != null) Padding(padding: const EdgeInsets.only(bottom: 4), child: _buildLabel(context, mode)),
          ?seek,
          Row(
            children: [
              Expanded(
                child: Align(alignment: AlignmentDirectional.centerStart, child: _buildAlbumSlot(mode)),
              ),
              _buildTransport(),
              Expanded(
                child: Align(alignment: AlignmentDirectional.centerEnd, child: _buildShuffleSlot(mode)),
              ),
            ],
          ),
        ],
      );
    }
    // The player's rule for its controls: in landscape they hug the bottom
    // edge over the full-bleed picture, in portrait they clear its insets.
    final bar = SafeArea(
      top: false,
      bottom: MediaQuery.orientationOf(context) == Orientation.portrait,
      child: Padding(padding: _edgePadding, child: rows),
    );
    final focus = this.focus;
    if (focus == null) return ExcludeFocus(child: bar);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) => _handleKey(event, focus, oneRow: oneRow),
      child: bar,
    );
  }

  /// The controls that can take focus, in the order they are drawn. They
  /// all share the row of buttons.
  List<FocusNode> _focusOrder(SequenceBarFocus focus, {required bool oneRow}) {
    final album = [if (_offersAlbum) focus.album];
    final shuffle = [if (mode?.onToggleShuffle != null) focus.shuffle];
    final transport = [focus.previous, if (showPlayPause) focus.playPause, focus.next];
    return oneRow ? [...transport, ...album, ...shuffle] : [...album, ...transport, ...shuffle];
  }

  bool get _offersAlbum => mode?.album != null && mode?.onOpenAlbum != null;

  KeyEventResult _handleKey(KeyEvent event, SequenceBarFocus focus, {required bool oneRow}) {
    final key = event.logicalKey;
    if (!key.isDpadDirection) return KeyEventResult.ignored;
    final nodes = _focusOrder(focus, oneRow: oneRow);
    final at = nodes.indexWhere((node) => node.hasFocus);
    if (at < 0) return KeyEventResult.ignored;
    if (!event.isActionable) return KeyEventResult.handled;
    if (key == LogicalKeyboardKey.arrowLeft && at > 0) nodes[at - 1].requestFocus();
    if (key == LogicalKeyboardKey.arrowRight && at < nodes.length - 1) nodes[at + 1].requestFocus();
    if (key == LogicalKeyboardKey.arrowUp) focus.onLeaveUp();
    return KeyEventResult.handled;
  }

  /// One line that ellipsizes, so it never pushes the buttons.
  Widget _buildLabel(BuildContext context, SequenceMode mode) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Text(
        mode.label,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white),
      ),
    );
  }

  /// The album jump, where the sequence offers one.
  Widget _buildAlbumSlot(SequenceMode? mode) {
    final album = mode?.album;
    final onOpenAlbum = mode?.onOpenAlbum;
    return SizedBox.square(
      dimension: _switchSize,
      child: album == null || onOpenAlbum == null
          ? null
          : _AlbumButton(album: album, switching: mode!.switching, onPressed: onOpenAlbum, focusNode: focus?.album),
    );
  }

  /// The shuffle toggle, for a shuffle.
  Widget _buildShuffleSlot(SequenceMode? mode) {
    final onToggleShuffle = mode?.onToggleShuffle;
    return SizedBox.square(
      dimension: _switchSize,
      child: onToggleShuffle == null
          ? null
          : _ShuffleToggle(
              shuffling: mode!.shuffling,
              // With no album to switch to, there is nothing for it to do.
              enabled: !mode.shuffling || _offersAlbum,
              onPressed: onToggleShuffle,
              focusNode: focus?.shuffle,
            ),
    );
  }

  Widget _buildTransport() {
    final playPause = _button(
      icon: playing ? Symbols.pause_rounded : Symbols.play_arrow_rounded,
      label: playing ? t.videoControls.pauseButton : t.videoControls.playButton,
      size: _playIconSize,
      onPressed: onPlayPause,
      focusNode: focus?.playPause,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _button(
          icon: Symbols.skip_previous_rounded,
          label: t.tooltips.previousItem,
          size: _stepIconSize,
          onPressed: onPrevious,
          focusNode: focus?.previous,
        ),
        const SizedBox(width: 16),
        if (showPlayPause)
          playPause
        else
          Visibility(
            visible: false,
            maintainState: true,
            maintainAnimation: true,
            maintainSize: true,
            child: playPause,
          ),
        const SizedBox(width: 16),
        _button(
          icon: Symbols.skip_next_rounded,
          label: t.tooltips.nextItem,
          size: _stepIconSize,
          onPressed: onNext,
          focusNode: focus?.next,
        ),
      ],
    );
  }

  Widget _button({
    required IconData icon,
    required String label,
    required double size,
    required VoidCallback? onPressed,
    required FocusNode? focusNode,
  }) {
    return VideoControlButton(
      icon: icon,
      iconSize: size,
      semanticLabel: label,
      color: onPressed == null ? Colors.white54 : Colors.white,
      onPressed: onPressed,
      focusNode: focusNode,
    );
  }
}

/// Switches to the album of the item shown, which it names in its tooltip.
class _AlbumButton extends StatelessWidget {
  const _AlbumButton({required this.album, required this.switching, required this.onPressed, this.focusNode});

  final String album;
  final bool switching;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return FocusableButton(
      focusNode: focusNode,
      onPressed: onPressed,
      autoScroll: false,
      child: IconButton(
        onPressed: onPressed,
        tooltip: t.tooltips.playNamedPhotoAlbum(album: album),
        style: IconButton.styleFrom(backgroundColor: Colors.black38, foregroundColor: Colors.white),
        icon: switching
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              )
            : const AppIcon(Symbols.photo_album_rounded),
      ),
    );
  }
}

/// On while the shuffle plays; off plays the album of the item shown, in
/// order, and on again goes back to the shuffle.
class _ShuffleToggle extends StatelessWidget {
  const _ShuffleToggle({required this.shuffling, required this.enabled, required this.onPressed, this.focusNode});

  final bool shuffling;
  final bool enabled;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return FocusableButton(
      focusNode: focusNode,
      // Stays focusable when there is no album to switch to, so focus does
      // not drop out of the bar as the items change.
      onPressed: onPressed,
      autoScroll: false,
      child: IconButton(
        onPressed: enabled ? onPressed : null,
        isSelected: shuffling,
        tooltip: shuffling ? t.tooltips.playPhotoAlbum : t.tooltips.backToShuffle,
        style: IconButton.styleFrom(
          backgroundColor: Colors.black38,
          foregroundColor: Colors.white,
          disabledForegroundColor: Colors.white54,
        ),
        icon: const AppIcon(Symbols.shuffle_rounded),
        selectedIcon: const AppIcon(Symbols.shuffle_on_rounded),
      ),
    );
  }
}
