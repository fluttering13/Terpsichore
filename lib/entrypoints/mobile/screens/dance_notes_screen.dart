import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_android/video_player_android.dart';

import '../../../core/shared_video_playback/video_source.dart';
import '../../../core/shared_video_playback/time_range.dart';
import '../../../infrastructure/engagement/emotion_backmail_service.dart';
import '../../../infrastructure/media/local_video_picker.dart';
import '../../../infrastructure/saved_projects/dance_note_backup.dart';
import '../../../infrastructure/saved_projects/local_dance_note_store.dart';
import '../../../infrastructure/saved_projects/project_media_store.dart';
import '../../../infrastructure/video_playback/local_video_controller.dart';
import '../widgets/dance_note_dictation_dialog.dart';
import '../widgets/dance_note_segment_scrubber.dart';
import '../widgets/time_text.dart';
import '../widgets/video_trim_slider.dart';

String _text(String chinese, String english) =>
    EmotionBackmailService.language.value == AppLanguage.english
    ? english
    : chinese;

const _store = LocalDanceNoteStore();
const _backup = DanceNoteBackup();

enum _BackupAction { export, import }

String _segmentTime(Duration time) {
  final minutes = time.inMinutes.toString().padLeft(2, '0');
  final seconds = (time.inSeconds % 60).toString().padLeft(2, '0');
  final millis = (time.inMilliseconds % 1000).toString().padLeft(3, '0');
  return '$minutes:$seconds.$millis';
}

String _segmentLabel(DanceNoteSegment segment) =>
    '${_segmentTime(segment.start)} – ${_segmentTime(segment.end)}';

Future<void> _openSegment(
  BuildContext context,
  VideoSource source,
  DanceNoteSegment segment,
  String note,
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: Row(
      children: [
        Expanded(child: Text(_text('播放片段', 'Play segment'))),
        IconButton(
          tooltip: _text('關閉', 'Close'),
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: _NoteVideo(source: source, segment: segment, note: note),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_text('關閉', 'Close')),
      ),
    ],
  ),
);

Future<DanceNoteSegment?> _editSegment(
  BuildContext context,
  VideoSource source,
  DanceNoteSegment? segment,
) => showDialog<DanceNoteSegment>(
  context: context,
  builder: (context) => AlertDialog(
    title: Row(
      children: [
        Expanded(child: Text(_text('設定時間段', 'Set video range'))),
        IconButton(
          tooltip: _text('關閉', 'Close'),
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
    scrollable: true,
    content: SizedBox(
      width: 480,
      child: _NoteVideo(
        source: source,
        showLabel: false,
        editingRange: true,
        initialRange: segment,
        onAddSegment: (range) => Navigator.pop(context, range),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_text('取消', 'Cancel')),
      ),
    ],
  ),
);

Future<bool> _confirmDelete(BuildContext context, DanceNote note) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(_text('刪除筆記？', 'Delete note?')),
      content: Text(note.title),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(_text('取消', 'Cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(_text('刪除', 'Delete')),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  try {
    await _store.delete(note);
    return true;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _text('無法刪除筆記，請重試', 'Could not delete note. Try again.'),
          ),
        ),
      );
    }
    return false;
  }
}

final class DanceNotesScreen extends StatefulWidget {
  const DanceNotesScreen({super.key});

  @override
  State<DanceNotesScreen> createState() => _DanceNotesScreenState();
}

final class _DanceNotesScreenState extends State<DanceNotesScreen> {
  Future<List<DanceNote>> _notes = _store.load();
  final _search = TextEditingController();
  final _firstFrames = <String, Future<Uint8List?>>{};
  String _query = '';
  bool _showPanes = false;
  bool _creating = false;
  bool _backupBusy = false;

  Future<void> _transferBackup(_BackupAction action) async {
    if (_backupBusy || _creating) return;
    final exporting = action == _BackupAction.export;
    setState(() => _backupBusy = true);
    try {
      if (exporting) {
        await _exportBackup();
      } else {
        final selection = await FilePicker.pickFile(
          dialogTitle: _text('選擇筆記備份 ZIP', 'Select a dance notes backup ZIP'),
          type: FileType.custom,
          allowedExtensions: ['zip'],
        );
        if (selection == null || !mounted) return;
        final path = selection.path;
        if (path == null) throw StateError('Backup file has no local path');
        final count = await _backup.importZip(path);
        if (!mounted) return;
        _search.clear();
        setState(() {
          _query = '';
          _notes = _store.load();
        });
        _backupMessage(_text('已匯入 $count 則筆記', 'Imported $count notes'));
      }
    } catch (error, stack) {
      debugPrint('Dance note backup ${action.name} failed: $error\n$stack');
      _backupMessage(
        exporting
            ? _text(
                '無法匯出筆記備份，請確認影片仍可開啟',
                'Could not export backup. Check that your videos are available.',
              )
            : _text(
                '無法匯入，請選擇舞者筆記匯出的 ZIP 並確認儲存空間足夠',
                'Could not import. Select a ZIP exported by Dance Notes and check your available storage.',
              ),
      );
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _exportBackup() async {
    final mobile =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final destination = mobile
        ? null
        : await FilePicker.getDirectoryPath(
            dialogTitle: _text('選擇備份儲存位置', 'Choose a folder for the backup'),
          );
    if (!mounted || (!mobile && destination == null)) return;
    final zip = await _backup.exportZip();
    if (zip == null) {
      _backupMessage(_text('目前沒有可匯出的筆記', 'There are no notes to export'));
      return;
    }
    if (!mounted) return;
    final name = zip.uri.pathSegments.last;
    if (!mobile) {
      try {
        final folder = Directory(destination!);
        await zip.copy(File.fromUri(folder.absolute.uri.resolve(name)).path);
        _backupMessage(_text('已匯出 $name', 'Exported $name'));
      } finally {
        await zip.delete();
      }
      return;
    }
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(zip.path, mimeType: 'application/zip')],
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  void _backupMessage(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_creating || _backupBusy) return;
    setState(() => _creating = true);
    try {
      final draft = await _store.loadDraft();
      if (!mounted) return;
      final saved = await Navigator.of(context).push<DanceNote>(
        MaterialPageRoute(
          builder: (_) => _NoteEditor(draft: draft, onChanged: _reload),
        ),
      );
      if (saved != null && mounted) {
        _search.clear();
        setState(() {
          _query = '';
          _notes = _store.load();
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _text('無法讀取草稿，請重試', 'Could not open draft. Try again.'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _open(DanceNote note) async {
    if (_backupBusy) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _NotePreview(note: note, onSaved: _reload),
      ),
    );
  }

  void _reload() {
    final notes = _store.load();
    setState(() {
      _notes = notes;
    });
  }

  Future<void> _delete(DanceNote note) async {
    if (_backupBusy) return;
    if (await _confirmDelete(context, note) && mounted) _reload();
  }

  Future<Uint8List?> _firstFrame(VideoSource source) =>
      _firstFrames.putIfAbsent(source.path, () async {
        try {
          return await _store.captureCover(source, Duration.zero);
        } catch (_) {
          return null;
        }
      });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_text('舞者筆記', 'Dance notes')),
      actions: [
        PopupMenuButton<_BackupAction>(
          enabled: !_backupBusy && !_creating,
          tooltip: _text('備份與匯入', 'Backup and import'),
          icon: const Icon(Icons.import_export),
          onSelected: _transferBackup,
          itemBuilder: (context) => [
            PopupMenuItem(
              value: _BackupAction.export,
              child: Text(_text('匯出筆記 ZIP', 'Export notes ZIP')),
            ),
            PopupMenuItem(
              value: _BackupAction.import,
              child: Text(_text('匯入筆記 ZIP', 'Import notes ZIP')),
            ),
          ],
        ),
      ],
      bottom: _backupBusy
          ? const PreferredSize(
              preferredSize: Size.fromHeight(4),
              child: LinearProgressIndicator(),
            )
          : null,
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _creating || _backupBusy ? null : _create,
      icon: const Icon(Icons.add),
      label: Text(_text('新增筆記', 'New note')),
    ),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    onChanged: (query) => setState(() => _query = query),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: _text(
                        '搜尋筆記、標籤或日期',
                        'Search notes, tags or dates',
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  isSelected: _showPanes,
                  tooltip: _showPanes
                      ? _text('切換至列表', 'Switch to list')
                      : _text('切換至窗格', 'Switch to panes'),
                  onPressed: () => setState(() => _showPanes = !_showPanes),
                  icon: const Icon(Icons.grid_view),
                  selectedIcon: const Icon(Icons.view_list_outlined),
                ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder(
              future: _notes,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: _reload,
                      child: Text(_text('讀取失敗，點此重試', 'Load failed. Retry')),
                    ),
                  );
                }
                final notes = snapshot.data!;
                final results = notes
                    .where((note) => note.matches(_query))
                    .toList();
                if (results.isEmpty) {
                  return Center(
                    child: Text(
                      notes.isEmpty
                          ? _text('還沒有筆記', 'No notes yet')
                          : _text('找不到符合的筆記', 'No matching notes'),
                    ),
                  );
                }
                if (_showPanes) {
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 88),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 240,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          mainAxisExtent: 190,
                        ),
                    itemCount: results.length,
                    itemBuilder: (context, index) {
                      final note = results[index];
                      return _NotePane(
                        key: ValueKey(note.id),
                        note: note,
                        firstFrame: _firstFrame,
                        onOpen: () => _open(note),
                        onDelete: () => _delete(note),
                      );
                    },
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 88),
                  itemCount: results.length,
                  itemBuilder: (context, index) {
                    final note = results[index];
                    return Card(
                      child: ListTile(
                        leading: Icon(
                          note.videos.isEmpty
                              ? Icons.notes
                              : Icons.video_library_outlined,
                        ),
                        title: Text(note.title),
                        subtitle: Text(
                          [
                            note.creationTimeText,
                            if (note.tags.isNotEmpty)
                              note.tags.map((tag) => '#$tag').join('  '),
                          ].join('\n'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        isThreeLine: note.tags.isNotEmpty,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _open(note),
                        onLongPress: () => _delete(note),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

final class _NotePane extends StatelessWidget {
  const _NotePane({
    required this.note,
    required this.firstFrame,
    required this.onOpen,
    required this.onDelete,
    super.key,
  });

  final DanceNote note;
  final Future<Uint8List?> Function(VideoSource) firstFrame;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = note.entries.firstOrNull;
    final video =
        note.videos.where((video) => video.cover != null).firstOrNull ??
        note.videos.firstOrNull;
    final summary =
        video?.source.label ??
        (entry == null
            ? null
            : (entry.title.isEmpty ? entry.body : entry.title));
    final cover = video?.cover;
    final placeholder = Center(
      child: Icon(
        video == null ? Icons.notes : Icons.play_circle_outline,
        color: theme.colorScheme.onSecondaryContainer,
        size: 30,
      ),
    );
    Widget coverImage(Uint8List bytes) => SizedBox.expand(
      child: Image.memory(
        bytes,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => placeholder,
      ),
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        onLongPress: onDelete,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: cover != null
                        ? coverImage(cover)
                        : video == null
                        ? placeholder
                        : FutureBuilder<Uint8List?>(
                            key: ValueKey(video.source.path),
                            future: firstFrame(video.source),
                            builder: (context, snapshot) =>
                                switch (snapshot.data) {
                                  final bytes? => coverImage(bytes),
                                  null => placeholder,
                                },
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                note.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
              Text(
                note.creationTimeText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
              if (summary != null)
                Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (note.tags.isNotEmpty)
                Text(
                  note.tags.map((tag) => '#$tag').join('  '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _NoteEditor extends StatefulWidget {
  const _NoteEditor({this.note, this.draft, this.onChanged});

  final DanceNote? note;
  final ({DanceNote note, String pendingTag})? draft;
  final VoidCallback? onChanged;

  @override
  State<_NoteEditor> createState() => _NoteEditorState();
}

final class _NoteEntryFields {
  _NoteEntryFields([DanceNoteEntry? entry])
    : title = TextEditingController(text: entry?.title),
      body = TextEditingController(text: entry?.body),
      segment = entry?.segment;

  final TextEditingController title;
  final TextEditingController body;
  DanceNoteSegment? segment;

  DanceNoteEntry snapshot({required bool trim}) => DanceNoteEntry(
    title: trim ? title.text.trim() : title.text,
    body: trim ? body.text.trim() : body.text,
    segment: segment,
  );

  void dispose() {
    title.dispose();
    body.dispose();
  }
}

final class _NoteEntryGroup {
  _NoteEntryGroup(List<DanceNoteEntry> entries, {this.source, this.cover})
    : entries = entries.map((entry) => _NoteEntryFields(entry)).toList();

  final VideoSource? source;
  Uint8List? cover;
  final List<_NoteEntryFields> entries;

  List<DanceNoteEntry> snapshot({required bool trim}) => [
    for (final fields in entries)
      if (fields.snapshot(trim: trim) case final entry
          when !trim ||
              entry.title.isNotEmpty ||
              entry.body.isNotEmpty ||
              entry.segment != null)
        entry,
  ];
}

typedef _NoteEditorRow = ({_NoteEntryGroup group, _NoteEntryFields? entry});

final class _NoteEditorState extends State<_NoteEditor> {
  final _form = GlobalKey<FormState>();
  DanceNote? get _initialNote => widget.note ?? widget.draft?.note;
  late final _createdAt = _initialNote?.createdAt ?? DateTime.now();
  late final _id =
      _initialNote?.id ?? _createdAt.microsecondsSinceEpoch.toString();
  late final _title = TextEditingController(text: _initialNote?.title);
  late final _tagInput = TextEditingController(text: widget.draft?.pendingTag);
  late final _tags = {
    for (final tag in _initialNote?.tags ?? <String>[]) tag.toLowerCase(): tag,
  };
  late final _general = _NoteEntryGroup(_initialNote?.entries ?? []);
  late final _videos = [
    for (final video in _initialNote?.videos ?? <DanceNoteVideo>[])
      _NoteEntryGroup(video.entries, source: video.source, cover: video.cover),
  ];
  bool _saving = false;
  bool _videoBusy = false;
  bool _dictating = false;
  bool _segmentDialogOpen = false;
  bool _draftWriteFailed = false;

  bool get _dictationSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> _dictate(_NoteEntryFields entry) async {
    if (_dictating || _saving) return;
    final controller = entry.body;
    final value = controller.value;
    FocusScope.of(context).unfocus();
    setState(() => _dictating = true);
    try {
      final speech = await showDanceNoteDictation(
        context,
        EmotionBackmailService.language.value,
      );
      if (!mounted || speech == null) return;
      final selection = value.selection;
      final hasSelection =
          selection.isValid && selection.end <= value.text.length;
      final before = value.text.substring(
        0,
        hasSelection ? selection.start : value.text.length,
      );
      final after = hasSelection ? value.text.substring(selection.end) : '';
      final leading = _needsSpace(before, speech) ? ' ' : '';
      final trailing = _needsSpace(speech, after) ? ' ' : '';
      final inserted = '$before$leading$speech$trailing';
      controller.value = TextEditingValue(
        text: '$inserted$after',
        selection: TextSelection.collapsed(offset: inserted.length),
      );
      await _keepDraft();
    } finally {
      if (mounted) setState(() => _dictating = false);
    }
  }

  static final _latinWord = RegExp(r'[A-Za-z0-9]');

  bool _needsSpace(String before, String after) =>
      before.isNotEmpty &&
      after.isNotEmpty &&
      _latinWord.hasMatch(before[before.length - 1]) &&
      _latinWord.hasMatch(after[0]);

  DanceNote _snapshot({required bool trim}) => DanceNote(
    id: _id,
    createdAt: _createdAt,
    title: trim ? _title.text.trim() : _title.text,
    tags: _tags.values.toList(),
    entries: _general.snapshot(trim: trim),
    videos: [
      for (final group in _videos)
        DanceNoteVideo(
          source: group.source!,
          cover: group.cover,
          entries: group.snapshot(trim: trim),
        ),
    ],
  );

  Future<void> _keepDraft() async {
    if (widget.note != null || _saving) return;
    try {
      await _store.saveDraft(_snapshot(trim: false), _tagInput.text);
      _draftWriteFailed = false;
    } catch (_) {
      if (mounted && !_draftWriteFailed) {
        _message(_text('無法保留草稿', 'Could not keep draft'));
      }
      _draftWriteFailed = true;
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _tagInput.dispose();
    for (final group in [_general, ..._videos]) {
      for (final entry in group.entries) {
        entry.dispose();
      }
    }
    super.dispose();
  }

  void _message(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _pick() async {
    setState(() => _videoBusy = true);
    try {
      final selected = await const LocalVideoPicker().pick();
      if (selected == null || !mounted) return;
      final source = widget.note == null
          ? await const ProjectMediaStore().persistVideo(selected)
          : selected;
      if (!mounted) return;
      setState(() => _videos.add(_NoteEntryGroup([], source: source)));
      await _keepDraft();
    } catch (_) {
      if (mounted) _message(_text('無法開啟影片', 'Could not open video'));
    } finally {
      if (mounted) setState(() => _videoBusy = false);
    }
  }

  Future<void> _setCover(_NoteEntryGroup group, Duration position) async {
    if (_videoBusy || _saving) return;
    setState(() => _videoBusy = true);
    try {
      final cover = await _store.captureCover(group.source!, position);
      if (!mounted) return;
      setState(() => group.cover = cover);
      await _keepDraft();
    } catch (_) {
      if (mounted) {
        _message(_text('無法擷取影片封面，請重試', 'Could not capture cover. Try again.'));
      }
    } finally {
      if (mounted) setState(() => _videoBusy = false);
    }
  }

  void _addTag() {
    if (_saving) return;
    final tag = _tagInput.text.trim().replaceFirst(RegExp(r'^#+'), '').trim();
    if (tag.isEmpty) return;
    setState(() => _tags.putIfAbsent(tag.toLowerCase(), () => tag));
    _tagInput.clear();
    _keepDraft();
  }

  Future<void> _save() async {
    if (_saving || _videoBusy || !_form.currentState!.validate()) return;
    _addTag();
    final draft = _snapshot(trim: true);
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      final saved = await _store.save(draft);
      if (!mounted) return;
      final navigator = Navigator.of(context);
      final onChanged = widget.onChanged;
      if (onChanged == null) {
        navigator.pop(saved);
      } else {
        var showFirstSaveMessage = false;
        try {
          showFirstSaveMessage = await _store.claimFirstSaveMessage(saved);
        } catch (error) {
          debugPrint('Unable to claim first dance note message: $error');
        }
        try {
          await _store.clearDraft();
        } catch (_) {
          // A draft with a saved ID is ignored when reopening the editor.
        }
        if (!mounted) return;
        final messenger = ScaffoldMessenger.of(context);
        navigator.pushReplacement<void, DanceNote>(
          MaterialPageRoute(
            builder: (_) => _NotePreview(note: saved, onSaved: onChanged),
          ),
          result: saved,
        );
        if (showFirstSaveMessage) {
          messenger.showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 7),
              content: Text(
                _text(
                  '不錯。看來你的雙腿終於開始理解本女神的教導了。',
                  "Not bad. It seems your legs are finally beginning to understand this goddess's teaching.",
                ),
              ),
            ),
          );
        }
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      _message(_text('儲存失敗，請重試', 'Could not save. Try again.'));
    }
  }

  void _removeEntry(_NoteEntryGroup group, _NoteEntryFields entry) {
    setState(() => group.entries.remove(entry));
    _keepDraft();
    WidgetsBinding.instance.addPostFrameCallback((_) => entry.dispose());
  }

  void _removeVideo(_NoteEntryGroup group) {
    setState(() {
      for (final entry in group.entries) {
        entry.segment = null;
      }
      _general.entries.addAll(group.entries);
      _videos.remove(group);
    });
    _keepDraft();
  }

  void _moveEntry(List<_NoteEditorRow> rows, int oldIndex, int newIndex) {
    final from = rows[oldIndex];
    final entry = from.entry;
    if (_saving || entry == null || oldIndex == newIndex) return;
    final remaining = [...rows]..removeAt(oldIndex);
    final before = newIndex == 0 ? null : remaining[newIndex - 1];
    final target = before?.group ?? _general;
    if (target != from.group && entry.segment != null) {
      _message(
        _text(
          '請先移除時間段再移至其他群組',
          'Remove the range before moving to another group',
        ),
      );
      return;
    }
    setState(() {
      from.group.entries.remove(entry);
      final previous = before?.entry;
      final index = previous == null ? 0 : target.entries.indexOf(previous) + 1;
      target.entries.insert(index, entry);
    });
    _keepDraft();
  }

  Future<void> _changeSegment(
    VideoSource source,
    _NoteEntryFields entry,
  ) async {
    setState(() => _segmentDialogOpen = true);
    try {
      final segment = await _editSegment(context, source, entry.segment);
      if (!mounted || segment == null) return;
      setState(() => entry.segment = segment);
      await _keepDraft();
    } finally {
      if (mounted) setState(() => _segmentDialogOpen = false);
    }
  }

  Future<void> _playSegment(
    VideoSource source,
    DanceNoteSegment segment,
    String note,
  ) async {
    setState(() => _segmentDialogOpen = true);
    try {
      await _openSegment(context, source, segment, note);
    } finally {
      if (mounted) setState(() => _segmentDialogOpen = false);
    }
  }

  void _addSegmentEntry(_NoteEntryGroup group, DanceNoteSegment segment) {
    setState(() {
      group.entries.add(
        _NoteEntryFields(DanceNoteEntry(body: '', segment: segment)),
      );
    });
    _keepDraft();
  }

  Widget _buildGroup(_NoteEntryGroup group) {
    final source = group.source;
    final cover = group.cover;
    final theme = Theme.of(context);
    return Padding(
      key: ObjectKey(group),
      padding: const EdgeInsets.only(top: 24, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (source == null)
            Text(
              _text('一般筆記條目', 'General entries'),
              style: theme.textTheme.titleMedium,
            )
          else
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                key: PageStorageKey(source.id),
                leading: cover != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.memory(
                          cover,
                          width: 48,
                          height: 36,
                          fit: BoxFit.cover,
                          semanticLabel: _text('影片封面', 'Video cover'),
                        ),
                      )
                    : const Icon(Icons.play_circle_outline),
                title: Text(
                  source.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                childrenPadding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                children: [
                  _NoteVideo(
                    source: source,
                    showLabel: false,
                    active:
                        !_saving &&
                        !_videoBusy &&
                        !_dictating &&
                        !_segmentDialogOpen,
                    onSetCover: (position) => _setCover(group, position),
                    onAddSegment: (segment) => _addSegmentEntry(group, segment),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton.icon(
                      onPressed: _saving || _videoBusy
                          ? null
                          : () => _removeVideo(group),
                      icon: const Icon(Icons.link_off),
                      label: Text(_text('移除影片連結', 'Remove video link')),
                    ),
                  ),
                ],
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _saving
                  ? null
                  : () {
                      setState(() => group.entries.add(_NoteEntryFields()));
                      _keepDraft();
                    },
              icon: const Icon(Icons.add),
              label: Text(_text('新增筆記條目', 'Add note entry')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEntry(_NoteEntryGroup group, _NoteEntryFields entry, int index) {
    final source = group.source;
    final segment = entry.segment;
    return Card.outlined(
      key: ObjectKey(entry),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 12, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ReorderableDelayedDragStartListener(
              index: index,
              enabled: !_saving,
              child: Tooltip(
                message: _text('長按拖曳條目', 'Press and hold to move entry'),
                triggerMode: TooltipTriggerMode.manual,
                child: const SizedBox.square(
                  dimension: 44,
                  child: Icon(Icons.drag_handle),
                ),
              ),
            ),
            Expanded(
              child: Column(
                children: [
                  TextField(
                    controller: entry.title,
                    onChanged: (_) => _keepDraft(),
                    readOnly: _saving,
                    decoration: InputDecoration(
                      labelText: _text('條目標題', 'Entry title'),
                      suffixIcon: IconButton(
                        tooltip: _text('移除條目', 'Remove entry'),
                        onPressed: _saving
                            ? null
                            : () => _removeEntry(group, entry),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: entry.body,
                    onChanged: (_) => _keepDraft(),
                    readOnly: _saving,
                    minLines: 2,
                    maxLines: 6,
                    decoration: InputDecoration(
                      labelText: _text('條目內容', 'Entry contents'),
                      suffixIcon: _dictationSupported
                          ? IconButton(
                              tooltip: _text('語音輸入', 'Dictation'),
                              onPressed: _saving || _dictating
                                  ? null
                                  : () => _dictate(entry),
                              icon: const Icon(Icons.mic_none),
                            )
                          : null,
                    ),
                  ),
                  if (source != null)
                    Row(
                      children: [
                        Expanded(
                          child: TextButton.icon(
                            onPressed: _saving
                                ? null
                                : () => _changeSegment(source, entry),
                            icon: const Icon(Icons.schedule),
                            label: Text(
                              segment == null
                                  ? _text('設定影片時間段', 'Set video range')
                                  : _segmentLabel(segment),
                            ),
                          ),
                        ),
                        if (segment != null) ...[
                          IconButton(
                            tooltip: _text('播放時間段', 'Play range'),
                            onPressed: _saving
                                ? null
                                : () => _playSegment(
                                    source,
                                    segment,
                                    entry.body.text,
                                  ),
                            icon: const Icon(Icons.play_circle_outline),
                          ),
                          IconButton(
                            tooltip: _text('移除時間段', 'Remove range'),
                            onPressed: _saving
                                ? null
                                : () {
                                    setState(() => entry.segment = null);
                                    _keepDraft();
                                  },
                            icon: const Icon(Icons.link_off),
                          ),
                        ],
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = <_NoteEditorRow>[
      for (final group in [_general, ..._videos]) ...[
        (group: group, entry: null),
        for (final entry in group.entries) (group: group, entry: entry),
      ],
    ];
    return PopScope(
      canPop: !_saving && !_videoBusy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.note == null
                ? _text('新增筆記', 'New note')
                : _text('編輯筆記', 'Edit note'),
          ),
          actions: [
            TextButton(
              onPressed: _saving || _videoBusy ? null : _save,
              child: Text(
                _saving ? _text('儲存中…', 'Saving…') : _text('儲存', 'Save'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Form(
            key: _form,
            child: ReorderableListView.builder(
              padding: const EdgeInsets.all(16),
              buildDefaultDragHandles: false,
              itemCount: rows.length,
              onReorderStart: (_) => FocusScope.of(context).unfocus(),
              onReorderItem: (from, to) => _moveEntry(rows, from, to),
              itemBuilder: (context, index) {
                final row = rows[index];
                final entry = row.entry;
                return entry == null
                    ? _buildGroup(row.group)
                    : _buildEntry(row.group, entry, index);
              },
              header: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _title,
                    onChanged: (_) => _keepDraft(),
                    readOnly: _saving,
                    decoration: InputDecoration(
                      labelText: _text('標題', 'Title'),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? _text('請輸入標題', 'Enter a title')
                        : null,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _text(
                      '建立於 ${DanceNote.formatCreationTime(_createdAt)}',
                      'Created ${DanceNote.formatCreationTime(_createdAt)}',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _tagInput,
                    onChanged: (_) => _keepDraft(),
                    readOnly: _saving,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _addTag(),
                    decoration: InputDecoration(
                      labelText: _text('新增標籤', 'Add tag'),
                      suffixIcon: IconButton(
                        tooltip: _text('加入標籤', 'Add tag'),
                        onPressed: _saving ? null : _addTag,
                        icon: const Icon(Icons.add),
                      ),
                    ),
                  ),
                  if (_tags.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final tag in _tags.entries)
                            InputChip(
                              label: Text(tag.value),
                              deleteButtonTooltipMessage: _text(
                                '移除標籤 ${tag.value}',
                                'Remove tag ${tag.value}',
                              ),
                              onDeleted: _saving
                                  ? null
                                  : () {
                                      setState(() => _tags.remove(tag.key));
                                      _keepDraft();
                                    },
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 16),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: OutlinedButton.icon(
                      onPressed: _saving || _videoBusy ? null : _pick,
                      icon: const Icon(Icons.video_library_outlined),
                      label: Text(_text('新增影片', 'Add video')),
                    ),
                  ),
                  const Divider(height: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _NotePreview extends StatefulWidget {
  const _NotePreview({required this.note, required this.onSaved});

  final DanceNote note;
  final VoidCallback onSaved;

  @override
  State<_NotePreview> createState() => _NotePreviewState();
}

final class _NotePreviewState extends State<_NotePreview> {
  late DanceNote _note = widget.note;
  bool _editing = false;
  bool _deleting = false;
  bool _segmentDialogOpen = false;

  Future<void> _playSegment(
    VideoSource source,
    DanceNoteSegment segment,
    String note,
  ) async {
    setState(() => _segmentDialogOpen = true);
    try {
      await _openSegment(context, source, segment, note);
    } finally {
      if (mounted) setState(() => _segmentDialogOpen = false);
    }
  }

  Future<void> _delete() async {
    if (_deleting || _editing) return;
    setState(() => _deleting = true);
    final deleted = await _confirmDelete(context, _note);
    if (!mounted) return;
    if (deleted) {
      widget.onSaved();
      if (ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    } else {
      setState(() => _deleting = false);
    }
  }

  Future<void> _edit() async {
    setState(() => _editing = true);
    final saved = await Navigator.of(context).push<DanceNote>(
      MaterialPageRoute(builder: (_) => _NoteEditor(note: _note)),
    );
    if (!mounted) return;
    setState(() {
      _editing = false;
      if (saved != null) _note = saved;
    });
    if (saved != null) widget.onSaved();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: GestureDetector(onLongPress: _delete, child: Text(_note.title)),
      actions: [
        IconButton(
          tooltip: _text('編輯筆記', 'Edit note'),
          onPressed: _editing || _deleting ? null : _edit,
          icon: const Icon(Icons.edit_outlined),
        ),
        IconButton(
          tooltip: _text('刪除筆記', 'Delete note'),
          onPressed: _editing || _deleting ? null : _delete,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    ),
    body: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: _delete,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              _text(
                '建立於 ${_note.creationTimeText}',
                'Created ${_note.creationTimeText}',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_note.tags.isNotEmpty)
              Wrap(
                spacing: 8,
                children: [
                  for (final tag in _note.tags) Chip(label: Text(tag)),
                ],
              ),
            if (_note.entries.isNotEmpty && _note.videos.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  _text('一般筆記條目', 'General entries'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            for (final entry in _note.entries) _NotePreviewEntry(entry: entry),
            for (final video in _note.videos) ...[
              Padding(
                key: ValueKey(video.source.id),
                padding: const EdgeInsets.only(top: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Divider(),
                    const SizedBox(height: 8),
                    _NoteVideo(
                      source: video.source,
                      active: !_editing && !_segmentDialogOpen,
                    ),
                  ],
                ),
              ),
              for (final entry in video.entries)
                _NotePreviewEntry(
                  entry: entry,
                  onPlay: switch (entry.segment) {
                    final segment? => () => _playSegment(
                      video.source,
                      segment,
                      entry.body,
                    ),
                    null => null,
                  },
                ),
            ],
          ],
        ),
      ),
    ),
  );
}

final class _NotePreviewEntry extends StatelessWidget {
  const _NotePreviewEntry({required this.entry, this.onPlay});

  final DanceNoteEntry entry;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (entry.title.isNotEmpty)
              Text(entry.title, style: Theme.of(context).textTheme.titleMedium),
            if (entry.title.isNotEmpty && entry.body.isNotEmpty)
              const SizedBox(height: 8),
            if (entry.body.isNotEmpty) SelectableText(entry.body),
            if (entry.segment case final segment? when onPlay != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: onPlay,
                  icon: const Icon(Icons.play_circle_outline),
                  label: Text(_segmentLabel(segment)),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

final class _NoteVideo extends StatefulWidget {
  const _NoteVideo({
    required this.source,
    this.active = true,
    this.showLabel = true,
    this.onSetCover,
    this.onAddSegment,
    this.segment,
    this.note = '',
    this.editingRange = false,
    this.initialRange,
  });

  final VideoSource source;
  final bool active;
  final bool showLabel;
  final ValueChanged<Duration>? onSetCover;
  final ValueChanged<DanceNoteSegment>? onAddSegment;
  final DanceNoteSegment? segment;
  final String note;
  final bool editingRange;
  final DanceNoteSegment? initialRange;

  @override
  State<_NoteVideo> createState() => _NoteVideoState();
}

final class _NoteVideoState extends State<_NoteVideo> {
  late final _player = createLocalVideoController(widget.source);
  late final _ready = _initialize();
  TimeRange? _range;
  Duration? _requestedSeek;
  Duration? _previewPosition;
  bool _seeking = false;
  Duration? _segmentEnd;
  bool _controllingPlayback = false;
  bool _segmentClosed = false;

  Future<void> _initialize() async {
    await _player.initialize();
    if (!mounted) return;
    if (widget.onAddSegment != null) {
      final max = _player.value.duration.inMilliseconds;
      if (max > 0) {
        final initial = widget.initialRange;
        final end = (initial?.end.inMilliseconds ?? max).clamp(1, max);
        final start = (initial?.start.inMilliseconds ?? 0).clamp(0, end - 1);
        _range = TimeRange(
          start: Duration(milliseconds: start),
          end: Duration(milliseconds: end),
        );
        if (start > 0) await _player.seekTo(_range!.start);
      }
    }
    if (!mounted || _segmentClosed || widget.segment == null) return;
    final segment = widget.segment!;
    final duration = _player.value.duration;
    if (segment.start >= duration) {
      throw StateError('Video range starts after the video ends');
    }
    _segmentEnd = segment.end < duration ? segment.end : duration;
    await _player.seekTo(segment.start);
    if (!mounted || _segmentClosed) return;
    _player.addListener(_stopAtSegmentEnd);
    await _player.play();
  }

  void _stopAtSegmentEnd() {
    final end = _segmentEnd;
    final value = _player.value;
    if (end == null ||
        _controllingPlayback ||
        value.position < end ||
        (!value.isPlaying && value.position == end)) {
      return;
    }
    _controlPlayback(() async {
      await _player.pause();
      if (mounted) await _player.seekTo(end);
    });
  }

  @override
  void didUpdateWidget(covariant _NoteVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active && _player.value.isPlaying) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.active && _player.value.isPlaying) {
          _toggle(true);
        }
      });
    }
  }

  @override
  void dispose() {
    _player.removeListener(_stopAtSegmentEnd);
    _player.dispose();
    super.dispose();
  }

  Future<void> _controlPlayback(Future<void> Function() action) async {
    if (_controllingPlayback) return;
    _controllingPlayback = true;
    try {
      await action();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_text('影片無法播放', 'Video could not be played'))),
      );
    } finally {
      _controllingPlayback = false;
    }
  }

  Future<void> _toggle(bool isPlaying) => _controlPlayback(() async {
    if (isPlaying) {
      await _player.pause();
    } else {
      final end = _segmentEnd;
      if (end != null && _player.value.position >= end) {
        await _player.seekTo(widget.segment!.start);
      }
      if (mounted && !_segmentClosed) await _player.play();
    }
  });

  Future<void> _seekPreview(Duration position) async {
    if (!widget.active) return;
    setState(() => _previewPosition = position);
    _requestedSeek = position;
    if (_seeking) return;
    _seeking = true;
    try {
      if (_player.value.isPlaying) await _player.pause();
      while (mounted && widget.active && _requestedSeek != null) {
        final next = _requestedSeek!;
        _requestedSeek = null;
        await duringUserVideoScrub(() => _player.seekTo(next));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_text('無法預覽此時間點', 'Could not preview this position')),
          ),
        );
      }
    } finally {
      _requestedSeek = null;
      _seeking = false;
      if (mounted) setState(() => _previewPosition = null);
    }
  }

  void _adjustRange(RangeValues values) {
    final previous = _range!;
    final start = values.start.round();
    final end = values.end.round();
    final next = TimeRange(
      start: Duration(milliseconds: start),
      end: Duration(milliseconds: end),
    );
    final position = next.changedBoundaryFrom(previous);
    if (position == null) return;
    setState(() => _range = next);
    _seekPreview(position);
  }

  @override
  Widget build(BuildContext context) {
    final content = _buildPlayer(context);
    if (widget.segment == null) return content;
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) return;
        _segmentClosed = true;
        if (_player.value.isPlaying) _toggle(true);
      },
      child: content,
    );
  }

  Widget _buildPlayer(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (widget.showLabel) ...[
        Text(
          widget.source.label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
      ],
      FutureBuilder(
        future: _ready,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Text(
              widget.segment != null &&
                      _player.value.isInitialized &&
                      widget.segment!.start >= _player.value.duration
                  ? _text('開始時間超出影片長度', 'Start time is outside the video')
                  : _text('影片無法播放', 'Video unavailable'),
            );
          }
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          return ValueListenableBuilder(
            valueListenable: _player,
            child: VideoPlayer(_player),
            builder: (context, value, video) {
              if (value.hasError) {
                return Text(_text('影片無法播放', 'Video unavailable'));
              }
              final range = _range;
              final position = _previewPosition ?? value.position;
              return Column(
                children: [
                  if (widget.note.isNotEmpty) ...[
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        widget.note,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  SizedBox(
                    height: widget.editingRange ? 180 : 260,
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: value.aspectRatio,
                        child: video,
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      IconButton(
                        tooltip: value.isPlaying
                            ? _text('暫停', 'Pause')
                            : _text('播放', 'Play'),
                        onPressed: widget.active && !_seeking
                            ? () => _toggle(value.isPlaying)
                            : null,
                        icon: Icon(
                          value.isPlaying ? Icons.pause : Icons.play_arrow,
                        ),
                      ),
                      Expanded(
                        child: widget.segment != null
                            ? DanceNoteSegmentScrubber(
                                segment: TimeRange(
                                  start: widget.segment!.start,
                                  end: widget.segment!.end,
                                ),
                                position: position,
                                onSeek: _seekPreview,
                              )
                            : range == null
                            ? VideoProgressIndicator(
                                _player,
                                allowScrubbing:
                                    widget.active && widget.segment == null,
                              )
                            : Slider(
                                value: position.inMilliseconds.toDouble().clamp(
                                  0.0,
                                  value.duration.inMilliseconds.toDouble(),
                                ),
                                max: value.duration.inMilliseconds.toDouble(),
                                onChanged: widget.active
                                    ? (ms) => _seekPreview(
                                        Duration(milliseconds: ms.round()),
                                      )
                                    : null,
                              ),
                      ),
                      const SizedBox(width: 10),
                      if (widget.segment == null) TimeText(position),
                    ],
                  ),
                  if (range != null) ...[
                    VideoTrimSlider(
                      trim: range,
                      mediaDuration: widget.active
                          ? value.duration
                          : Duration.zero,
                      minimumDuration: const Duration(milliseconds: 1),
                      onChanged: _adjustRange,
                      onChangeEnd: _adjustRange,
                    ),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 16,
                      children: [
                        Text(
                          _text(
                            '起點 ${_segmentTime(range.start)}',
                            'Start ${_segmentTime(range.start)}',
                          ),
                        ),
                        Text(
                          _text(
                            '終點 ${_segmentTime(range.end)}',
                            'End ${_segmentTime(range.end)}',
                          ),
                        ),
                      ],
                    ),
                    TextButton.icon(
                      onPressed: widget.active && range.duration > Duration.zero
                          ? () => widget.onAddSegment!(
                              DanceNoteSegment(
                                start: range.start,
                                end: range.end,
                              ),
                            )
                          : null,
                      icon: Icon(
                        widget.editingRange ? Icons.check : Icons.content_cut,
                      ),
                      label: Text(
                        widget.editingRange
                            ? _text('套用', 'Apply')
                            : _text('新增片段條目', 'Add range entry'),
                      ),
                    ),
                  ],
                  if (widget.onSetCover case final setCover?)
                    TextButton.icon(
                      onPressed: widget.active
                          ? () {
                              final lastFrame =
                                  value.duration -
                                  const Duration(milliseconds: 100);
                              final position = _player.value.position;
                              setCover(
                                position < lastFrame
                                    ? position
                                    : lastFrame.isNegative
                                    ? Duration.zero
                                    : lastFrame,
                              );
                            }
                          : null,
                      icon: const Icon(Icons.image_outlined),
                      label: Text(
                        _text('將目前畫面設為封面', 'Use current frame as cover'),
                      ),
                    ),
                ],
              );
            },
          );
        },
      ),
    ],
  );
}
