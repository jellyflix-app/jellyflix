import 'package:jellyflix/services/device_info_service.dart';

import 'memory_database.dart';

class FakeDeviceInfoService extends DeviceInfoService {
  FakeDeviceInfoService() : super(settings: MemoryDatabase());

  @override
  Future<String?> getDeviceModel() async => 'test-device';
}
