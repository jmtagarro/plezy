import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/strings.g.dart';
import '../media/media_item.dart';
import '../media/media_item_labels.dart';
import '../models/hotkey_model.dart';
import '../services/nas/containing_folder.dart';
import '../services/video_deletion.dart';
import '../utils/app_logger.dart';
import '../utils/delete_impact.dart';
import '../utils/dialogs.dart';
import 'dialog_action_button.dart';
import 'loading_indicator_box.dart';

typedef DeleteVideoAnswer = ({VideoDeletePlan plan, bool withFolder});

/// Asks whether to delete [item], and completes with what to delete, or null
/// when nothing is.
///
/// [hotKey], the shortcut that opened the dialog, confirms it, and with Shift
/// deletes the folder of a video that is in an album. Pressed while [plan] is
/// still being made, it confirms once the plan holds no surprise.
/// [hotKeyLabel] writes a shortcut out on the buttons, where there is a
/// keyboard to press it on.
Future<DeleteVideoAnswer?> showDeleteVideoDialog(
  BuildContext context, {
  required MediaItem item,
  required Future<VideoDeletePlan> plan,
  HotKey? hotKey,
  String Function(HotKey hotKey)? hotKeyLabel,
}) => showScopedDialog<DeleteVideoAnswer>(
  context: context,
  builder: (_) => DeleteVideoDialog(item: item, plan: plan, hotKey: hotKey, hotKeyLabel: hotKeyLabel),
);

class DeleteVideoDialog extends StatefulWidget {
  const DeleteVideoDialog({super.key, required this.item, required this.plan, this.hotKey, this.hotKeyLabel});

  final MediaItem item;
  final Future<VideoDeletePlan> plan;
  final HotKey? hotKey;
  final String Function(HotKey hotKey)? hotKeyLabel;

  @override
  State<DeleteVideoDialog> createState() => _DeleteVideoDialogState();
}

class _DeleteVideoDialogState extends State<DeleteVideoDialog> {
  VideoDeletePlan? _plan;
  bool _planFailed = false;

  /// Confirmed before the plan was there.
  bool _confirmedEarly = false;
  bool _answered = false;

  @override
  void initState() {
    super.initState();
    // Not a focus handler: the shortcut confirms wherever focus is.
    HardwareKeyboard.instance.addHandler(_handleKey);
    widget.plan.then(_showPlan, onError: _showPlanFailure);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    super.dispose();
  }

  void _showPlan(VideoDeletePlan plan) {
    if (!mounted) return;
    final confirm = _confirmedEarly && !plan.needsReading;
    setState(() {
      _plan = plan;
      _confirmedEarly = false;
    });
    if (confirm) _answer(withFolder: plan.removesFolder);
  }

  void _showPlanFailure(Object error, StackTrace stackTrace) {
    appLogger.e('Could not work out what deleting the video removes', error: error, stackTrace: stackTrace);
    if (mounted) setState(() => _planFailed = true);
  }

  bool get _isOnTop => ModalRoute.of(context)?.isCurrent ?? false;

  bool _handleKey(KeyEvent event) {
    final hotKey = widget.hotKey;
    if (hotKey == null || !mounted || event.physicalKey != hotKey.key || !_isOnTop) return false;
    // The key held down from opening the dialog repeats, and confirms nothing.
    if (event is! KeyDownEvent) return true;
    final keyboard = HardwareKeyboard.instance;
    final modifiers = hotKey.modifiers ?? const <HotKeyModifier>[];
    if (keyboard.isControlPressed != modifiers.contains(HotKeyModifier.control) ||
        keyboard.isAltPressed != modifiers.contains(HotKeyModifier.alt) ||
        keyboard.isMetaPressed != modifiers.contains(HotKeyModifier.meta)) {
      return false;
    }
    final asksForFolder = keyboard.isShiftPressed != modifiers.contains(HotKeyModifier.shift);
    final plan = _plan;
    if (plan == null) {
      if (!asksForFolder && !_planFailed) setState(() => _confirmedEarly = true);
    } else if (plan.allowed) {
      if (!asksForFolder) {
        _answer(withFolder: plan.removesFolder);
      } else if (plan.folder.isRemovable) {
        _answer(withFolder: true);
      }
    }
    return true;
  }

  void _answer({required bool withFolder}) {
    final plan = _plan;
    if (_answered || plan == null || !_isOnTop) return;
    _answered = true;
    Navigator.pop<DeleteVideoAnswer>(context, (plan: plan, withFolder: withFolder));
  }

  /// [label] with the shortcut that does the same.
  String _withHotKey(String label, {bool shifted = false}) {
    final hotKey = widget.hotKey;
    final write = widget.hotKeyLabel;
    if (hotKey == null || write == null) return label;
    final modifiers = [...?hotKey.modifiers];
    if (shifted && !modifiers.remove(HotKeyModifier.shift)) modifiers.add(HotKeyModifier.shift);
    return '$label (${write(HotKey(key: hotKey.key, modifiers: modifiers))})';
  }

  String _folderText(ContainingFolder folder) => switch (folder.keepReason) {
    null when folder.isAlbum => t.deleteVideo.folderIsAlbum(folder: folder.name, n: folder.photos),
    null when folder.otherFiles == 0 => t.deleteVideo.folderDeleted(folder: folder.name),
    null => t.deleteVideo.folderDeletedWithFiles(folder: folder.name, n: folder.otherFiles),
    FolderKeepReason.otherVideos => t.deleteVideo.folderHasOtherVideos,
    FolderKeepReason.libraryFolder => t.deleteVideo.folderIsLibrary,
    FolderKeepReason.tooLarge => t.deleteVideo.folderTooLarge,
    FolderKeepReason.severalFolders => t.deleteVideo.severalFolders,
    FolderKeepReason.notConnected => t.deleteVideo.nasNotConnected,
    FolderKeepReason.unknownLocation => t.deleteVideo.folderUnknown,
    FolderKeepReason.checkFailed => t.deleteVideo.folderCheckFailed,
  };

  List<Widget> _planDetails(ThemeData theme, VideoDeletePlan plan) {
    final scheme = theme.colorScheme;
    if (!plan.allowed) {
      return [Text(t.deleteVideo.notAllowed, style: TextStyle(color: scheme.error))];
    }
    final warnings = [
      if (plan.impact.isUnverified)
        switch (plan.impact.reason) {
          DeleteImpactUnverifiedReason.noFileInfo => t.mediaMenu.deleteScopeUnverifiedNoFileInfo,
          _ => t.mediaMenu.deleteScopeUnverifiedProbeFailed,
        }
      else ...[
        if (plan.impact.files.length > 1) t.mediaMenu.deleteMultiPartWarning(n: plan.impact.files.length),
        if (plan.impact.sharedWith.isNotEmpty) ...[
          t.mediaMenu.deleteSharedFileHeading(n: plan.impact.sharedWith.length),
          for (final sibling in plan.impact.sharedWith) '• ${formatMediaTargetLabel(sibling)}',
        ],
      ],
      if (plan.removesFolder) _folderText(plan.folder),
    ];
    return [
      if (warnings.isNotEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.errorContainer,
            borderRadius: const BorderRadius.all(Radius.circular(8)),
          ),
          child: Text(warnings.join('\n'), style: TextStyle(color: scheme.onErrorContainer)),
        ),
      if (warnings.isNotEmpty && !plan.removesFolder) const SizedBox(height: 12),
      if (!plan.removesFolder) Text(_folderText(plan.folder)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plan = _plan;
    final canDelete = plan?.allowed ?? false;
    final destructive = FilledButton.styleFrom(
      backgroundColor: theme.colorScheme.error,
      foregroundColor: theme.colorScheme.onError,
    );
    return AlertDialog(
      title: Text(t.deleteVideo.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t.mediaMenu.confirmDeleteTarget(title: formatMediaTargetLabel(widget.item))),
            const SizedBox(height: 16),
            if (_planFailed)
              Text(t.mediaMenu.mediaFailedToDelete, style: TextStyle(color: theme.colorScheme.error))
            else if (plan == null)
              Row(
                children: [
                  const LoadingIndicatorBox(),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_confirmedEarly ? t.deleteVideo.deletingOnceChecked : t.deleteVideo.checking)),
                ],
              )
            else
              ..._planDetails(theme, plan),
          ],
        ),
      ),
      actions: [
        DialogActionButton(autofocus: true, onPressed: () => Navigator.pop(context), label: t.common.cancel),
        if (canDelete && plan!.folder.isRemovable && plan.folder.isAlbum)
          DialogActionButton(
            onPressed: () => _answer(withFolder: true),
            label: _withHotKey(t.deleteVideo.deleteFolder, shifted: true),
            style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          ),
        DialogActionButton(
          onPressed: canDelete ? () => _answer(withFolder: plan!.removesFolder) : null,
          label: _withHotKey(
            plan != null && plan.removesFolder ? t.deleteVideo.deleteWithFolder : t.deleteVideo.deleteVideo,
          ),
          isPrimary: true,
          style: destructive,
        ),
      ],
    );
  }
}
