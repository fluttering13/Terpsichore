import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';

import 'local_dance_note_store.dart';

final class DanceNoteBackup {
  const DanceNoteBackup();

  static const _format = 'terpsichore-dance-notes';
  static const _manifestName = 'dance-notes.json';
  static const _manifestLimit = 64 * 1024 * 1024;
  static final _mediaName = RegExp(r'^media/[0-9]+(?:\.[a-z0-9]{1,12})?$');

  Future<File?> exportZip() async {
    final notes = await const LocalDanceNoteStore().load();
    if (notes.isEmpty) return null;
    final directory = await (await getTemporaryDirectory()).createTemp(
      'dance-note-export-',
    );
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(
      RegExp(r'[^0-9]'),
      '',
    );
    final zip = File.fromUri(directory.uri.resolve('dance-notes-$stamp.zip'));
    try {
      final path = zip.path;
      await Isolate.run(() => _encode(path, notes));
      return zip;
    } catch (_) {
      await directory.delete(recursive: true);
      rethrow;
    }
  }

  Future<int> importZip(String path) async {
    final imports = await const LocalDanceNoteStore().backupImportDirectory();
    return Isolate.run(() => _decode(path, imports.path));
  }

  static void _encode(String path, List<DanceNote> notes) {
    final media = <String, String>{};
    final records = [
      for (final note in notes)
        {
          ...note.toJson(),
          'videos': [
            for (final video in note.videos)
              {
                ...video.toJson(),
                'path': media.putIfAbsent(video.source.path, () {
                  final extension = RegExp(
                    r'\.[a-z0-9]{1,12}$',
                  ).firstMatch(video.source.path.toLowerCase())?.group(0);
                  return 'media/${media.length}${extension ?? ''}';
                }),
              },
          ],
        },
    ];
    final manifest = utf8.encode(
      jsonEncode({'format': _format, 'version': 1, 'notes': records}),
    );
    if (manifest.length > _manifestLimit) {
      throw const FormatException('Dance note manifest is too large');
    }

    final output = OutputFileStream(path);
    try {
      final encoder = ZipEncoder()..startEncode(output);
      encoder.add(
        ArchiveFile.noCompress(_manifestName, manifest.length, manifest),
      );
      for (final entry in media.entries) {
        final input = InputFileStream(entry.key);
        try {
          encoder.add(
            ArchiveFile.stream(entry.value, input)
              ..compression = CompressionType.none,
          );
        } finally {
          input.closeSync();
        }
      }
      encoder.endEncode();
    } finally {
      output.closeSync();
    }
  }

  static int _decode(String path, String importsPath) {
    final input = InputFileStream(path);
    try {
      final zip = ZipDirectory()..read(input);
      final files = <String, ZipFileHeader>{};
      for (final header in zip.fileHeaders) {
        final file = header.file;
        if ((header.filename != _manifestName &&
                !_mediaName.hasMatch(header.filename)) ||
            files.containsKey(header.filename) ||
            header.compressionMethod != ZipFile.zipCompressionStore ||
            (header.generalPurposeBitFlag & 1) != 0 ||
            (header.externalFileAttributes >> 16 & 0xf000) == 0xa000 ||
            file == null ||
            (file.flags & 1) != 0 ||
            file.filename != header.filename ||
            file.compressionMethod != CompressionType.none) {
          throw const FormatException('Unexpected file in dance note backup');
        }
        files[header.filename] = header;
      }
      final manifest = files.remove(_manifestName);
      if (manifest == null || manifest.uncompressedSize > _manifestLimit) {
        throw const FormatException('Missing or oversized dance note manifest');
      }
      final contents = OutputMemoryStream();
      _copy(manifest, contents);
      final data = jsonDecode(utf8.decode(contents.getBytes()));
      if (data is! Map<String, dynamic> ||
          data['format'] != _format ||
          data['version'] != 1 ||
          data['notes'] is! List ||
          (data['notes'] as List).isEmpty) {
        throw const FormatException('Unsupported dance note backup');
      }
      final notes = (data['notes'] as List)
          .map((note) => DanceNote.fromJson(note as Map<String, dynamic>))
          .toList();
      final referencedMedia = {
        for (final note in notes)
          for (final video in note.videos) video.source.path,
      };
      if (referencedMedia.length != files.length ||
          !referencedMedia.every(files.containsKey)) {
        throw const FormatException(
          'Dance note media does not match the manifest',
        );
      }
      return _install(Directory(importsPath), notes, files);
    } finally {
      input.closeSync();
    }
  }

  static int _install(
    Directory imports,
    List<DanceNote> notes,
    Map<String, ZipFileHeader> files,
  ) {
    final staging = imports.createTempSync('.staging_');
    final suffix = staging.uri.pathSegments
        .where((part) => part.isNotEmpty)
        .last
        .substring('.staging_'.length);
    final batch = 'import_$suffix';
    final target = imports.uri.resolve('$batch/');
    try {
      if (files.isNotEmpty) {
        Directory.fromUri(staging.uri.resolve('media/')).createSync();
      }
      for (final entry in files.entries) {
        final output = OutputFileStream(
          File.fromUri(staging.uri.resolve(entry.key)).path,
        );
        try {
          _copy(entry.value, output);
        } finally {
          output.closeSync();
        }
      }
      for (final (index, note) in notes.indexed) {
        final id = '${batch}_$index';
        final record = {
          ...note.toJson(),
          'id': id,
          'videos': [
            for (final video in note.videos)
              {
                ...video.toJson(),
                'path': File.fromUri(target.resolve(video.source.path)).path,
              },
          ],
        };
        File.fromUri(
          staging.uri.resolve('$id.json'),
        ).writeAsStringSync(jsonEncode(record), flush: true);
      }
      staging.renameSync(Directory.fromUri(target).path);
      return notes.length;
    } finally {
      if (staging.existsSync()) staging.deleteSync(recursive: true);
    }
  }

  static void _copy(ZipFileHeader header, OutputStream output) {
    final stream = header.file!.getStream(decompress: false);
    var remaining = header.uncompressedSize;
    if (remaining < 0 ||
        remaining != stream.length ||
        remaining != header.compressedSize) {
      throw const FormatException('Invalid backup file size');
    }
    var crc = 0;
    const chunkSize = 1024 * 1024;
    while (remaining > 0) {
      final length = remaining > chunkSize ? chunkSize : remaining;
      final chunk = stream.readBytes(length).toUint8List();
      if (chunk.length != length) {
        throw const FormatException('Truncated backup file');
      }
      crc = getCrc32(chunk, crc);
      output.writeBytes(chunk);
      remaining -= length;
    }
    if (crc != header.crc32) {
      throw const FormatException('Damaged backup file');
    }
  }
}
