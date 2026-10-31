import '../video_conversion/video_conversion.dart';
import 'edit_project.dart';

/// Layered video, black gaps, visible source audio and independent audio tracks.
List<String> editRenderArguments(
  EditProject project,
  String output, {
  int width = 1280,
  int height = 720,
  int fps = 30,
  VideoOutputFormat format = VideoOutputFormat.mp4,
  VideoCodec codec = VideoCodec.h264,
  VideoQuality quality = VideoQuality.balanced,
}) {
  if (project.clips.isEmpty || !project.clips.any((c) => c.isVideo)) {
    throw const FormatException('請先加入影片');
  }
  String n(double v) => v.toStringAsFixed(6);
  final total = n(project.videoDuration);
  final args = <String>['-y', '-filter_complex_threads', '1'];
  for (final c in project.clips) {
    args.addAll(['-i', c.path]);
  }
  final filters = <String>[
    'color=c=black:s=${width}x$height:r=$fps:d=$total,format=yuv420p[base]',
    'anullsrc=r=48000:cl=stereo,atrim=duration=$total[silence]',
  ];
  var base = 'base';
  final audio = <String>['[silence]'];
  final indices = List.generate(project.clips.length, (i) => i)
    ..sort((a, b) => project.clips[b].track.compareTo(project.clips[a].track));
  // Composite bottom to top so the smallest video track wins overlaps.
  for (final i in indices) {
    final c = project.clips[i];
    final fadeVideo = <String>[], fadeAudio = <String>[];
    if (c.fadeIn > 0) {
      fadeVideo.add('fade=t=in:st=0:d=${n(c.fadeIn)}');
      fadeAudio.add('afade=t=in:st=0:d=${n(c.fadeIn)}');
    }
    if (c.fadeOut > 0) {
      fadeVideo.add(
        'fade=t=out:st=${n(c.duration - c.fadeOut)}:d=${n(c.fadeOut)}',
      );
      fadeAudio.add(
        'afade=t=out:st=${n(c.duration - c.fadeOut)}:d=${n(c.fadeOut)}',
      );
    }
    if (c.isVideo) {
      filters.add(
        '[$i:v:0]trim=start=${n(c.inPoint)}:end=${n(c.outPoint)},'
        'setpts=PTS-STARTPTS,scale=$width:$height:force_original_aspect_ratio=decrease,'
        'pad=$width:$height:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=$fps,format=yuv420p,'
        '${fadeVideo.isEmpty ? '' : '${fadeVideo.join(',')},'}'
        'setpts=PTS+${n(c.start)}/TB[v$i]',
      );
      filters.add(
        '[$base][v$i]overlay=eof_action=pass:repeatlast=0:'
        "enable='gte(t,${n(c.start)})*lt(t,${n(c.end)})'[b$i]",
      );
      base = 'b$i';
    }
    if (c.hasAudio && c.volume > 0 && c.end > 0) {
      final covering = project.clips.where(
        (other) =>
            c.isVideo &&
            other.isVideo &&
            other.track < c.track &&
            other.start < c.end &&
            other.end > c.start,
      );
      final silenceCovered = covering
          .map(
            (other) =>
                "volume=0:enable='gte(t,${n(other.start)})*lt(t,${n(other.end)})'",
          )
          .toList();
      filters.add(
        '[$i:a:0]atrim=start=${n(c.inPoint)}:end=${n(c.outPoint)},'
        'asetpts=PTS-STARTPTS,aresample=48000,aformat=channel_layouts=stereo,'
        'volume=${n(c.volume)},'
        '${fadeAudio.isEmpty ? '' : '${fadeAudio.join(',')},'}'
        '${c.start < 0 ? 'atrim=start=${n(-c.start)},asetpts=PTS-STARTPTS,' : ''}'
        'adelay=${c.start < 0 ? 0 : (c.start * 1000).round()}:all=1'
        '${silenceCovered.isEmpty ? '' : ',${silenceCovered.join(',')}'}[a$i]',
      );
      audio.add('[a$i]');
    }
  }
  filters.add(
    '${audio.join()}amix=inputs=${audio.length}:duration=longest:'
    'normalize=0,alimiter=limit=0.95:latency=1,atrim=duration=$total[aout]',
  );
  args.addAll([
    '-filter_complex',
    filters.join(';'),
    '-map',
    '[$base]',
    '-map',
    '[aout]',
    '-t',
    total,
    ...format.encodingArguments(
      quality: quality,
      codec: codec,
      resolution: VideoResolution.original,
    ),
    if (format == VideoOutputFormat.mp4 || format == VideoOutputFormat.mov) ...[
      '-movflags',
      '+faststart',
    ],
    output,
  ]);
  return args;
}
