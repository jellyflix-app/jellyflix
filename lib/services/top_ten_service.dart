import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:jellyflix/services/api_service.dart';
import 'package:jellyflix/services/database_service.dart';
import 'package:jellyflix/services/jfx_logger.dart';
import 'package:tentacle/tentacle.dart';

/// Input of [rankByPopularity]. The rankings are the raw JSON files, the
/// libraries map TMDB ids to Jellyfin item ids.
typedef PopularityInput = ({
  String movieRanking,
  String tvRanking,
  Map<int, String> movies,
  Map<int, String> shows,
});

/// Returns the ids of the ten most popular items that are in the library.
///
/// Movies and shows are looked up separately because TMDB ids are only unique
/// within each of the two.
List<String> rankByPopularity(PopularityInput input) {
  final matches = <({String id, num popularity})>[];

  void match(String ranking, Map<int, String> library) {
    for (final entry in jsonDecode(ranking) as List) {
      final id = library[entry["i"]];
      if (id != null) matches.add((id: id, popularity: entry["p"] as num));
    }
  }

  match(input.movieRanking, input.movies);
  match(input.tvRanking, input.shows);
  matches.sort((a, b) => b.popularity.compareTo(a.popularity));

  // toSet drops items the ranking lists twice and keeps the order.
  return matches.map((e) => e.id).toSet().take(10).toList();
}

/// Provides the top 10 row and remembers its result between app starts.
class TopTenService {
  static const maxAge = Duration(hours: 24);

  final ApiService _api;
  final DatabaseService _database;
  final JfxLogger _logger;
  final DateTime Function() _now;

  TopTenService({
    required this._api,
    required this._database,
    required this._logger,
    this._now = DateTime.now,
  });

  /// Emits the stored top 10 right away, if there is one, and a new one when
  /// the stored one is missing, outdated or for another country.
  Stream<List<BaseItemDto>> watch(String countryCode) async* {
    final user = _api.currentUser!;
    // Compares the values because signing in again replaces the user object.
    bool isSameProfile() =>
        _api.currentUser?.id == user.id &&
        _api.currentUser?.serverAdress == user.serverAdress;
    final key = "topTen-${user.id}-${user.serverAdress}";
    final cached = _database.get(key);
    var cachedIds = <String>[];

    if (cached is Map) {
      cachedIds = List<String>.from(cached["ids"]);
      try {
        // Only ids are stored, so watched state and deletions are up to date.
        final items = await _api.getItemsByIds(cachedIds);
        if (items.isEmpty) {
          cachedIds = [];
        } else {
          yield items;
        }
      } catch (e) {
        _logger.warning("Top 10: Could not load the stored items: $e");
        cachedIds = [];
      }
      if (cachedIds.isNotEmpty && _isFresh(cached, countryCode)) return;
    }

    try {
      // Checked before and after: the library is requested for the current
      // profile, and the user can switch to another one and back meanwhile.
      if (!isSameProfile()) return;
      final ids = await _compute(countryCode);
      if (!isSameProfile()) return;
      // An empty result is not stored, so a new library is picked up soon.
      if (ids.isNotEmpty) {
        await _database.put(key, {
          "ids": ids,
          "country": countryCode,
          "computedAt": _now().millisecondsSinceEpoch,
        });
      }
      if (cachedIds.isNotEmpty && listEquals(ids, cachedIds)) return;
      yield ids.isEmpty ? [] : await _api.getItemsByIds(ids);
    } catch (e) {
      _logger.warning("Top 10: Could not compute the ranking: $e");
      // Keep showing the stored items if there are any.
      if (cachedIds.isEmpty) rethrow;
    }
  }

  bool _isFresh(Map cached, String countryCode) {
    final age = _now().difference(
      DateTime.fromMillisecondsSinceEpoch(cached["computedAt"]),
    );
    return cached["country"] == countryCode && !age.isNegative && age < maxAge;
  }

  Future<List<String>> _compute(String countryCode) async {
    final (movieRanking, tvRanking, library) = await (
      _movieRanking(countryCode),
      // TMDB tv shows regions filter doesn't work
      _api.getPopularityRanking("US-popular-tv"),
      _api.getLibraryProviderIds(),
    ).wait;

    final movies = <int, String>{};
    final shows = <int, String>{};
    for (final item in library) {
      final tmdbId = int.tryParse(item.providerIds?["Tmdb"] ?? "");
      if (tmdbId == null) continue;
      final target = item.type == BaseItemKind.movie ? movies : shows;
      target.putIfAbsent(tmdbId, () => item.id!);
    }

    return compute(rankByPopularity, (
      movieRanking: movieRanking,
      tvRanking: tvRanking,
      movies: movies,
      shows: shows,
    ));
  }

  Future<String> _movieRanking(String countryCode) async {
    try {
      return await _api.getPopularityRanking("$countryCode-popular-movie");
    } on DioException catch (e) {
      // Not every country has its own list. Other errors are temporary and must
      // not store the US ranking as the one of this country.
      if (e.response?.statusCode != 404) rethrow;
      return _api.getPopularityRanking("US-popular-movie");
    }
  }
}
