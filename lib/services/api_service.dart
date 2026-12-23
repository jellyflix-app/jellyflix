import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:jellyflix/models/user.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jellyflix/navigation/app_router.dart';
import 'package:jellyflix/services/device_info_service.dart';
import 'package:jellyflix/services/jfx_logger.dart';
import 'package:media_kit/media_kit.dart';
import 'package:tentacle/tentacle.dart';
import 'package:built_collection/built_collection.dart';

enum AuthCheck { valid, rejected, unreachable, signedOut }

/// The user switched profile or signed out while a sign-in was running, so its
/// result was dropped.
class SessionChangedException implements Exception {}

class ApiService {
  late final JfxLogger _logger;
  final DeviceInfoService _deviceInfoService;
  Tentacle? _jellyfinApi;
  User? _user;
  final StreamController<void> _unauthorized = StreamController.broadcast();
  bool _unauthorizedSignalled = false;

  /// Fires once per token when a request other than sign-in or the token check
  /// itself gets a 401.
  Stream<void> get onUnauthorized => _unauthorized.stream;
  Map<String, String> headers = {
    "Accept": "application/json",
    "Accept-Language": "en-US,en;q=0.5",
    "Accept-Encoding": "gzip, deflate",
    "Authorization": "MediaBrowser Client=\"Jellyflix\", Device=\"notset\", DeviceId=\"Unknown Device Id\", Version=\"10.8.11\"",
    "Content-Type": "application/json",
    "Connection": "keep-alive",
  };

  PlaybackInfoResponse? playbackInfo;

  User? get currentUser => _user;

  ApiService({required logger, DeviceInfoService? deviceInfoService})
    : _deviceInfoService = deviceInfoService ?? DeviceInfoService() {
    _logger = logger;
  }

  Future<String> buildHeader() async {
    var model = await _deviceInfoService.getDeviceModel();
    var deviceId = await _deviceInfoService.getDeviceId();
    var version = await _deviceInfoService.getVersion();
    return "MediaBrowser Client=\"Jellyflix\", Device=\"$model\", DeviceId=\"$deviceId\", Version=\"$version\"";
  }

  Tentacle _newApi(String baseUrl) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        receiveTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 5),
      ),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onError: (e, handler) {
          if (e.response?.statusCode == 401 &&
              !_isAuthPath(e.requestOptions.uri.path) &&
              !_unauthorizedSignalled) {
            _unauthorizedSignalled = true;
            _unauthorized.add(null);
          }
          handler.next(e);
        },
      ),
    );
    return Tentacle(dio: dio);
  }

  static bool _isAuthPath(String path) {
    final p = path.toLowerCase();
    return p.contains("/users/authenticate") ||
        p.contains("/quickconnect/") ||
        p.endsWith("/users/me");
  }

  /// Request headers without any saved (possibly revoked) token.
  Map<String, String> _signInHeaders(String authHeader) => {
    ...headers,
    "Authorization": authHeader,
  };

  /// [canCommit] is called right before the session is replaced. If it returns
  /// false, nothing is changed and [SessionChangedException] is thrown.
  Future<User> login(
    String baseUrl,
    String username,
    String pw, {
    bool Function()? canCommit,
  }) async {
    // TODO add error handling
    String authHeader = await buildHeader();
    final api = _newApi(baseUrl);

    var response = await api.getAuthenticationApi().authenticateUserByName(
      authenticateUserByName: AuthenticateUserByName(
        (b) => b
          ..username = username
          ..pw = pw,
      ),
      headers: _signInHeaders(authHeader),
    );

    if (canCommit?.call() == false) throw SessionChangedException();
    _jellyfinApi = api;
    _unauthorizedSignalled = false;
    headers["Authorization"] =
        "$authHeader, Token=\"${response.data!.accessToken!}\"";

    headers["Origin"] = baseUrl;
    _user = User(
      id: response.data!.user!.id,
      name: response.data!.user!.name,
      password: pw,
      serverAdress: baseUrl,
      token: response.data!.accessToken!,
    );
    return _user!;
  }

  /// See [login] for [canCommit].
  Future<void> registerAccessToken(
    User user, {
    bool Function()? canCommit,
  }) async {
    String authHeader = await buildHeader();

    if (canCommit?.call() == false) throw SessionChangedException();
    // No await from here on, so other calls never see a half-changed session.
    _user = user;
    _jellyfinApi = _newApi(user.serverAdress!);

    _unauthorizedSignalled = false;
    headers["Authorization"] = "$authHeader, Token=\"${user.token}\"";

    headers["Origin"] = user.serverAdress!;
  }

  /// See [login] for [canCommit].
  Future<User?> loginByQuickConnect(
    String baseUrl,
    Function(String) secretCallback,
    CancelToken token, {
    bool Function()? canCommit,
  }) async {
    String authHeader = await buildHeader();
    final signInHeaders = _signInHeaders(authHeader);
    // Local client: an auth check may reset _jellyfinApi while this polls.
    final api = _newApi(baseUrl);

    var response = await api.getAuthenticationApi().initiateQuickConnect(
      headers: signInHeaders,
    );

    final code = response.data?.code;
    final secret = response.data?.secret;
    if (response.statusCode != 200 || code == null || secret == null) {
      return null;
    }

    secretCallback(code);

    while (!token.isCancelled) {
      await Future.delayed(const Duration(milliseconds: 500));
      if (token.isCancelled) break;
      final stateResponse = await api
          .getAuthenticationApi()
          .getQuickConnectState(
            secret: secret,
            headers: signInHeaders,
            cancelToken: token,
          );
      if (stateResponse.data?.authenticated != true) continue;

      final auth = await api
          .getAuthenticationApi()
          .authenticateWithQuickConnect(
            quickConnectDto: QuickConnectDto((b) => b..secret = secret),
            headers: signInHeaders,
            cancelToken: token,
          );
      if (auth.statusCode != 200) {
        return null;
      }

      if (canCommit?.call() == false) throw SessionChangedException();
      _jellyfinApi = api;
      _unauthorizedSignalled = false;
      headers["Authorization"] =
          "$authHeader, Token=\"${auth.data!.accessToken!}\"";
      headers["Origin"] = baseUrl;
      _user = User(
        id: auth.data!.user!.id,
        name: auth.data!.user!.name,
        serverAdress: baseUrl,
        token: auth.data!.accessToken!,
      );
      return _user;
    }

    return null;
  }

  Future<void> logout() async {
    _user = null;
    _jellyfinApi = null;
  }

  Future<AuthCheck> checkAuthentication() async {
    if (_user == null) {
      return AuthCheck.signedOut;
    }
    try {
      var response = await _jellyfinApi!.getUserApi().getCurrentUser(
        headers: headers,
      );
      return response.data!.id == _user!.id
          ? AuthCheck.valid
          : AuthCheck.rejected;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 401 || status == 403) return AuthCheck.rejected;
      return AuthCheck.unreachable;
    } catch (e) {
      return AuthCheck.unreachable;
    }
  }

  Future<BaseItemDto> getItemDetails(String id) async {
    var response = await _jellyfinApi!.getLibraryApi().getItem(
      userId: _user!.id!,
      itemId: id,
      headers: headers,
    );
    return response.data!;
  }

  /// Builds the URL of an item image.
  ///
  /// Without size parameters Jellyfin serves the original file, which can be
  /// several megabytes (e.g. 5K posters). Pass [fillWidth] and [fillHeight]
  /// (cover semantics, both are required by the server) or [maxWidth] /
  /// [maxHeight] so the server scales the image down before sending it.
  /// [tag] identifies the image version and lets the server send long-lived
  /// cache headers.
  String getImageUrl(
    String id,
    ImageType type, {
    int? fillWidth,
    int? fillHeight,
    int? maxWidth,
    int? maxHeight,
    int? quality,
    String? tag,
  }) {
    final base = "${_user!.serverAdress}/Items/$id/Images/${type.name}";
    final isResized =
        fillWidth != null ||
        fillHeight != null ||
        maxWidth != null ||
        maxHeight != null;
    final params = <String, String>{
      if (fillWidth != null) "fillWidth": "$fillWidth",
      if (fillHeight != null) "fillHeight": "$fillHeight",
      if (maxWidth != null) "maxWidth": "$maxWidth",
      if (maxHeight != null) "maxHeight": "$maxHeight",
      if (quality != null || isResized) "quality": "${quality ?? 90}",
      if (tag != null) "tag": tag,
    };
    if (params.isEmpty) return base;
    return "$base?${Uri(queryParameters: params).query}";
  }

  Future<List<BaseItemDto>> getContinueWatching({String? parentId}) async {
    var response = await _jellyfinApi!.getLibraryApi().getResumeItems(
      userId: _user!.id!,
      parentId: parentId,
      headers: headers,
      mediaTypes: [MediaType.video].toBuiltList(),
    );
    return response.data!.items!.toList();
  }

  Future<List<BaseItemDto>> getLatestItems(
    CollectionType collectionType, {
    int? limit,
  }) async {
    List<BaseItemDto> items = [];
    var folders = await getMediaFolders();
    // get all movie collections and their ids
    var movieCollections = folders.where((element) {
      return element.collectionType == collectionType;
    }).toList();
    var movieCollectionIds = movieCollections.map((e) {
      return e.id!;
    }).toList();
    if (limit != null) {
      limit = (limit / movieCollectionIds.length).floor();
      if (limit == 0) {
        limit = 1;
      }
    }

    for (var id in movieCollectionIds) {
      var response = await _jellyfinApi!.getLibraryApi().getLatestMedia(
        userId: _user!.id!,
        parentId: id,
        headers: headers,
        fields: BuiltList<ItemFields>([ItemFields.overview]),
        limit: limit,
      );

      // add response to list
      items.addAll(response.data!);
    }
    return items;
  }

  Future<List<BaseItemDto>> getMediaFolders() async {
    var response = await _jellyfinApi!.getUserViewApi().getUserViews(
      userId: _user!.id!,
      headers: headers,
    );
    // keep only video folders
    var folders = response.data!.items!.where((element) {
      return element.collectionType == CollectionType.movies ||
          element.collectionType == CollectionType.tvshows;
    }).toList();
    return folders;
    //return response.data!;
  }

  Future<List<BaseItemDto>> getEpisodes(String id) async {
    var response = await _jellyfinApi!.getShowApi().getEpisodes(
      userId: _user!.id!,
      seriesId: id,
      headers: headers,
      fields: [ItemFields.mediaSources].toBuiltList(),
    );
    return response.data!.items!.toList();
  }

  Future<List<BaseItemDto>> getFilterItems({
    List<BaseItemDto>? genreIds,
    String? searchTerm,
    bool? isPlayed,
    List<ItemSortBy>? sortBy,
    int? limit,
    int? startIndex,
    List<BaseItemKind>? includeItemTypes,
    List<SortOrder>? sortOrder,
    List<ItemFilter>? filters,
    double? minCommunityRating,
    String? parentId,
  }) async {
    var ids = genreIds == null
        ? null
        : BuiltList<String>.from(genreIds.map((e) => e.id!));
    try {
      var response = await _jellyfinApi!.getLibraryApi().getItems(
        userId: _user!.id!,
        headers: headers,
        genreIds: ids,
        searchTerm: searchTerm,
        recursive: true,
        isPlayed: isPlayed,
        filters: filters?.toBuiltList(),
        sortBy: sortBy?.toBuiltList(),
        sortOrder: sortOrder == null ? null : BuiltList<SortOrder>(sortOrder),
        limit: limit,
        startIndex: startIndex,
        enableTotalRecordCount: false,
        minCommunityRating: minCommunityRating,
        parentId: parentId,
        includeItemTypes: BuiltList<BaseItemKind>(
          includeItemTypes ??
              [
                BaseItemKind.movie,
                BaseItemKind.series,
                BaseItemKind.episode,
                BaseItemKind.boxSet,
              ],
        ),
        fields: BuiltList<ItemFields>([
          ItemFields.overview,
          ItemFields.providerIds,
          ItemFields.mediaSources,
        ]),
      );

      return response.data!.items!.toList();
    } catch (e) {
      return [];
    }
  }

  Future<List<BaseItemDto>> getGenres({
    List<BaseItemKind>? includeItemTypes,
  }) async {
    var response = await _jellyfinApi!.getGenreApi().getGenres(
      userId: _user!.id!,
      headers: headers,
      includeItemTypes:
          (includeItemTypes ??
                  [
                    BaseItemKind.movie,
                    BaseItemKind.series,
                    BaseItemKind.episode,
                    BaseItemKind.boxSet,
                  ])
              .toBuiltList(),
    );
    return response.data!.items!.toList();
  }

  /// Retrieves the stream URL and playback information for a video.
  ///
  /// Returns a [Future] that completes with a tuple containing the stream URL
  /// and the [PlaybackInfoResponse] object.
  ///
  /// The [streamUrl] is a [String] representing the URL of the video stream.
  /// The [playbackInfo] is a [PlaybackInfoResponse] object containing information
  /// about the playback, such as duration, bitrate, and video format.
  ///
  /// maxStreamingBitrate is the default bitrate set in the settings if null
  /// audioStreamIndex is the default audioStreamIndex set by jellyfin if null
  /// subtitleStreamIndex is the default subtitleStreamIndex set by jellyfin if null
  Future<PlaybackInfoResponse> getPlaybackInfo({
    required String itemId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? maxStreamingBitrate,
    int? startTimeTicks,
    bool forDownload = false,
  }) async {
    Response<PlaybackInfoResponse> response = await postPlaybackInfoRequest(
      itemId,
      maxStreamingBitrate,
      audioStreamIndex,
      subtitleStreamIndex,
      startTimeTicks,
      false,
      forDownload: forDownload,
    );

    if ((response.data!.mediaSources!.toList().first.supportsDirectStream ==
            false) &&
        response.data!.mediaSources!.first.supportsTranscoding == true) {
      if (response.data!.mediaSources!.first.transcodingUrl == null) {
        response = await postPlaybackInfoRequest(
          itemId,
          maxStreamingBitrate,
          audioStreamIndex,
          subtitleStreamIndex,
          startTimeTicks,
          true,
          forDownload: forDownload,
        );
      }
    }
    return response.data!;
  }

  /// Whether [source] should be played straight from its remote [Path]
  /// instead of through our server's /Videos/.../stream endpoint.
  ///
  /// A MediaSource can be marked IsRemote with an http(s) Path on a
  /// third-party host the server has no local copy of (live TV, channel
  /// plugins, gateway servers). jellyfin-web plays such a Path directly.
  /// We only do so when the server did not hand us a transcode: a
  /// TranscodingUrl means the server wants to adapt the stream (bitrate
  /// limit, audio or subtitle selection), which the raw Path cannot do.
  bool _isRemoteDirectPlay(MediaSourceInfo source) {
    final path = source.path;
    return source.supportsDirectPlay == true &&
        source.isRemote == true &&
        source.protocol == MediaProtocol.http &&
        source.transcodingUrl == null &&
        path != null &&
        (path.startsWith("http://") || path.startsWith("https://"));
  }

  String getStreamUrl(PlaybackInfoResponse playbackInfo) {
    final source = playbackInfo.mediaSources!.first;
    if (_isRemoteDirectPlay(source)) {
      _logger.info("Stream url (direct remote): ${source.path}");
      return source.path!;
    }
    if (source.supportsDirectStream == true) {
      String url =
          "${_user!.serverAdress}/Videos/${source.id}/stream.${source.container}?mediaSourceId=${source.id}&AudioStreamIndex=${source.defaultAudioStreamIndex!}&SubtitleStreamIndex=${source.defaultSubtitleStreamIndex ?? -1}&Static=true";
      _logger.info("Stream url: $url");
      return url;
    } else if (source.supportsTranscoding == true) {
      String url = "${_user!.serverAdress}${source.transcodingUrl}";
      _logger.info("Stream url: $url");
      return url;
    }
    throw Exception("Couldn't get stream url");
  }

  /// HTTP headers for opening the URL [getStreamUrl] returns for
  /// [playbackInfo].
  ///
  /// Server URLs get our Jellyfin headers (Authorization, ...). A remote
  /// Path is a third-party host: it must never see our token, but it gets
  /// the source's RequiredHttpHeaders, which the server would otherwise
  /// have added when proxying the stream.
  Map<String, String> getStreamHeaders(PlaybackInfoResponse playbackInfo) {
    final source = playbackInfo.mediaSources!.first;
    if (!_isRemoteDirectPlay(source)) {
      return headers;
    }
    final required = source.requiredHttpHeaders;
    if (required == null) {
      return const <String, String>{};
    }
    return {
      for (final entry in required.entries)
        if (entry.value != null) entry.key: entry.value!,
    };
  }

  Future<Response<PlaybackInfoResponse>> postPlaybackInfoRequest(
    String itemId,
    int? maxStreaminBitrate,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? startTimeTicks,
    bool forceTranscoding, {
    bool forDownload = false,
  }) async {
    var deviceProfile = DeviceProfileBuilder();
    deviceProfile.directPlayProfiles = ListBuilder([
      DirectPlayProfile((b) => b..type = DlnaProfileType.video),
    ]);
    deviceProfile.transcodingProfiles = ListBuilder<TranscodingProfile>([
      forDownload
          // Downloads use a progressive transcode into a single Matroska file:
          // one long HTTP response that the server encodes linearly. Unlike
          // HLS it doesn't depend on segment requests to keep the job alive,
          // and it can embed the selected audio and subtitle track.
          ? TranscodingProfile(
              (b) => b
                ..container = "mkv"
                ..type = DlnaProfileType.video
                ..audioCodec = "aac,ac3,eac3"
                ..videoCodec = "h264,hevc"
                ..protocol = MediaStreamProtocol.http
                // a guessed Content-Length would truncate or break the file
                ..estimateContentLength = false,
            )
          : TranscodingProfile(
              (b) => b
                ..container = "ts"
                ..type = DlnaProfileType.video
                ..audioCodec = "aac,ac3,eac3"
                ..videoCodec = "h264,hevc"
                ..protocol = MediaStreamProtocol.hls,
            ),
    ]);

    deviceProfile.containerProfiles = ListBuilder<ContainerProfile>([]);
    deviceProfile.subtitleProfiles = ListBuilder<SubtitleProfile>([
      // Jellyfin passes the format of an embed profile to ffmpeg as the encoder
      // name, which is "webvtt". "vtt" doesn't exist there.
      SubtitleProfile(
        (b) => b
          ..format = "webvtt"
          ..method = SubtitleDeliveryMethod.embed,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "vtt"
          ..method = SubtitleDeliveryMethod.external_,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "ssa"
          ..method = SubtitleDeliveryMethod.embed,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "ssa"
          ..method = SubtitleDeliveryMethod.external_,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "ass"
          ..method = SubtitleDeliveryMethod.embed,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "ass"
          ..method = SubtitleDeliveryMethod.external_,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "srt"
          ..method = SubtitleDeliveryMethod.embed,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "srt"
          ..method = SubtitleDeliveryMethod.external_,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "pgs"
          ..method = SubtitleDeliveryMethod.embed,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "pgs"
          ..method = SubtitleDeliveryMethod.external_,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "pgssub"
          ..method = SubtitleDeliveryMethod.embed,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "pgssub"
          ..method = SubtitleDeliveryMethod.external_,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "dvdsub"
          ..method = SubtitleDeliveryMethod.embed,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "dvdsub"
          ..method = SubtitleDeliveryMethod.external_,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "dvbsub"
          ..method = SubtitleDeliveryMethod.embed,
      ),
      SubtitleProfile(
        (b) => b
          ..format = "dvbsub"
          ..method = SubtitleDeliveryMethod.external_,
      ),
    ]);
    var response = await _jellyfinApi!.getMediaInfoApi().getPostedPlaybackInfo(
      itemId: itemId,
      headers: headers,
      playbackInfoDto: PlaybackInfoDto(
        (b) => b
          ..userId = _user!.id!
          ..mediaSourceId = itemId
          ..autoOpenLiveStream = true
          ..enableDirectPlay = !forceTranscoding
          ..enableDirectStream = !forceTranscoding
          ..startTimeTicks = startTimeTicks
          ..maxStreamingBitrate =
              maxStreaminBitrate ??
              1000000000 // TODO set in settings
          ..audioStreamIndex =
              audioStreamIndex // should use the default audioStream determined by jellyfin if null
          ..subtitleStreamIndex = subtitleStreamIndex
          ..deviceProfile = deviceProfile,
      ),
    );

    // Download requests must not replace the info of the item that is
    // currently playing (used to report playback progress and stop).
    if (!forDownload) {
      playbackInfo = response.data;
    }
    return response;
  }

  /// Stops the server-side transcoding job of a play session.
  Future<void> stopActiveEncoding({
    required String deviceId,
    required String playSessionId,
  }) async {
    await Dio().delete(
      "${_user!.serverAdress}/Videos/ActiveEncodings",
      queryParameters: {"deviceId": deviceId, "playSessionId": playSessionId},
      options: Options(headers: headers),
    );
  }

  Future<int> authorizeQuickConnect(String secret) async {
    try {
      var response = await _jellyfinApi!
          .getAuthenticationApi()
          .authorizeQuickConnect(code: secret, headers: headers);
      if (response.data! == true) {
        return 200;
      } else {
        return 400;
      }
    } on DioException catch (error) {
      return error.response!.statusCode ?? 400;
    }
  }

  Future<List<BaseItemDto>> getTopTenPopular() async {
    // TODO cache to increase performance
    // get locale
    Locale locale = Localizations.localeOf(navigatorKey.currentContext!);
    String countryCode = locale.countryCode ?? locale.languageCode;
    countryCode = countryCode.toUpperCase();
    Response responseMovie;
    // get top 10000 from url
    try {
      responseMovie = await Dio().get(
        "https://raw.githubusercontent.com/jellyflix-app/popular-movies-data/main/$countryCode-popular-movie.json",
      );
    } catch (e) {
      responseMovie = await Dio().get(
        "https://raw.githubusercontent.com/jellyflix-app/popular-movies-data/main/US-popular-movie.json",
      );
    }
    // TMDB tv shows regions filter doesn't work
    var responseTv = await Dio().get(
      "https://raw.githubusercontent.com/jellyflix-app/popular-movies-data/main/US-popular-tv.json",
    );

    List movieJson = jsonDecode(responseMovie.data);
    List tvJson = jsonDecode(responseTv.data);

    List<BaseItemDto> library = await getFilterItems(
      includeItemTypes: [BaseItemKind.movie, BaseItemKind.series],
    );
    List<BaseItemDto> movieLibrary = library.where((element) {
      return element.type == BaseItemKind.movie;
    }).toList();
    List<BaseItemDto> tvLibrary = library.where((element) {
      return element.type == BaseItemKind.series;
    }).toList();
    library = movieLibrary + tvLibrary;

    List<dynamic> popular = matchItemWithPopularity(movieLibrary, movieJson);
    List<dynamic> popularTv = matchItemWithPopularity(tvLibrary, tvJson);

    popular.addAll(popularTv);

    // sort by popularity
    popular.sort((a, b) {
      return b["p"].compareTo(a["p"]);
    });

    // find the top then in library
    List<BaseItemDto> top10 = [];
    for (var i = 0; i < popular.length; i++) {
      var movie = popular[i];
      int movieId = movie["i"];
      for (var element in library) {
        if (element.providerIds == null) continue;
        if (element.providerIds!["Tmdb"] == null) continue;
        if (int.parse(element.providerIds!["Tmdb"]!) == movieId) {
          top10.add(element);
          break;
        }
      }

      if (top10.length == 10) {
        break;
      }
    }

    return top10;
  }

  List<dynamic> matchItemWithPopularity(
    List<BaseItemDto> library,
    List<dynamic> movieJson,
  ) {
    var popular = [];
    // check if providerId in library is in json file and return the movieJson entry
    for (var movie in library) {
      if (movie.providerIds == null) continue;
      var movieId = movie.providerIds!["Tmdb"];
      if (movieId != null) {
        var movieEntry = movieJson.firstWhere((element) {
          return element["i"] == int.parse(movieId);
        }, orElse: () => null);
        if (movieEntry != null) {
          popular.add(movieEntry);
        }
      }
    }

    // sort by popularity
    popular.sort((a, b) {
      return b["p"].compareTo(a["p"]);
    });
    return popular;
  }

  Future<void> reportStartPlayback(
    int positionTicks, {
    bool isPaused = false,
  }) async {
    await _jellyfinApi!.getSessionApi().reportPlaybackStart(
      headers: headers,
      playbackStartInfo: PlaybackStartInfo(
        (b) => b
          ..itemId = playbackInfo!.mediaSources!.first.id!
          ..mediaSourceId = playbackInfo!.mediaSources!.first.id!
          ..playbackStartTimeTicks =
              DateTime.now().millisecondsSinceEpoch * 10000
          ..positionTicks = positionTicks
          ..isPaused = isPaused
          ..playSessionId = playbackInfo!.playSessionId
          ..audioStreamIndex =
              playbackInfo!.mediaSources!.first.defaultAudioStreamIndex
          ..subtitleStreamIndex =
              playbackInfo!.mediaSources!.first.defaultSubtitleStreamIndex,
      ),
    );
  }

  Future<void> reportPlaybackProgress(
    int positionTicks, {
    required bool isPaused,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) async {
    await _jellyfinApi!.getSessionApi().reportPlaybackProgress(
      headers: headers,
      playbackProgressInfo: PlaybackProgressInfo(
        (b) => b
          ..itemId = playbackInfo!.mediaSources!.first.id!
          ..mediaSourceId = playbackInfo!.mediaSources!.first.id!
          ..positionTicks = positionTicks
          ..isPaused = isPaused
          ..playSessionId = playbackInfo!.playSessionId
          ..audioStreamIndex =
              audioStreamIndex ??
              playbackInfo!.mediaSources!.first.defaultAudioStreamIndex
          ..subtitleStreamIndex =
              subtitleStreamIndex ??
              playbackInfo!.mediaSources!.first.defaultSubtitleStreamIndex,
      ),
    );
  }

  Future<void> reportStopPlayback(
    int positionTicks, {
    String? itemId,
    String? playSessionId,
  }) async {
    await _jellyfinApi!.getSessionApi().reportPlaybackStopped(
      headers: headers,
      playbackStopInfo: PlaybackStopInfo(
        (b) => b
          ..itemId = itemId ?? playbackInfo?.mediaSources?.first.id
          ..mediaSourceId = itemId ?? playbackInfo?.mediaSources?.first.id
          ..positionTicks = positionTicks
          ..playSessionId = playSessionId ?? playbackInfo?.playSessionId,
      ),
    );
  }

  Future<List<BaseItemDto>> getNextUpEpisode({String? seriesId}) async {
    try {
      Response<BaseItemDtoQueryResult> response = await _jellyfinApi!
          .getShowApi()
          .getNextUp(
            headers: headers,
            seriesId: seriesId,
            enableTotalRecordCount: false,
            userId: _user!.id!,
          );
      return response.data!.items!.toList();
    } catch (e) {
      return [];
    }
  }

  Future<List<BaseItemDto>> continueWatchingAndNextUp() async {
    var continueWatching = await getContinueWatching();
    var nextUp = await getNextUpEpisode();

    // keep only unique items
    nextUp = nextUp.where((element) {
      return !continueWatching.contains(element);
    }).toList();

    return continueWatching + nextUp;
  }

  Future<List<BaseItemDto>> similarItems(String itemId, {int? limit}) async {
    var similarItems = await _jellyfinApi!.getLibraryApi().getSimilarItems(
      headers: headers,
      userId: _user!.id!,
      itemId: itemId,
      limit: limit,
      fields: [ItemFields.overview].toBuiltList(),
    );

    return similarItems.data!.items!.toList();
  }

  Future<List<BaseItemDto>> similarItemsByLastWatched() async {
    var recentlyPlayed = await getFilterItems(
      isPlayed: true,
      sortBy: [ItemSortBy.datePlayed],
      limit: 1,
    );
    if (recentlyPlayed.isEmpty) {
      return [];
    }
    if (recentlyPlayed.first.type == BaseItemKind.episode) {
      return await similarItems(recentlyPlayed.first.seriesId!);
    }
    return await similarItems(recentlyPlayed.first.id!);
  }

  Future<List<BaseItemDto>> getPlaylistItems(String playlistId) async {
    var response = await _jellyfinApi!.getPlaylistApi().getPlaylistItems(
      headers: headers,
      userId: _user!.id!,
      playlistId: playlistId,
    );
    return response.data!.items!.toList();
  }

  Future<String> getWatchlistId() async {
    var views = await _jellyfinApi!.getUserViewApi().getUserViews(
      userId: _user!.id!,
      headers: headers,
    );
    // firstWhere views name == playlist
    Response<BaseItemDtoQueryResult>? playlist;
    for (var view in views.data!.items!) {
      if (view.collectionType == CollectionType.playlists) {
        String? playlistsId = view.id;
        // abort if no playlists folder exists
        if (playlistsId == null) {
          break;
        }

        // filter playlist by name
        playlist = await _jellyfinApi!.getLibraryApi().getItems(
          userId: _user!.id!,
          headers: headers,
          includeItemTypes: BuiltList<BaseItemKind>([BaseItemKind.folder]),
          parentId: playlistsId,
          searchTerm: "watchlist",
        );
        break;
      }
    }

    if (playlist != null && playlist.data!.items!.isNotEmpty) {
      return playlist.data!.items!.first.id!;
    } else {
      // create watchlist playlist
      var playlistResult = await _jellyfinApi!.getPlaylistApi().createPlaylist(
        headers: headers,
        createPlaylistDto: CreatePlaylistDto(
          (b) => b
            ..isPublic = false
            ..name = "watchlist"
            ..userId = _user!.id!,
        ),
      );

      return playlistResult.data!.id!;
    }
  }

  Future<List<BaseItemDto>> getWatchlist() async {
    String watchlistId = await getWatchlistId();

    var watchlist = await getPlaylistItems(watchlistId);

    return watchlist;
  }

  Future<void> updateWatchlist(String itemId, bool add) async {
    String watchlistId = await getWatchlistId();
    if (add) {
      await _jellyfinApi!.getPlaylistApi().addItemToPlaylist(
        headers: headers,
        userId: _user!.id!,
        playlistId: watchlistId,
        ids: [itemId].toBuiltList(),
      );
    } else {
      var watchlistItems = await getWatchlist();
      // get playlist item id
      String playlistItemId =
          watchlistItems.firstWhere((element) {
            return element.id! == itemId;
          }).playlistItemId ??
          "";
      await _jellyfinApi!.getPlaylistApi().removeItemFromPlaylist(
        headers: headers,
        playlistId: watchlistId,
        entryIds: [playlistItemId].toBuiltList(),
      );
    }
  }

  Future<List<RecommendationDto>> getRecommendations() async {
    //! api only exists for movies
    var folders = await getMediaFolders();

    var movieCollections = folders.where((element) {
      return element.collectionType == CollectionType.movies;
    }).toList();
    var movieCollectionIds = movieCollections.map((e) {
      return e.id!;
    }).toList();

    List<RecommendationDto> recommendations = [];
    for (String folderId in movieCollectionIds) {
      var response = await _jellyfinApi!.getMovieApi().getMovieRecommendations(
        userId: _user!.id!,
        headers: headers,
        parentId: folderId,
      );
      // add response to list
      recommendations.addAll(response.data!);
    }

    return recommendations;
  }

  Future<void> startLibraryScan() async {
    await _jellyfinApi!.getLibraryApi().refreshLibrary(headers: headers);
  }

  Future<List<BaseItemDto>> getHeaderRecommendation() async {
    return await getFilterItems(
          sortBy: [ItemSortBy.dateCreated],
          sortOrder: [SortOrder.descending],
          includeItemTypes: [BaseItemKind.movie],
          limit: 3,
        ) +
        await getFilterItems(
          sortBy: [ItemSortBy.dateLastContentAdded],
          sortOrder: [SortOrder.descending],
          includeItemTypes: [BaseItemKind.series],
          limit: 4,
        );
  }

  Future<void> markAsPlayed({
    required String itemId,
    required bool played,
  }) async {
    if (played) {
      await _jellyfinApi!.getUserDataApi().markPlayedItem(
        userId: _user!.id!,
        itemId: itemId,
        headers: headers,
      );
    } else {
      await _jellyfinApi!.getUserDataApi().markUnplayedItem(
        userId: _user!.id!,
        itemId: itemId,
        headers: headers,
      );
    }
  }

  /// Fetches the Jellyfin user setting that controls whether episode thumbnails
  /// are shown instead of the series poster in Continue Watching / Next Up.
  Future<bool> getUseEpisodeImagesInNextUpAndResume() async {
    try {
      final response = await _jellyfinApi!
          .getDisplayPreferenceApi()
          .getDisplayPreferences(
            displayPreferencesId: 'usersettings',
            client: 'emby',
            userId: _user!.id!,
            headers: headers,
          );

      final value =
          response.data?.customPrefs?['useEpisodeImagesInNextUpAndResume'];
      return value == 'true';
    } catch (e) {
      return false;
    }
  }

  /// Saves the Jellyfin user setting that controls whether episode thumbnails
  /// are shown instead of the series poster in Continue Watching / Next Up.
  Future<void> setUseEpisodeImagesInNextUpAndResume(bool value) async {
    final response = await _jellyfinApi!
        .getDisplayPreferenceApi()
        .getDisplayPreferences(
          displayPreferencesId: 'usersettings',
          client: 'emby',
          userId: _user!.id!,
          headers: headers,
        );
    final prefs = response.data!;
    final updated = prefs.rebuild((b) {
      b.customPrefs['useEpisodeImagesInNextUpAndResume'] = value.toString();
    });
    await _jellyfinApi!.getDisplayPreferenceApi().updateDisplayPreferences(
      displayPreferencesId: 'usersettings',
      client: 'emby',
      displayPreferencesDto: updated,
      userId: _user!.id!,
      headers: headers,
    );
  }

  Future<bool?> ping({User? user}) async {
    user ?? _user;
    // returns false if serverAdress is null or server is unreachable
    if (user?.serverAdress == null) {
      return null;
    }

    try {
      var result = await Dio()
          .get("${user!.serverAdress!}/System/Ping")
          .timeout(const Duration(seconds: 2));
      if (result.statusCode == 200) {
        return true;
      } else {
        return false;
      }
    } catch (e) {
      return false;
    }
  }

  Future<SubtitleTrack> getExternalSubtitleTrack({
    required String deliveryUrl,
  }) async {
    if (deliveryUrl.split("?")[0].endsWith(".vtt")) {
      var response = await Dio().get(_user!.serverAdress! + deliveryUrl);
      String subtitleData = cleanVttSubtitle(response.data);
      return SubtitleTrack.data(subtitleData);
    } else {
      return SubtitleTrack.uri(_user!.serverAdress! + deliveryUrl);
    }
  }

  Future<Uint8List> getExternalSubtitle({required String deliveryUrl}) async {
    var response = await Dio().get(
      _user!.serverAdress! + deliveryUrl,
      options: Options(responseType: ResponseType.bytes),
    );
    if (deliveryUrl.split("?")[0].endsWith(".vtt")) {
      // convert to String and clean the subtitle
      String subtitleData = utf8.decode(response.data);
      subtitleData = cleanVttSubtitle(subtitleData);
      return utf8.encode(subtitleData);
    } else {
      return response.data;
    }
  }

  String cleanVttSubtitle(String vtt) {
    final lines = vtt.split('\n');
    final result = <String>[];
    for (var line in lines) {
      // Skip lines that contain 'Region:' or 'region:'
      if (!line.startsWith('Region:') && !line.contains('region:')) {
        result.add(line);
      } else if (line.contains('region:')) {
        // Remove 'region:' parameter within timestamp lines
        final modifiedLine = line.replaceAll(RegExp(r'region:[^\s]+'), '');
        result.add(modifiedLine.trim());
      }
    }
    return result.join("\n");
  }
}
