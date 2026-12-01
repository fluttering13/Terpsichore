import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../engagement/emotion_backmail_service.dart';

const dictationSampleRate = 16000;

// Quantized encoders and joiners, with the decoders used by Sherpa's demos.
const _encoder = 'encoder-epoch-99-avg-1.int8.onnx';
const _decoder = 'decoder-epoch-99-avg-1.onnx';
const _joiner = 'joiner-epoch-99-avg-1.int8.onnx';
const _tokens = 'tokens.txt';

enum DanceNoteSpeechModel {
  chineseEnglish('zh-en', '98590b7ed6443e77b714204da2757d75e1a642f4', {
    _encoder: 181895032,
    _decoder: 13876452,
    _joiner: 3228404,
    _tokens: 56317,
  }),
  english('en', 'd42f2d9f7ca24806fb667456a18a9f1b60f70d16', {
    _encoder: 42845182,
    _decoder: 2092272,
    _joiner: 259572,
    _tokens: 5048,
  });

  const DanceNoteSpeechModel(this._language, this._revision, this._files);

  static DanceNoteSpeechModel forLanguage(AppLanguage language) =>
      switch (language) {
        AppLanguage.traditionalChinese => chineseEnglish,
        AppLanguage.english => english,
      };

  static const _assets = MethodChannel('terpsichore/dictation_assets');
  static final _pending = <DanceNoteSpeechModel, Future<String>>{};
  final String _language;
  final String _revision;
  final Map<String, int> _files;

  Future<String> prepare() => _pending.putIfAbsent(
    this,
    () => _prepare().whenComplete(() {
      _pending.remove(this);
    }),
  );

  Future<String> _prepare() async {
    final support = await getApplicationSupportDirectory();
    final directory = await Directory(
      '${support.path}/note_speech/$_revision',
    ).create(recursive: true);
    for (final MapEntry(key: filename, value: expectedBytes)
        in _files.entries) {
      final output = File('${directory.path}/$filename');
      if (await output.exists() && await output.length() == expectedBytes) {
        continue;
      }
      final temporary = File('${output.path}.preparing');
      final asset = 'asset/models/dictation/$_language/$filename';
      try {
        if (Platform.isAndroid) {
          await _assets.invokeMethod<void>('copy', {
            'asset': asset,
            'destination': temporary.path,
          });
        } else {
          final data = await rootBundle.load(asset);
          await temporary.writeAsBytes(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
        }
        if (await temporary.length() != expectedBytes) {
          throw const FormatException('Invalid Sherpa-ONNX model file');
        }
        await temporary.rename(output.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
    }
    return directory.path;
  }
}

Future<String> transcribeDanceNote(String modelDirectory, String wavePath) =>
    Isolate.run(() => _transcribe(modelDirectory, wavePath));

String _transcribe(String modelDirectory, String wavePath) {
  sherpa.initBindings();
  final wave = sherpa.readWave(wavePath);
  if (wave.samples.isEmpty) return '';
  final recognizer = sherpa.OnlineRecognizer(
    sherpa.OnlineRecognizerConfig(
      model: sherpa.OnlineModelConfig(
        transducer: sherpa.OnlineTransducerModelConfig(
          encoder: '$modelDirectory/$_encoder',
          decoder: '$modelDirectory/$_decoder',
          joiner: '$modelDirectory/$_joiner',
        ),
        tokens: '$modelDirectory/$_tokens',
        numThreads: 2,
        debug: false,
      ),
      enableEndpoint: false,
    ),
  );
  try {
    final stream = recognizer.createStream();
    try {
      stream.acceptWaveform(samples: wave.samples, sampleRate: wave.sampleRate);
      stream.acceptWaveform(
        samples: Float32List(wave.sampleRate ~/ 2),
        sampleRate: wave.sampleRate,
      );
      stream.inputFinished();
      while (recognizer.isReady(stream)) {
        recognizer.decode(stream);
      }
      return recognizer.getResult(stream).text.trim();
    } finally {
      stream.free();
    }
  } finally {
    recognizer.free();
  }
}
