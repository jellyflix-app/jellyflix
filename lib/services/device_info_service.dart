import 'package:device_info_plus/device_info_plus.dart';
import 'package:jellyflix/services/database_service.dart';
import 'package:jellyflix/services/secure_storage_service.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:uuid/uuid.dart';

class DeviceInfoService {
  final deviceInfoPlugin = DeviceInfoPlugin();
  BaseDeviceInfo? _deviceInfo;
  final DatabaseService _settings;

  static const deviceIdKey = "deviceId";
  static String? _cachedDeviceId;

  DeviceInfoService({DatabaseService? settings})
      : _settings =
            settings ?? DatabaseService('settings', SecureStorageService());

  static void resetCache() => _cachedDeviceId = null;

  Future<String?> getDeviceModel() async {
    if (_deviceInfo != null) {
      return _deviceInfo!.data['model'];
    }
    BaseDeviceInfo deviceInfo = await deviceInfoPlugin.deviceInfo;
    _deviceInfo = deviceInfo;
    return deviceInfo.data['model'];
  }

  /// Random per install, persisted in the settings box.
  Future<String> getDeviceId() async {
    final cached = _cachedDeviceId;
    if (cached != null) return cached;
    var id = _settings.get(deviceIdKey) as String?;
    if (id == null || id.isEmpty) {
      id = const Uuid().v4();
      await _settings.put(deviceIdKey, id);
    }
    return _cachedDeviceId = id;
  }

  Future<String?> getVersion() async {
    PackageInfo packageInfo = await PackageInfo.fromPlatform();
    return packageInfo.version;
  }
}
