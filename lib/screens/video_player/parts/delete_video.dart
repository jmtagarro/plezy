part of '../../video_player_screen.dart';

extension _VideoPlayerDeleteVideoMethods on VideoPlayerScreenState {
  /// Whether the video on screen is one that can be asked to be deleted.
  bool get _offersVideoDeletion => !widget.isLive && !_offlineLibraryMode && _canNavigateMediaItems();

  /// Asks whether to delete the video on screen, along with the folder that
  /// is only there for it, then moves on to the next one, or closes the
  /// player when there is none.
  Future<void> _requestVideoDeletion() async {
    final currentPlayer = player;
    if (!mounted || currentPlayer == null || _deletingVideo || !_offersVideoDeletion) return;
    final item = _currentMetadata;
    final client = context.tryGetMediaClientForServer(serverIdOrNull(item.serverId));
    if (client == null) {
      showErrorSnackBar(context, t.mediaMenu.mediaFailedToDelete);
      return;
    }
    _deletingVideo = true;
    try {
      // Paused, the video cannot end and move on under the question.
      final wasPlaying = currentPlayer.state.playing;
      _episode.autoPlayTimer?.cancel();
      // Not waited for: the shortcut pressed twice in a row has to find the
      // question already there.
      final paused = wasPlaying ? _pauseForDeletion(currentPlayer) : null;
      final shortcuts = await KeyboardShortcutsService.getInstance();
      if (!mounted) return;
      const deletion = VideoDeletion();
      final answer = await showDeleteVideoDialog(
        context,
        item: item,
        plan: deletion.plan(item: item, client: client),
        hotKey: shortcuts.hotkeys[ShortcutAction.deleteVideo.id],
        hotKeyLabel: KeyboardShortcutsService.isPlatformSupported() ? shortcuts.formatHotkey : null,
      );
      await paused;
      if (answer == null) {
        if (wasPlaying && mounted && player == currentPlayer && _currentMetadata.globalKey == item.globalKey) {
          await _handleControlsTransport(TransportCommand.play);
        }
        return;
      }
      final queue = mounted ? context.read<PlaybackStateProvider>() : null;
      // The player lets go of the video first, so its last progress report
      // does not follow the deletion.
      if (mounted && _currentMetadata.globalKey == item.globalKey) await _leaveDeletedVideo();
      unawaited(_finishVideoDeletion(deletion, item, client, answer, queue));
    } finally {
      _deletingVideo = false;
    }
  }

  Future<void> _pauseForDeletion(Player currentPlayer) async {
    try {
      await _transportIntent(currentPlayer, TransportCommand.pause);
    } catch (e, st) {
      appLogger.w('Could not pause before deleting a video', error: e, stackTrace: st);
    }
  }

  /// Moves on from a video about to be deleted.
  Future<void> _leaveDeletedVideo() async {
    final link = widget.sequenceLink;
    if (link != null) {
      // Asked right as the clip opened, the sequence may still be looking
      // for what comes after it.
      for (var waited = 0; !link.hasNext && waited < 20 && mounted; waited++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!mounted) return;
      return link.hasNext ? _stepSequence(1) : _handleBackButton();
    }
    if (_episode.next == null && _episode.nextStatus != QueueNavigationStatus.boundary) await _loadAdjacentEpisodes();
    if (!mounted) return;
    return _episode.next != null ? _playNext() : _handleBackButton();
  }

  Future<void> _finishVideoDeletion(
    VideoDeletion deletion,
    MediaItem item,
    MediaServerClient client,
    DeleteVideoAnswer answer,
    PlaybackStateProvider? queue,
  ) async {
    final outcome = await deletion.run(item: item, client: client, plan: answer.plan, withFolder: answer.withFolder);
    final title = formatMediaTargetLabel(item);
    switch (outcome) {
      case VideoDeleteOutcome.failed:
        showGlobalErrorSnackBar(t.deleteVideo.failed(title: title));
        return;
      case VideoDeleteOutcome.folderLeft:
        showGlobalErrorSnackBar(t.deleteVideo.folderLeft(title: title, folder: answer.plan.folder.name));
      case VideoDeleteOutcome.deleted:
        showMainSnackBar(t.deleteVideo.done(title: title));
      case VideoDeleteOutcome.deletedWithFolder:
        showMainSnackBar(t.deleteVideo.doneWithFolder(title: title));
    }
    queue?.removeDeletedItem(item);
    // Previous no longer leads back to the deleted video.
    if (mounted && widget.sequenceLink == null && _currentMetadata.globalKey != item.globalKey) {
      await _loadAdjacentEpisodes();
    }
  }
}
