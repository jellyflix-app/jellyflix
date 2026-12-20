import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jellyflix/models/download_metadata.dart';
import 'package:jellyflix/models/playback_info_response_serializer.dart';
import 'package:tentacle/tentacle.dart';

void main() {
  // Captured using Tentacle 3.0.1, commit 410f54d, before the upgrade.
  final legacyJson = File('test/fixtures/legacy_playback_info.json')
      .readAsStringSync();

  test('existing offline playback metadata remains readable', () {
    final response = PlaybackInfoResponseSerializer.fromJson(legacyJson);
    expect(response.playSessionId, 'legacy-session');
    final source = response.mediaSources!.single;
    expect(source.id, 'legacy-source');
    expect(source.path, '/downloads/example/video.mkv');
    expect(source.type, MediaSourceType.default_);
    expect(source.defaultAudioStreamIndex, 1);
    expect(source.defaultSubtitleStreamIndex, 2);
    expect(source.mediaStreams!.map((stream) => stream.type), [
      MediaStreamType.video,
      MediaStreamType.audio,
      MediaStreamType.subtitle,
    ]);
    final subtitle = source.mediaStreams!.last;
    expect(subtitle.deliveryMethod, SubtitleDeliveryMethod.external_);
    expect(subtitle.deliveryUrl, '/downloads/example/subtitle.srt');
  });

  test('offline playback serialization preserves the existing file format', () {
    final response = PlaybackInfoResponseSerializer.fromJson(legacyJson);
    final encoded = PlaybackInfoResponseSerializer.toJson(response);
    // New schema defaults may add fields, but the persisted list format and
    // every deserialized field must survive a complete round trip.
    expect(jsonDecode(encoded), isA<List<dynamic>>());
    expect(PlaybackInfoResponseSerializer.fromJson(encoded), response);
  });

  test(
    'download metadata retains persisted enum names and optional fields',
    () {
      final json = <String, dynamic>{
        'Id': 'episode-id',
        'Name': 'An episode',
        'Type': 'episode',
        'RunTimeTicks': 120000000,
        'SeriesName': 'A series',
        'SeriesId': 'series-id',
        'IndexNumber': 2,
        'ParentIndexNumber': 1,
        'Path': '/downloads/episode-id',
        'DownloadSize': null,
      };
      final metadata = DownloadMetadata.fromJson(json);
      expect(metadata.type, BaseItemKind.episode);
      expect(metadata.isLegacy, isTrue);
      expect(metadata.transcoded, isFalse);
      // Every persisted legacy field survives, new fields are added empty.
      final encoded = metadata.toJson();
      expect(encoded, containsPair('Type', 'episode'));
      for (final entry in json.entries) {
        expect(encoded, containsPair(entry.key, entry.value));
      }
    },
  );

  test('download metadata round-trips the background download fields', () {
    final metadata = DownloadMetadata(
      id: 'movie-id',
      name: 'A movie',
      type: BaseItemKind.movie,
      runTimeTicks: 72000000000,
      seriesName: '',
      seriesId: '',
      indexNumber: 0,
      parentIndexNumber: 0,
      path: null,
      estimatedSize: 2500000000,
      fileName: 'media.mkv',
      transcoded: true,
      downloadBitrate: 4000000,
      audioStreamIndex: 1,
      subtitleStreamIndex: 3,
      playSessionId: 'session',
      deviceId: 'device',
    );
    final decoded = DownloadMetadata.fromJson(
      jsonDecode(jsonEncode(metadata.toJson())),
    );
    expect(decoded.isLegacy, isFalse);
    expect(decoded.toJson(), metadata.toJson());
    expect(decoded.copyWith(path: '/x/media.mkv').path, '/x/media.mkv');
  });
}
