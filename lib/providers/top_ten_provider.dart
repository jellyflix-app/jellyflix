import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jellyflix/providers/api_provider.dart';
import 'package:jellyflix/providers/database_provider.dart';
import 'package:jellyflix/providers/logger_provider.dart';
import 'package:jellyflix/services/top_ten_service.dart';
import 'package:tentacle/tentacle.dart';

/// The user is part of the key so switching profiles never shows the top 10 of
/// another library.
typedef TopTenKey = ({String? userId, String? server, String countryCode});

final topTenProvider = StreamProvider.autoDispose
    .family<List<BaseItemDto>, TopTenKey>((ref, key) {
      return TopTenService(
        api: ref.read(apiProvider),
        database: ref.read(databaseProvider("settings")),
        logger: ref.read(loggerProvider),
      ).watch(key.countryCode);
    });
