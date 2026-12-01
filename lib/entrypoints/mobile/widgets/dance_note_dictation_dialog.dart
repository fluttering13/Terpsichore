import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../../infrastructure/engagement/emotion_backmail_service.dart';
import '../../../infrastructure/saved_projects/dance_note_dictation.dart';
import '../../../infrastructure/saved_projects/dictation_chinese_text.dart';
import 'dictation_waveform.dart';

Future<String?> showDanceNoteDictation(
  BuildContext context,
  AppLanguage language,
) => showDialog<String>(
  context: context,
  barrierDismissible: false,
  builder: (context) => _DictationDialog(language: language),
);

enum _Phase { preparing, recording, transcribing, failed }

final class _DictationDialog extends StatefulWidget {
  const _DictationDialog({required this.language});

  final AppLanguage language;

  @override
  State<_DictationDialog> createState() => _DictationDialogState();
}

final class _DictationDialogState extends State<_DictationDialog>
    with WidgetsBindingObserver {
  final _recorder = AudioRecorder();
  late Future<void> _operation;
  Directory? _temporary;
  String? _modelDirectory;
  _Phase _phase = _Phase.preparing;
  String? _error;
  bool _closed = false;
  bool _backgrounded = false;

  String _text(String chinese, String english) =>
      widget.language == AppLanguage.english ? english : chinese;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _operation = _start();
  }

  Future<void> _start() async {
    try {
      if (!await _recorder.hasPermission()) {
        _fail(
          _text(
            '請允許麥克風權限，才能使用語音輸入。',
            'Allow microphone access to use dictation.',
          ),
        );
        return;
      }
      if (_closed || !mounted) return;
      final model = DanceNoteSpeechModel.forLanguage(widget.language);
      _modelDirectory = await model.prepare();
      if (_closed || !mounted) return;
      _temporary = await (await getTemporaryDirectory()).createTemp(
        'note_dictation_',
      );
      if (_closed || !mounted) return;
      if (_backgrounded) {
        _fail(
          _text(
            '請回到筆記後重新開始錄音。',
            'Return to your note and start dictation again.',
          ),
        );
        return;
      }
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: dictationSampleRate,
          numChannels: 1,
        ),
        path: '${_temporary!.path}/speech.wav',
      );
      if (_closed || !mounted) return;
      setState(() => _phase = _Phase.recording);
      if (_backgrounded) _stop();
    } catch (error) {
      debugPrint('Unable to start note dictation: $error');
      _fail(
        _text(
          '無法準備語音輸入，請確認麥克風後重試。',
          'Could not start dictation. Check your microphone and try again.',
        ),
      );
    }
  }

  void _stop() {
    if (_closed || _phase != _Phase.recording) return;
    setState(() => _phase = _Phase.transcribing);
    _operation = _finish();
  }

  Future<void> _finish() async {
    try {
      final path = await _recorder.stop();
      if (_closed || !mounted) return;
      final transcript = path == null
          ? ''
          : await transcribeDanceNote(_modelDirectory!, path);
      if (_closed || !mounted) return;
      final result = await formatDictationText(transcript, widget.language);
      if (_closed || !mounted || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (result.isEmpty) {
        _fail(_text('沒有辨識到語音，請重試。', 'No speech recognized. Try again.'));
        return;
      }
      _closed = true;
      Navigator.of(context).pop(result);
    } catch (error) {
      debugPrint('Unable to transcribe dance note: $error');
      _fail(_text('無法辨識語音，請重試。', 'Could not transcribe speech. Try again.'));
    }
  }

  void _fail(String message) {
    if (_closed || !mounted) return;
    setState(() {
      _error = message;
      _phase = _Phase.failed;
    });
  }

  void _close() {
    _closed = true;
    Navigator.of(context).pop();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _backgrounded = false;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _backgrounded = true;
      _stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _closed = true;
    unawaited(_cleanUp());
    super.dispose();
  }

  Future<void> _cleanUp() async {
    try {
      await _operation;
      await _recorder.dispose();
    } catch (error) {
      debugPrint('Unable to close note recorder: $error');
    } finally {
      try {
        await _temporary?.delete(recursive: true);
      } on FileSystemException catch (error) {
        debugPrint('Unable to delete temporary dictation: $error');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = switch (_phase) {
      _Phase.preparing => _text('正在準備語音輸入…', 'Preparing dictation…'),
      _Phase.recording => _text(
        '正在錄音。說完後點「完成」。',
        'Recording. Tap Done when finished.',
      ),
      _Phase.transcribing => _text('正在辨識語音…', 'Transcribing speech…'),
      _Phase.failed => _error!,
    };
    return AlertDialog(
      title: Text(_text('語音輸入', 'Dictation')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message),
          if (_phase == _Phase.recording) ...[
            const SizedBox(height: 16),
            DictationWaveform(
              readDecibels: () async =>
                  (await _recorder.getAmplitude()).current,
              label: _text('即時麥克風收音波形', 'Live microphone waveform'),
            ),
          ],
          if (_phase == _Phase.preparing || _phase == _Phase.transcribing) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _close,
          child: Text(
            _phase == _Phase.failed
                ? _text('關閉', 'Close')
                : _text('取消', 'Cancel'),
          ),
        ),
        if (_phase == _Phase.recording)
          FilledButton.icon(
            onPressed: _stop,
            icon: const Icon(Icons.stop),
            label: Text(_text('完成', 'Done')),
          ),
      ],
    );
  }
}
