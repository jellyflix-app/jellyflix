import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/components/jellyfin_image.dart';
import 'package:jellyflix/models/user.dart';
import 'package:jellyflix/providers/api_provider.dart';
import 'package:jellyflix/providers/database_provider.dart';
import 'package:jellyflix/services/api_service.dart';
import 'package:jellyflix/services/jfx_logger.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:tentacle/tentacle.dart' hide PackageInfo;

import '../support/fake_device_info_service.dart';
import '../support/memory_database.dart';

/// Always answers with the same image, like a server that ignores the size
/// parameters.
class _FixedImageCacheManager extends Fake implements BaseCacheManager {
  _FixedImageCacheManager(this.bytes);
  final Uint8List bytes;
  final urls = <String>[];

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) async* {
    urls.add(url);
    final file = await MemoryCacheSystem().createFile('image.png');
    await file.writeAsBytes(bytes);
    yield FileInfo(file, FileSource.Online, DateTime(2100), url);
  }
}

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawPaint(ui.Paint());
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'Jellyflix',
      packageName: 'com.ambark.jellyflix',
      version: '1.2.3',
      buildNumber: '4',
      buildSignature: '',
    );
  });

  /// Shows a [source] image in a [box] and returns the requested URLs.
  Future<List<String>> pumpImage(
    WidgetTester tester, {
    required Size box,
    required Size source,
  }) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    imageCache.clear();
    imageCache.clearLiveImages();

    late _FixedImageCacheManager cacheManager;
    await tester.runAsync(() async {
      cacheManager = _FixedImageCacheManager(
        await _png(source.width.toInt(), source.height.toInt()),
      );
      CachedNetworkImageProvider.defaultCacheManager = cacheManager;
      final api = ApiService(
        logger: JfxLogger(),
        deviceInfoService: FakeDeviceInfoService(),
      );
      await api.registerAccessToken(
        User(id: 'user', serverAdress: 'http://server', token: 'token'),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            apiProvider.overrideWithValue(api),
            databaseProvider.overrideWith((ref, name) => MemoryDatabase()),
          ],
          child: MaterialApp(
            home: Center(
              child: SizedBox.fromSize(
                size: box,
                child: const JellyfinImage(id: 'id', type: ImageType.primary),
              ),
            ),
          ),
        ),
      );
      // Decoding runs outside of the fake clock.
      for (var i = 0; i < 10; i++) {
        await Future.delayed(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 100));
      }
    });
    return cacheManager.urls;
  }

  testWidgets('decodes an oversized image once and within the limit', (
    tester,
  ) async {
    final urls = await pumpImage(
      tester,
      box: const Size(100, 150),
      source: const Size(2000, 3000),
    );
    expect(urls.toSet().single, contains('fillWidth=100&fillHeight=150'));
    expect(imageCache.currentSize, 1);
    // Three times the height of the box, so images up to 3:1 stay sharp.
    expect(imageCache.currentSizeBytes, 450 * 675 * 4);
  });

  testWidgets('does not enlarge an image that already fits', (tester) async {
    await pumpImage(
      tester,
      box: const Size(100, 150),
      source: const Size(100, 150),
    );
    expect(imageCache.currentSize, 1);
    expect(imageCache.currentSizeBytes, 100 * 150 * 4);
  });

  testWidgets('keeps enough pixels to cover the box with a wide image', (
    tester,
  ) async {
    await pumpImage(
      tester,
      box: const Size(100, 150),
      source: const Size(1200, 500),
    );
    expect(imageCache.currentSizeBytes, 450 * 187 * 4);
  });
}
