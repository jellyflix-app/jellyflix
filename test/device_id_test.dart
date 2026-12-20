import 'package:flutter_test/flutter_test.dart';
import 'package:jellyflix/services/device_info_service.dart';
import 'support/memory_database.dart';

void main() {
  setUp(DeviceInfoService.resetCache);

  test('generates an id once and persists it', () async {
    final db = MemoryDatabase();
    final id = await DeviceInfoService(settings: db).getDeviceId();
    expect(id, isNotEmpty);
    expect(db.values[DeviceInfoService.deviceIdKey], id);

    DeviceInfoService.resetCache();
    expect(await DeviceInfoService(settings: db).getDeviceId(), id);
  });

  test('different installs get different ids', () async {
    final a = await DeviceInfoService(settings: MemoryDatabase()).getDeviceId();
    DeviceInfoService.resetCache();
    final b = await DeviceInfoService(settings: MemoryDatabase()).getDeviceId();
    expect(a, isNot(b));
  });
}
