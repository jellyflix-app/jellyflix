# Upgrade regression fixtures

All identities, addresses, passwords, tokens and keys here are synthetic test data.

- `legacy_playback_info.json` was captured before the Tentacle upgrade using
  Tentacle 3.0.1 (`410f54de1327e7bf55ceace9943f104c5ab84af0`) and the app's
  `PlaybackInfoResponseSerializer`. Its alternating key/value lists represent
  the existing on-disk format, not Jellyfin's HTTP JSON-object format.
- `legacy_auth.hive` was generated with Hive 2.2.3 and the unchanged legacy
  `UserAdapter` (`typeId: 0`, field IDs 0–4). It contains an `auth` box with the
  profile key `user-idhttps://server.example/jellyfin` and `currentProfileId`.
  The test-only AES key is the byte sequence 0 through 31. No production
  encryption key or storage migration is involved.

HTTP contract tests in `test/services/api_service_test.dart` use an ephemeral
loopback fixture server. They do not log in to a real Jellyfin server and do
not establish end-to-end compatibility with real media or server settings.
