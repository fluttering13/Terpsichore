import 'dart:math' as math;
import 'dart:typed_data';

final class MusicMatch {
  const MusicMatch(
    this.videoOffset,
    this.audioOffset,
    this.score,
    this.overlap,
  );
  final double videoOffset, audioOffset, score, overlap;
}

/// Normalized log-frequency spectral changes are less sensitive to recording
/// gain and room EQ than raw waveform correlation. 8 kHz mono PCM input.
final class MusicFingerprint {
  static const sampleRate = 8000, hop = 1600, size = 2048, bands = 32;
  static const step = hop / sampleRate;

  /// Refine coarse 200 ms candidates on an interior excerpt to 20 ms. This
  /// avoids snapping a recording that starts between fingerprint frames.
  static List<MusicMatch> alignPcm(Float32List video, Float32List audio) {
    final coarse = match(extract(video), extract(audio));
    final refined = <MusicMatch>[];
    for (final candidate in coarse) {
      final lag = candidate.audioOffset - candidate.videoOffset;
      final interior =
          candidate.videoOffset + math.min(1.0, candidate.overlap / 8);
      final frames = (math.min(12.0, candidate.overlap - 2) * sampleRate)
          .floor();
      final vStart = (interior * sampleRate).round();
      if (frames < sampleRate * 3 || vStart + frames > video.length) {
        refined.add(candidate);
        continue;
      }
      final reference = extract(
        Float32List.sublistView(video, vStart, vStart + frames),
      );
      var bestScore = -1.0, bestLag = lag;
      for (var delta = -10; delta <= 10; delta++) {
        final trialLag = lag + delta * .02;
        final aStart = ((interior + trialLag) * sampleRate).round();
        if (aStart < 0 || aStart + frames > audio.length) continue;
        final trial = extract(
          Float32List.sublistView(audio, aStart, aStart + frames),
        );
        var score = 0.0;
        for (var i = 1; i < reference.length; i++) {
          for (var b = 0; b < bands; b++) {
            score += reference[i][b] * trial[i][b];
          }
        }
        score /= reference.length - 1;
        if (score > bestScore) {
          bestScore = score;
          bestLag = trialLag;
        }
      }
      final v = math.max(0.0, -bestLag), a = math.max(0.0, bestLag);
      refined.add(
        MusicMatch(
          v,
          a,
          math.max(candidate.score, bestScore),
          math.min(
            video.length / sampleRate - v,
            audio.length / sampleRate - a,
          ),
        ),
      );
    }
    refined.sort((a, b) => b.score.compareTo(a.score));
    return refined;
  }

  static List<Float32List> extract(Float32List pcm) {
    final result = <Float32List>[];
    Float64List? previous;
    for (var start = 0; start + size <= pcm.length; start += hop) {
      final re = Float64List(size), im = Float64List(size);
      for (var i = 0; i < size; i++) {
        re[i] =
            pcm[start + i] * (.5 - .5 * math.cos(2 * math.pi * i / (size - 1)));
      }
      _fft(re, im);
      final energy = Float64List(bands);
      for (var k = 1; k < size ~/ 2; k++) {
        final hz = k * sampleRate / size;
        if (hz < 100 || hz >= 3800) continue;
        final b = (math.log(hz / 100) / math.log(38) * bands).floor().clamp(
          0,
          bands - 1,
        );
        energy[b] += re[k] * re[k] + im[k] * im[k];
      }
      for (var b = 0; b < bands; b++) {
        energy[b] = math.log(1e-8 + energy[b]);
      }
      final feature = Float32List(bands);
      if (previous != null) {
        var mean = 0.0;
        for (var b = 0; b < bands; b++) {
          feature[b] = energy[b] - previous[b];
          mean += feature[b];
        }
        mean /= bands;
        var norm = 0.0;
        for (var b = 0; b < bands; b++) {
          feature[b] -= mean;
          norm += feature[b] * feature[b];
        }
        if (norm > 1e-6) {
          norm = math.sqrt(norm);
          for (var b = 0; b < bands; b++) {
            feature[b] /= norm;
          }
        }
      }
      result.add(feature);
      previous = energy;
    }
    return result;
  }

  static List<MusicMatch> match(
    List<Float32List> video,
    List<Float32List> audio,
  ) {
    final shortest = math.min(video.length, audio.length);
    if (shortest < 25) return []; // Require five seconds of evidence.
    final required = math.min(75, math.max(25, (shortest * .65).round()));
    final scored = <MusicMatch>[];
    for (
      var lag = -(video.length - required);
      lag <= audio.length - required;
      lag++
    ) {
      final v = math.max(0, -lag), a = math.max(0, lag);
      final count = math.min(video.length - v, audio.length - a);
      final stride = math.max(1, count ~/ 160);
      var sum = 0.0, used = 0;
      for (var i = 1; i < count; i += stride) {
        var dot = 0.0;
        for (var b = 0; b < bands; b++) {
          dot += video[v + i][b] * audio[a + i][b];
        }
        sum += dot;
        used++;
      }
      final score = used == 0 ? 0.0 : sum / used;
      if (score >= .12) {
        scored.add(MusicMatch(v * step, a * step, score, count * step));
      }
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    final matches = <MusicMatch>[];
    for (final candidate in scored) {
      final lag = candidate.audioOffset - candidate.videoOffset;
      if (matches.every(
        (m) => (m.audioOffset - m.videoOffset - lag).abs() > 2,
      )) {
        matches.add(candidate);
        if (matches.length == 3) break;
      }
    }
    return matches;
  }

  static void _fft(Float64List re, Float64List im) {
    for (var i = 1, j = 0; i < size; i++) {
      var bit = size >> 1;
      for (; j & bit != 0; bit >>= 1) {
        j ^= bit;
      }
      j ^= bit;
      if (i < j) {
        final r = re[i];
        re[i] = re[j];
        re[j] = r;
      }
    }
    for (var len = 2; len <= size; len <<= 1) {
      final angle = -2 * math.pi / len;
      for (var i = 0; i < size; i += len) {
        for (var j = 0; j < len ~/ 2; j++) {
          final c = math.cos(angle * j), s = math.sin(angle * j);
          final u = i + j, v = u + len ~/ 2;
          final r = re[v] * c - im[v] * s, m = re[v] * s + im[v] * c;
          re[v] = re[u] - r;
          im[v] = im[u] - m;
          re[u] += r;
          im[u] += m;
        }
      }
    }
  }
}
