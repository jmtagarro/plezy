import 'dart:async';

import '../media/media_item.dart';
import '../media/media_server_client.dart';
import '../utils/app_logger.dart';
import '../utils/delete_impact.dart';
import '../utils/deletion_notifier.dart';
import 'nas/containing_folder.dart';
import 'nas/synology_connection_store.dart';
import 'nas/synology_file_station.dart';
import 'plex_client.dart';

/// What deleting a video from the player will remove, as shown before asking.
class VideoDeletePlan {
  const VideoDeletePlan({required this.allowed, required this.impact, required this.folder});

  /// Whether the server lets this user delete the video. False also when it
  /// did not say.
  final bool allowed;

  final DeleteImpact impact;
  final ContainingFolder folder;

  /// Whether confirming without asking for more takes the folder along.
  bool get removesFolder => folder.isRemovable && !folder.isAlbum;

  /// Whether there is something to read before confirming: a confirmation
  /// given while the check still ran must then be given again.
  bool get needsReading =>
      !allowed ||
      impact.isUnverified ||
      impact.sharedWith.isNotEmpty ||
      !(folder.isRemovable || folder.keepReason!.isVerdict);
}

enum VideoDeleteOutcome {
  deleted,
  deletedWithFolder,

  /// The video is gone, but its folder is still there.
  folderLeft,
  failed,
}

/// Deletes the video being played, and the folder that was only there for it.
///
/// Holds nothing of the player, which has usually moved on to the next video,
/// or closed, by the time the deletion is done.
class VideoDeletion {
  const VideoDeletion({this.store = const SynologyConnectionStore(), this.openNas = SynologyFileStation.new});

  final SynologyConnectionStore store;
  final SynologyFileStation Function(SynologyConnection connection) openNas;

  /// How long the NAS gets, which may have to wake its disks first.
  static const folderCheckTimeout = Duration(seconds: 25);

  Future<VideoDeletePlan> plan({required MediaItem item, required MediaServerClient client}) async {
    final (allowed, impact) = await (_isAllowed(item, client), resolveDeleteImpact(item: item, client: client)).wait;
    final folder = !allowed || impact.isUnverified
        ? const ContainingFolder.keep(FolderKeepReason.unknownLocation)
        : await _findFolder(impact.files, client);
    return VideoDeletePlan(allowed: allowed, impact: impact, folder: folder);
  }

  Future<bool> _isAllowed(MediaItem item, MediaServerClient client) async {
    if (client is! MediaDeletionPermissionClient) return true;
    try {
      return await (client as MediaDeletionPermissionClient).fetchDeletePermission(item) ?? false;
    } catch (e) {
      appLogger.w('Could not read the delete permission for ${item.id}', error: e);
      return false;
    }
  }

  Future<ContainingFolder> _findFolder(Set<String> files, MediaServerClient client) async {
    // Only Plex says which folders its libraries are made of.
    if (client is! PlexClient) return const ContainingFolder.keep(FolderKeepReason.unknownLocation);
    SynologyFileStation? nas;
    try {
      final connection = await store.load();
      if (connection == null) return const ContainingFolder.keep(FolderKeepReason.notConnected);
      nas = openNas(connection);
      return await findContainingFolder(
        nas: nas,
        videoFiles: files,
        libraryRoots: await client.fetchLibraryRootPaths(),
      ).timeout(folderCheckTimeout);
    } catch (e, st) {
      appLogger.w('Could not check the folder of a video to delete', error: e, stackTrace: st);
      return const ContainingFolder.keep(FolderKeepReason.checkFailed);
    } finally {
      if (nas != null) unawaited(nas.close());
    }
  }

  /// Deletes [item] from the server, then its folder when [withFolder]. The
  /// server goes first, as it can still refuse.
  Future<VideoDeleteOutcome> run({
    required MediaItem item,
    required MediaServerClient client,
    required VideoDeletePlan plan,
    required bool withFolder,
  }) async {
    try {
      if (!await client.deleteMediaItem(item)) return VideoDeleteOutcome.failed;
    } catch (e, st) {
      appLogger.e('Could not delete ${item.id}', error: e, stackTrace: st);
      return VideoDeleteOutcome.failed;
    }
    DeletionNotifier().notifyDeletedItem(item: item);
    for (final sibling in plan.impact.sharedWith) {
      DeletionNotifier().notifyDeletedItem(item: sibling);
    }
    if (!withFolder || !plan.folder.isRemovable) return VideoDeleteOutcome.deleted;

    SynologyFileStation? nas;
    try {
      final connection = await store.load();
      if (connection == null) return VideoDeleteOutcome.folderLeft;
      nas = openNas(connection);
      await removeContainingFolder(nas: nas, folder: plan.folder);
      return VideoDeleteOutcome.deletedWithFolder;
    } catch (e, st) {
      appLogger.e('Deleted ${item.id}, but not its folder', error: e, stackTrace: st);
      return VideoDeleteOutcome.folderLeft;
    } finally {
      if (nas != null) unawaited(nas.close());
    }
  }
}
