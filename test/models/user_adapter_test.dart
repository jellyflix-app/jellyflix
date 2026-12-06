import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jellyflix/models/user.dart';

void main() {
  test('existing encrypted profile storage retains all user fields', () async {
    // Synthetic fixture written with the unchanged legacy UserAdapter (typeId 0)
    // and Hive 2.2.3. The fixture key is test data, not an application key.
    final directory = await Directory.systemTemp.createTemp(
      'jellyflix-auth-test-',
    );
    addTearDown(() async {
      await Hive.close();
      await directory.delete(recursive: true);
    });
    await File('test/fixtures/legacy_auth.hive')
        .copy('${directory.path}/auth.hive');
    Hive.init(directory.path);
    Hive.registerAdapter(UserAdapter());
    final box = await Hive.openBox(
      'auth',
      encryptionCipher: HiveAesCipher(List<int>.generate(32, (index) => index)),
    );
    const profileId = 'user-idhttps://server.example/jellyfin';
    expect(box.get('currentProfileId'), profileId);
    final user = box.get(profileId) as User;
    expect(user.id, 'user-id');
    expect(user.name, 'Alice');
    expect(user.serverAdress, 'https://server.example/jellyfin');
    expect(user.password, 'synthetic-password');
    expect(user.token, 'synthetic-token');
  });
}
