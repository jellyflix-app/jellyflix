import 'package:built_collection/built_collection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentacle/tentacle.dart';

void main() {
  test('Jellyfin requests encode nested playback profiles as JSON objects', () {
    final request = PlaybackInfoDto(
      (b) => b
        ..userId = 'user-id'
        ..enableDirectPlay = true
        ..deviceProfile = (DeviceProfileBuilder()
          ..directPlayProfiles = ListBuilder([
            DirectPlayProfile((b) => b..type = DlnaProfileType.video),
          ])),
    );
    final json = standardSerializers.serializeWith(
      PlaybackInfoDto.serializer,
      request,
    );
    expect(json, isA<Map<String, dynamic>>());
    final map = json as Map<String, dynamic>;
    expect(map['UserId'], 'user-id');
    final profile = map['DeviceProfile'] as Map<String, dynamic>;
    final directPlay = profile['DirectPlayProfiles'] as List;
    expect(directPlay.single, containsPair('Type', 'Video'));
  });

  test('Jellyfin responses decode nested playback JSON objects', () {
    final response = standardSerializers.deserializeWith(
      PlaybackInfoResponse.serializer,
      {
        'PlaySessionId': 'session-id',
        'MediaSources': [
          {
            'Id': 'source-id',
            'Container': 'mkv',
            'MediaStreams': [
              {'Index': 0, 'Type': 'Video', 'Codec': 'h264'},
              {'Index': 1, 'Type': 'Audio', 'Codec': 'aac'},
            ],
          },
        ],
      },
    )!;
    expect(response.playSessionId, 'session-id');
    expect(response.mediaSources!.single.mediaStreams!.last.codec, 'aac');
  });
}
