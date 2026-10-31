import 'edit_project.dart';
import 'music_alignment.dart';

/// Keep the selected source window intact and move its matching moment to the
/// video's matching moment. Negative starts are intentional, not destructive trims.
EditClip alignedAudioClip(
  EditProject project,
  EditClip video,
  EditClip audio,
  MusicMatch match,
) {
  var moved = audio.copyWith(
    start: video.start + match.videoOffset - match.audioOffset,
  );
  if (project.clips.any(
    (c) =>
        c.id != audio.id &&
        c.track == audio.track &&
        moved.start < c.end - .001 &&
        moved.end > c.start + .001,
  )) {
    moved = moved.copyWith(track: project.nextAudioTrack);
  }
  return moved;
}
