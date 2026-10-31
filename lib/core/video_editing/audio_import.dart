/// Extract the first audio stream into a portable audio-only file for preview,
/// alignment and export. Never decode or copy the source's video stream.
List<String> extractEditorAudioArguments(String input, String output) => [
  '-y',
  '-i',
  input,
  '-map',
  '0:a:0',
  '-vn',
  '-c:a',
  'aac',
  '-b:a',
  '192k',
  '-movflags',
  '+faststart',
  output,
];
