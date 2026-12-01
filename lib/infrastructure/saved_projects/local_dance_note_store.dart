import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/shared_video_playback/video_source.dart';
import 'project_media_store.dart';

final class DanceNoteSegment {
  DanceNoteSegment({required this.start, required this.end})
    : assert(!start.isNegative),
      assert(end > start);

  final Duration start;
  final Duration end;
}

final class DanceNoteEntry {
  const DanceNoteEntry({this.title = '', required this.body, this.segment});

  factory DanceNoteEntry.fromJson(Object? json) {
    if (json is String) return DanceNoteEntry(body: json);
    final entry = json as Map<String, dynamic>;
    final start = entry['startMs'];
    final end = entry['endMs'];
    return DanceNoteEntry(
      title: entry['title'] as String,
      body: entry['body'] as String,
      segment: start is int && end is int && start >= 0 && end > start
          ? DanceNoteSegment(
              start: Duration(milliseconds: start),
              end: Duration(milliseconds: end),
            )
          : null,
    );
  }

  final String title;
  final String body;
  final DanceNoteSegment? segment;

  Map<String, Object> toJson() => {
    'title': title,
    'body': body,
    if (segment case final range?) ...{
      'startMs': range.start.inMilliseconds,
      'endMs': range.end.inMilliseconds,
    },
  };
}

final class DanceNoteVideo {
  const DanceNoteVideo({
    required this.source,
    this.cover,
    this.entries = const [],
  });

  factory DanceNoteVideo.fromJson(Map<String, dynamic> json) => DanceNoteVideo(
    source: VideoSource(
      id: json['id'] as String,
      path: json['path'] as String,
      label: json['label'] as String,
    ),
    cover: switch (json['cover'] as String?) {
      final cover? => base64Decode(cover),
      null => null,
    },
    entries: (json['entries'] as List).map(DanceNoteEntry.fromJson).toList(),
  );

  final VideoSource source;
  final Uint8List? cover;
  final List<DanceNoteEntry> entries;

  Map<String, Object?> toJson() => {
    'id': source.id,
    'path': source.path,
    'label': source.label,
    'entries': entries.map((entry) => entry.toJson()).toList(),
    if (cover case final image?) 'cover': base64Encode(image),
  };
}

final class DanceNote {
  const DanceNote({
    required this.id,
    required this.createdAt,
    required this.title,
    required this.tags,
    required this.entries,
    this.videos = const [],
  });

  factory DanceNote.fromJson(Map<String, dynamic> json) {
    final legacyVideo = json['video'] as Map<String, dynamic>?;
    final videos = json['videos'] as List?;
    final id = json['id'] as String;
    return DanceNote(
      id: id,
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.fromMicrosecondsSinceEpoch(
            int.tryParse(id) ?? 0,
            isUtc: true,
          ),
      title: json['title'] as String,
      tags: List<String>.from(json['tags'] as List),
      entries: legacyVideo != null && videos == null
          ? const []
          : (json['entries'] as List).map(DanceNoteEntry.fromJson).toList(),
      videos: [
        if (videos != null)
          for (final video in videos)
            DanceNoteVideo.fromJson(video as Map<String, dynamic>)
        else if (legacyVideo != null)
          DanceNoteVideo.fromJson({
            ...legacyVideo,
            'cover': json['cover'],
            'entries': json['entries'],
          }),
      ],
    );
  }

  final String id;
  final DateTime createdAt;
  final String title;
  final List<String> tags;
  final List<DanceNoteEntry> entries;
  final List<DanceNoteVideo> videos;

  String get creationTimeText => formatCreationTime(createdAt);

  static String formatCreationTime(DateTime value) {
    final local = value.toLocal();
    return local.toIso8601String().substring(0, 16).replaceFirst('T', ' ');
  }

  bool matches(String query) {
    if (query.trim().isEmpty) return true;
    final terms = query.toLowerCase().trim().split(RegExp(r'\s+'));
    final fields = [
      title,
      ...tags,
      for (final entry in entries) ...[entry.title, entry.body],
      for (final video in videos) ...[
        video.source.label,
        for (final entry in video.entries) ...[entry.title, entry.body],
      ],
      creationTimeText,
      creationTimeText.replaceAll('-', '/'),
    ].map((value) => value.toLowerCase()).toList();
    return terms.every((term) {
      if (term.startsWith('#')) {
        return tags.any((tag) => '#${tag.toLowerCase()}'.startsWith(term));
      }
      return fields.any((field) => field.contains(term));
    });
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'title': title,
    'tags': tags,
    'entries': entries.map((entry) => entry.toJson()).toList(),
    'videos': videos.map((video) => video.toJson()).toList(),
  };
}

final class LocalDanceNoteStore {
  const LocalDanceNoteStore();

  static Future<void>? _draftWrites;

  Future<Directory> _directory() async {
    final documents = await getApplicationDocumentsDirectory();
    return Directory('${documents.path}/dance_notes').create(recursive: true);
  }

  Future<Directory> backupImportDirectory() async {
    final directory = await _directory();
    return Directory.fromUri(
      directory.uri.resolve('imports/'),
    ).create(recursive: true);
  }

  static final _importId = RegExp(r'^(import_[a-zA-Z0-9]+)_[0-9]+$');

  Uri _noteLocation(Directory directory, String id) {
    final batch = _importId.firstMatch(id)?[1];
    return directory.uri.resolve(
      batch == null ? '$id.json' : 'imports/$batch/$id.json',
    );
  }

  Stream<File> _noteFiles(Directory directory) async* {
    yield* _jsonFiles(directory);
    final imports = Directory.fromUri(directory.uri.resolve('imports/'));
    if (!await imports.exists()) return;
    await for (final batch in imports.list(followLinks: false)) {
      if (batch is Directory &&
          batch.uri.pathSegments
              .where((segment) => segment.isNotEmpty)
              .last
              .startsWith('import_')) {
        yield* _jsonFiles(batch);
      }
    }
  }

  Stream<File> _jsonFiles(Directory directory) => directory
      .list(followLinks: false)
      .where((entry) => entry is File && entry.path.endsWith('.json'))
      .cast<File>();

  Future<List<DanceNote>> load() async {
    final directory = await _directory();
    final notes = [
      await for (final file in _noteFiles(directory))
        DanceNote.fromJson(
          jsonDecode(await file.readAsString()) as Map<String, dynamic>,
        ),
    ];
    notes.sort((a, b) {
      final byCreation = b.createdAt.compareTo(a.createdAt);
      return byCreation == 0 ? b.id.compareTo(a.id) : byCreation;
    });
    return notes;
  }

  Future<DanceNote> save(DanceNote draft) async {
    final directory = await _directory();
    final location = _noteLocation(directory, draft.id);
    final importedMedia = _importId.hasMatch(draft.id)
        ? location.resolve('media/').toString()
        : null;
    final note = DanceNote(
      id: draft.id,
      createdAt: draft.createdAt,
      title: draft.title,
      tags: draft.tags,
      entries: draft.entries,
      videos: [
        for (final video in draft.videos)
          DanceNoteVideo(
            source:
                importedMedia != null &&
                    File(
                      video.source.path,
                    ).absolute.uri.toString().startsWith(importedMedia) &&
                    await File(video.source.path).exists()
                ? video.source
                : await const ProjectMediaStore().persistVideo(video.source),
            cover: video.cover,
            entries: video.entries,
          ),
      ],
    );
    await _write(File.fromUri(location).path, note.toJson());
    return note;
  }

  Future<void> delete(DanceNote note) async {
    final directory = await _directory();
    await File.fromUri(_noteLocation(directory, note.id)).delete();
  }

  Future<bool> claimFirstSaveMessage(DanceNote note) async {
    final directory = await _directory();
    final marker = File('${directory.path}/first-save.claimed');
    if (await marker.exists()) return false;
    final savedName = '${note.id}.json';
    final hasEarlierNote = await _noteFiles(
      directory,
    ).any((entry) => entry.uri.pathSegments.last != savedName);
    try {
      await marker.create(exclusive: true);
    } on PathExistsException {
      return false;
    }
    return !hasEarlierNote;
  }

  Future<Uint8List> captureCover(VideoSource video, Duration position) async {
    final directory = await (await getTemporaryDirectory()).createTemp(
      'dance_note_cover_',
    );
    final image = File('${directory.path}/cover.jpg');
    try {
      final session = await FFmpegKit.executeWithArguments([
        '-v',
        'error',
        '-ss',
        (position.inMicroseconds / Duration.microsecondsPerSecond)
            .toStringAsFixed(6),
        '-i',
        video.path,
        '-map',
        '0:v:0',
        '-frames:v',
        '1',
        '-vf',
        'scale=480:480:force_original_aspect_ratio=decrease',
        '-q:v',
        '4',
        image.path,
      ]);
      if (!ReturnCode.isSuccess(await session.getReturnCode()) ||
          !await image.exists() ||
          await image.length() == 0) {
        throw StateError('Could not capture a video frame');
      }
      return await image.readAsBytes();
    } finally {
      try {
        if (await image.exists()) await image.delete();
        await directory.delete();
      } on FileSystemException {
        // The temporary directory can be reclaimed by the system.
      }
    }
  }

  Future<({DanceNote note, String pendingTag})?> loadDraft() async {
    await _draftWrites;
    final directory = await _directory();
    final file = File('${directory.path}/new-note.draft');
    if (!await file.exists()) return null;
    final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final note = DanceNote.fromJson(json);
    if (await File('${directory.path}/${note.id}.json').exists()) return null;
    return (note: note, pendingTag: json['pendingTag'] as String);
  }

  Future<void> saveDraft(DanceNote note, String pendingTag) {
    Future<void> writeDraft() async {
      final directory = await _directory();
      await _write('${directory.path}/new-note.draft', {
        ...note.toJson(),
        'pendingTag': pendingTag,
      });
    }

    final write = _draftWrites?.then((_) => writeDraft()) ?? writeDraft();
    late final Future<void> settled;
    void clearIfLast() {
      if (identical(_draftWrites, settled)) _draftWrites = null;
    }

    settled = write.then<void>(
      (_) => clearIfLast(),
      onError: (Object _, StackTrace _) => clearIfLast(),
    );
    _draftWrites = settled;
    return write;
  }

  Future<void> clearDraft() async {
    await _draftWrites;
    final directory = await _directory();
    final file = File('${directory.path}/new-note.draft');
    if (await file.exists()) await file.delete();
  }

  Future<void> _write(String path, Map<String, Object?> json) async {
    final temporary = File('$path.tmp');
    await temporary.writeAsString(jsonEncode(json), flush: true);
    await temporary.rename(path);
  }
}
