import 'package:path/path.dart' as p;

import 'synology_file_station.dart';

/// Why deleting a video leaves its folder alone.
enum FolderKeepReason {
  /// No NAS is connected.
  notConnected,

  /// The NAS could not be asked, or did not answer in full.
  checkFailed,

  /// The server did not say where the video is, or that place is in none of
  /// the NAS's shares.
  unknownLocation,

  /// The video's files are in more than one folder.
  severalFolders,

  /// The folder is a library's own folder or holds one, or is a share.
  libraryFolder,

  /// The folder holds other videos.
  otherVideos,

  /// The folder holds more than a clip's worth of files or folders.
  tooLarge;

  /// Whether the rule was applied and said to keep the folder, rather than
  /// the folder never having been looked at.
  bool get isVerdict => this == libraryFolder || this == otherVideos || this == tooLarge;
}

/// What is known about the folder around a video.
class ContainingFolder {
  const ContainingFolder.removable({
    required String this.path,
    required this.name,
    required this.otherFiles,
    required this.photos,
  }) : keepReason = null;

  const ContainingFolder.keep(FolderKeepReason this.keepReason) : path = null, name = '', otherFiles = 0, photos = 0;

  /// A folder with more photos than this is an album the video happens to be
  /// in, not a folder made for the video.
  static const maxIncidentalPhotos = 20;

  /// The folder, as File Station names it. Null when it stays.
  final String? path;
  final String name;

  /// Files in the folder besides the video, at any depth.
  final int otherFiles;

  /// How many of [otherFiles] are pictures.
  final int photos;

  final FolderKeepReason? keepReason;

  bool get isRemovable => path != null;

  /// Whether the folder goes only when that is asked for by name.
  bool get isAlbum => photos > maxIncidentalPhotos;
}

const _videoExtensions = {
  '.3g2', '.3gp', '.asf', '.avi', '.divx', '.dv', '.f4v', '.flv', '.img', '.iso', '.m2t', '.m2ts', '.m4v', '.mkv', //
  '.mk3d', '.mov', '.mp4', '.mpe', '.mpeg', '.mpg', '.mts', '.mxf', '.ogm', '.ogv', '.qt', '.rm', '.rmvb', '.strm',
  '.tp', '.trp', '.ts', '.vob', '.webm', '.wmv', '.wtv', '.xvid',
};

const _photoExtensions = {
  '.arw', '.avif', '.bmp', '.cr2', '.cr3', '.dng', '.gif', '.heic', '.heif', '.jpeg', '.jpg', '.jxl', '.nef', //
  '.orf', '.png', '.raf', '.raw', '.rw2', '.tif', '.tiff', '.webp',
};

/// Folders looked into before a tree counts as more than a clip's.
const _maxFolders = 60;

/// Files seen before a tree counts as more than a clip's.
const _maxFiles = 5000;

bool _isWithin(String folder, String path) => path == folder || path.startsWith(folder == '/' ? '/' : '$folder/');

String _trimmed(String path) => path.length > 1 && path.endsWith('/') ? path.substring(0, path.length - 1) : path;

/// Finds the folder that deleting a video should take with it.
///
/// [videoFiles] are the video's own files and [libraryRoots] the folders the
/// server's libraries are made of, both as paths on the NAS. The folder is
/// removable when, at any depth, it holds no other video, or a single one
/// with "sample" in its name. Anything that cannot be established keeps it.
Future<ContainingFolder> findContainingFolder({
  required SynologyFileStation nas,
  required Set<String> videoFiles,
  required List<String> libraryRoots,
}) async {
  const keep = ContainingFolder.keep;
  final paths = p.posix;
  // Normalised, so that a `..` cannot name a folder other than it seems to.
  if (videoFiles.isEmpty || videoFiles.any((file) => !paths.isAbsolute(file) || paths.normalize(file) != file)) {
    return keep(FolderKeepReason.unknownLocation);
  }
  final folders = {for (final file in videoFiles) paths.dirname(file)};
  if (folders.length != 1) return keep(FolderKeepReason.severalFolders);
  final folder = folders.single;

  // Without the libraries' folders there is no telling whether this is one.
  if (libraryRoots.isEmpty) return keep(FolderKeepReason.checkFailed);
  if (libraryRoots.any((root) => _isWithin(folder, _trimmed(root)))) return keep(FolderKeepReason.libraryFolder);

  SynologyShare? share;
  for (final candidate in await nas.listShares()) {
    if (!_isWithin(_trimmed(candidate.realPath), folder)) continue;
    if (share == null || candidate.realPath.length > share.realPath.length) share = candidate;
  }
  if (share == null) return keep(FolderKeepReason.unknownLocation);
  final realPath = _trimmed(share.realPath);
  if (folder == realPath) return keep(FolderKeepReason.libraryFolder);
  final nasFolder = '${_trimmed(share.path)}${folder.substring(realPath.length)}';

  final own = {for (final file in videoFiles) '$nasFolder/${paths.basename(file)}'};
  final otherVideos = <String>[];
  final seenOwn = <String>{};
  var otherFiles = 0;
  var photos = 0;
  var visited = 0;
  final pending = [nasFolder];
  while (pending.isNotEmpty) {
    if (++visited > _maxFolders) return keep(FolderKeepReason.tooLarge);
    for (final entry in await nas.list(pending.removeLast())) {
      if (entry.isFolder) {
        // DSM's own thumbnails of the files here.
        if (entry.name != '@eaDir') pending.add(entry.path);
        continue;
      }
      if (own.contains(entry.path)) {
        seenOwn.add(entry.path);
        continue;
      }
      if (++otherFiles > _maxFiles) return keep(FolderKeepReason.tooLarge);
      final extension = paths.extension(entry.name).toLowerCase();
      if (_videoExtensions.contains(extension)) otherVideos.add(entry.name);
      if (_photoExtensions.contains(extension)) photos++;
    }
  }
  // A folder without the video in it is not the folder it was played from.
  if (seenOwn.length != own.length) return keep(FolderKeepReason.unknownLocation);

  final onlyASample = otherVideos.length == 1 && otherVideos.single.toLowerCase().contains('sample');
  if (otherVideos.isNotEmpty && !onlyASample) return keep(FolderKeepReason.otherVideos);
  return ContainingFolder.removable(
    path: nasFolder,
    name: paths.basename(folder),
    otherFiles: otherFiles,
    photos: photos,
  );
}

/// Deletes [folder], unless what is in it has changed since it was looked at.
///
/// The video itself is already gone, deleted by the server, so nothing but
/// at most the sample may be left of the videos. Completes quietly when the
/// server removed the folder along with the video.
Future<void> removeContainingFolder({required SynologyFileStation nas, required ContainingFolder folder}) async {
  final root = folder.path!;
  final videos = <String>[];
  var files = 0;
  final pending = [root];
  while (pending.isNotEmpty) {
    final current = pending.removeLast();
    final List<SynologyEntry> entries;
    try {
      entries = await nas.list(current);
    } on SynologyException catch (e) {
      if (e.isNotFound && current == root) return;
      rethrow;
    }
    for (final entry in entries) {
      if (entry.isFolder) {
        if (entry.name != '@eaDir') pending.add(entry.path);
        continue;
      }
      files++;
      if (_videoExtensions.contains(p.posix.extension(entry.name).toLowerCase())) videos.add(entry.name);
    }
  }
  final onlyASample = videos.length == 1 && videos.single.toLowerCase().contains('sample');
  if (files > folder.otherFiles || (videos.isNotEmpty && !onlyASample)) {
    throw StateError('The folder changed since it was checked');
  }
  await nas.deleteFolder(root);
}
