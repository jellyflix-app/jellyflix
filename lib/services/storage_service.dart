import 'package:flutter/services.dart';
import 'package:universal_io/io.dart';

/// Queries the free disk space of the volume a path is on.
class StorageService {
  static const MethodChannel _channel = MethodChannel("jellyflix/storage");

  /// Returns the free space in bytes available to the app at [path], or
  /// `null` if it can't be determined on this platform.
  static Future<int?> getFreeDiskSpace(String path) async {
    try {
      if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
        return await _channel
            .invokeMethod<int>("getFreeDiskSpace", {"path": path});
      }
      if (Platform.isLinux) {
        return await _freeDiskSpaceFromDf(path);
      }
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
    return null;
  }

  /// `df -Pk` prints POSIX output: the 4th column of the 2nd line is the
  /// available space in KiB.
  static Future<int?> _freeDiskSpaceFromDf(String path) async {
    try {
      var result = await Process.run("df", ["-Pk", path]);
      if (result.exitCode != 0) {
        return null;
      }
      var lines = (result.stdout as String).trim().split("\n");
      if (lines.length < 2) {
        return null;
      }
      var columns = lines[1].trim().split(RegExp(r"\s+"));
      var availableKiB = columns.length > 3 ? int.tryParse(columns[3]) : null;
      return availableKiB == null ? null : availableKiB * 1024;
    } on ProcessException {
      return null;
    }
  }
}
