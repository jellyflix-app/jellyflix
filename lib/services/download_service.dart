import 'dart:async';
import 'dart:convert';

import 'package:background_downloader/background_downloader.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:jellyflix/models/playback_info_response_serializer.dart';
import 'package:jellyflix/services/jfx_logger.dart';
import 'package:universal_io/io.dart';
import 'package:tentacle/tentacle.dart';
import 'package:path_provider/path_provider.dart';
import 'package:jellyflix/l10n/generated/app_localizations.dart';

import 'package:jellyflix/models/download_metadata.dart';
import 'package:jellyflix/navigation/app_router.dart';
import 'package:jellyflix/providers/scaffold_key.dart';
import 'package:jellyflix/services/api_service.dart';
import 'package:jellyflix/services/connectivity_service.dart';
import 'package:jellyflix/services/storage_service.dart';

/// Thrown when a download wouldn't fit on the device.
class InsufficientStorageException implements Exception {
  /// Bytes the download needs, including the reserve that stays free.
  final int requiredBytes;

  /// Free bytes, minus what running downloads still need.
  final int availableBytes;

  InsufficientStorageException({
    required this.requiredBytes,
    required this.availableBytes,
  });

  @override
  String toString() =>
      "InsufficientStorageException: $requiredBytes bytes required, $availableBytes available";
}

/// Downloads one item for offline playback.
///
/// The media is fetched as a single file by a [FileDownloader] task, which
/// runs in the OS download service (URLSession on iOS, WorkManager/UIDT on
/// Android, an isolate on desktop) and survives the app being suspended:
///
/// * If the server can send the original file within the download bitrate,
///   the file is downloaded as is (resumable with Range requests).
/// * Otherwise the server transcodes it progressively into one Matroska file
///   (`/Videos/{id}/stream.mkv?static=false…`) with the selected audio track
///   and subtitle. The response has no Content-Length and can't be resumed,
///   so an interrupted transcode restarts from the beginning.
///
/// Per item folder (`<documents>/jellyflix/downloads/<itemId>/`):
/// `metadata.json`, `playback_info.json`, `image.jpg`, the media file and an
/// optional external subtitle file. File references are stored relative to
/// that folder and resolved when read.
class DownloadService {
  static const String downloadGroup = "jellyflix-media";
  static const String _downloadsSubdirectory = "jellyflix/downloads";

  /// Space that has to stay free after all downloads are complete.
  static const int _reservedBytes = 1024 * 1024 * 1024;

  /// Extra room on top of the bitrate-based estimate of a transcode.
  static const double _transcodeSizeMargin = 1.1;

  static final Map<String, DownloadService> _instances = {};

  final ApiService _api;
  late final String itemId;
  late final ConnectivityService connectivityService;
  late final JfxLogger logger;
  Dio? _dio;

  /// True from the moment a download is requested until the media task has
  /// reached a final state. Updated by [calculateProgress].
  bool isDownloading = false;

  /// True while [_startDownload] prepares the folder and enqueues the task,
  /// before the downloader knows about the task.
  bool _isStarting = false;

  factory DownloadService(
    api, {
    required String itemId,
    required ConnectivityService connectivityService,
    required JfxLogger logger,
  }) {
    if (_instances.containsKey(itemId)) {
      return _instances[itemId]!;
    } else {
      final instance = DownloadService._internal(
        api,
        itemId: itemId,
        connectivityService: connectivityService,
        logger: logger,
      );
      _instances[itemId] = instance;
      return instance;
    }
  }

  DownloadService._internal(
    this._api, {
    required this.itemId,
    required this.connectivityService,
    required this.logger,
  }) {
    if (_api.currentUser != null) {
      _dio = Dio(
        BaseOptions(
          headers: _api.headers,
          baseUrl: _api.currentUser!.serverAdress!,
        ),
      );
    }
    connectivityService.connectionStatusStream.listen((isConnected) {
      if (isConnected && _api.currentUser?.serverAdress != null) {
        _dio = Dio(
          BaseOptions(
            headers: _api.headers,
            baseUrl: _api.currentUser!.serverAdress!,
          ),
        );
      } else {
        _dio = null;
      }
    });
  }

  /// Configures and starts the background downloader. Call once at startup
  /// before any download is enqueued or queried.
  static Future<void> initialize() async {
    if (!(Platform.isAndroid ||
        Platform.isIOS ||
        Platform.isMacOS ||
        Platform.isWindows ||
        Platform.isLinux)) {
      return;
    }
    await FileDownloader().configure(
      globalConfig: [
        // Media files are large; check that they fit before starting.
        // Second line of defense for original files: only applies when the
        // server sends a Content-Length, so not for transcodes. Those are
        // checked by [_checkAvailableSpace] before they're enqueued.
        (Config.checkAvailableSpace, _reservedBytes ~/ (1024 * 1024)),
      ],
      androidConfig: [
        // Foreground mode removes WorkManager's 9-minute limit. A transcode
        // can't be paused/resumed, so it must run in one go.
        (Config.runInForeground, Config.always),
      ],
      iOSConfig: [
        // A slow transcode of a long movie can exceed the 4-hour default.
        (Config.resourceTimeout, const Duration(hours: 24)),
        (Config.excludeFromCloudBackup, Config.always),
      ],
    );
    // Tracks tasks in the database (survives restarts), picks up tasks that
    // finished while the app was suspended and reschedules killed ones.
    await FileDownloader().start();
  }

  static Future<String> getDownloadDirectory() async {
    final Directory appDocumentsDir = await getApplicationDocumentsDirectory();
    return "${appDocumentsDir.path}${Platform.pathSeparator}jellyflix${Platform.pathSeparator}downloads";
  }

  static Future<List<String>> getDownloadedItems() async {
    var downloadDir = await getDownloadDirectory();
    if (!await Directory(downloadDir).exists()) {
      return [];
    }

    // get all folders in downloadDir
    var contents = await Directory(downloadDir)
        .list()
        .where((event) => event is Directory)
        .map((event) => event.path.split(Platform.pathSeparator).last)
        .toList();
    return contents;
  }

  /// The background downloader task id of this item's media file.
  String get _taskId => "media-$itemId";

  Future<String> _getItemDirectory() async {
    return "${await getDownloadDirectory()}${Platform.pathSeparator}$itemId";
  }

  /// Resolves a file reference from the item's stored data to a path inside
  /// the current item folder. Legacy downloads stored absolute paths, which
  /// break when the app container moves (e.g. on iOS after an update).
  Future<String> _resolveInItemDirectory(String fileReference) async {
    var fileName = fileReference.split(RegExp(r"[/\\]")).last;
    return "${await _getItemDirectory()}${Platform.pathSeparator}$fileName";
  }

  Future<String> getDownloadedItemPath() async {
    return (await getMetadata()).path!;
  }

  Future<PlaybackInfoResponse> getDownloadInfo({
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    required int downloadBitrate,
  }) async {
    return (await _api.getPlaybackInfo(
      itemId: itemId,
      maxStreamingBitrate: downloadBitrate,
      audioStreamIndex: audioStreamIndex,
      subtitleStreamIndex: subtitleStreamIndex,
      forDownload: true,
    ));
  }

  void downloadItem({
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    required int downloadBitrate,
  }) {
    isDownloading = true;
    _isStarting = true;
    logger.verbose("Downloads: Downloading item: $itemId");
    _startDownload(
          audioStreamIndex: audioStreamIndex,
          subtitleStreamIndex: subtitleStreamIndex,
          downloadBitrate: downloadBitrate,
        )
        .catchError((Object error, StackTrace stackTrace) async {
          isDownloading = false;
          var l10n = _localizations();
          if (error is InsufficientStorageException) {
            // Nothing was changed yet: an interrupted download stays as it is.
            logger.warning("Downloads: $error");
            rootScaffoldMessengerKey.currentState?.showSnackBar(
              SnackBar(
                content: Text(
                  l10n?.notEnoughStorage(
                        _formatGigabytes(error.requiredBytes),
                        _formatGigabytes(error.availableBytes),
                      ) ??
                      error.toString(),
                ),
              ),
            );
            return;
          }
          logger.error(
            "Downloads: Error downloading item: $itemId: $stackTrace",
            error: error,
          );
          rootScaffoldMessengerKey.currentState?.showSnackBar(
            SnackBar(content: Text(l10n?.downloadFailed ?? "Download failed")),
          );
          // don't leave a half-prepared folder behind that looks like a download
          await removeDownload();
        })
        .whenComplete(() => _isStarting = false);
  }

  Future<void> _startDownload({
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    required int downloadBitrate,
  }) async {
    PlaybackInfoResponse playbackInfo = await getDownloadInfo(
      downloadBitrate: downloadBitrate,
      audioStreamIndex: audioStreamIndex,
      subtitleStreamIndex: subtitleStreamIndex,
    );
    logger.verbose("Downloads: PlaybackInfo: $playbackInfo");

    MediaSourceInfo source = playbackInfo.mediaSources![0];
    bool transcoded = source.transcodingUrl != null;
    int? selectedAudioIndex =
        audioStreamIndex ?? source.defaultAudioStreamIndex;
    int? selectedSubtitleIndex =
        subtitleStreamIndex ?? source.defaultSubtitleStreamIndex;

    String url;
    String fileName;
    if (transcoded) {
      url = "${_api.currentUser!.serverAdress}${source.transcodingUrl}";
      fileName = "media.mkv";
    } else {
      // Fetch the original file as is. All tracks are kept.
      url =
          "${_api.currentUser!.serverAdress}/Videos/$itemId/stream?static=true&mediaSourceId=${source.id}";
      fileName = "media.${_fileExtension(source)}";
    }
    logger.verbose("Downloads: Media URL: $url");

    int? estimatedSize = _estimateSize(source, transcoded, downloadBitrate);
    await _checkAvailableSpace(estimatedSize);

    var itemDirectory = await _getItemDirectory();
    if (await Directory(itemDirectory).exists()) {
      // remove leftovers of an earlier, interrupted attempt
      await Directory(itemDirectory).delete(recursive: true);
    }
    await Directory(itemDirectory).create(recursive: true);

    MediaStream? subtitle = source.mediaStreams!
        .where(
          (s) =>
              s.type == MediaStreamType.subtitle &&
              s.index == selectedSubtitleIndex,
        )
        .firstOrNull;
    String? subtitleFileName;
    if (subtitle != null && _needsSubtitleFile(subtitle, transcoded)) {
      subtitleFileName = await _downloadSubtitle(subtitle);
      logger.verbose("Downloads: Subtitle downloaded: $subtitleFileName");
    }

    Uri transcodingUri = Uri.parse(url);
    String? deviceId = transcodingUri.queryParameters.entries
        .where((e) => e.key.toLowerCase() == "deviceid")
        .firstOrNull
        ?.value;

    BaseItemDto itemDetails = await _api.getItemDetails(itemId);
    var metadata = DownloadMetadata(
      id: itemId,
      name: itemDetails.name!,
      type: itemDetails.type!,
      runTimeTicks: itemDetails.runTimeTicks!,
      seriesName: itemDetails.seriesName ?? "",
      seriesId: itemDetails.seriesId ?? "",
      indexNumber: itemDetails.indexNumber ?? 0,
      parentIndexNumber: itemDetails.parentIndexNumber ?? 0,
      path: null,
      fileName: fileName,
      downloadSize: transcoded ? null : source.size,
      estimatedSize: estimatedSize,
      transcoded: transcoded,
      downloadBitrate: downloadBitrate,
      audioStreamIndex: audioStreamIndex,
      subtitleStreamIndex: subtitleStreamIndex,
      playSessionId: playbackInfo.playSessionId,
      deviceId: deviceId,
    );
    await File("$itemDirectory${Platform.pathSeparator}metadata.json")
        .writeAsString(jsonEncode(metadata.toJson()));

    await _writePlaybackInfoToFile(
      playbackInfo,
      transcoded: transcoded,
      audioStreamIndex: selectedAudioIndex,
      subtitle: subtitle,
      subtitleFileName: subtitleFileName,
    );

    await _downloadImage(itemDirectory);

    // Canceled while preparing: don't enqueue, and remove what was written
    // after the cancellation deleted the folder.
    if (!_isStarting) {
      if (await Directory(itemDirectory).exists()) {
        await Directory(itemDirectory).delete(recursive: true);
      }
      return;
    }

    await _enqueueMediaTask(
      url: url,
      fileName: fileName,
      transcoded: transcoded,
      displayName: _displayName(itemDetails),
    );
  }

  /// Expected size of the media file in bytes, `null` if unknown.
  ///
  /// An original file has an exact size. For a transcode the server encodes
  /// with the target bitrates from the transcoding URL as upper bounds, so
  /// (video + audio bitrate) × duration plus a margin is a safe estimate.
  int? _estimateSize(
    MediaSourceInfo source,
    bool transcoded,
    int downloadBitrate,
  ) {
    if (!transcoded) {
      return source.size;
    }
    var runTimeTicks = source.runTimeTicks;
    if (runTimeTicks == null || runTimeTicks <= 0) {
      return null;
    }
    var parameters = {
      for (var entry
          in Uri.parse(source.transcodingUrl!).queryParameters.entries)
        entry.key.toLowerCase(): entry.value,
    };
    var videoBitrate = int.tryParse(parameters["videobitrate"] ?? "");
    var audioBitrate = int.tryParse(parameters["audiobitrate"] ?? "") ?? 0;
    var bitsPerSecond = videoBitrate != null
        ? videoBitrate + audioBitrate
        : downloadBitrate;
    var seconds = runTimeTicks / 10000000;
    return (bitsPerSecond * seconds / 8 * _transcodeSizeMargin).ceil();
  }

  /// Throws [InsufficientStorageException] if the download of
  /// [estimatedSize] bytes, together with what running downloads still need,
  /// would leave less than [_reservedBytes] free.
  Future<void> _checkAvailableSpace(int? estimatedSize) async {
    if (estimatedSize == null) {
      logger.warning("Downloads: Unknown size, skipping storage check");
      return;
    }
    var documentsDirectory = await getApplicationDocumentsDirectory();
    var freeBytes = await StorageService.getFreeDiskSpace(
      documentsDirectory.path,
    );
    if (freeBytes == null) {
      logger.warning("Downloads: Free space unknown, skipping storage check");
      return;
    }
    var pendingBytes = await _pendingBytesOfOtherDownloads();
    var availableBytes = freeBytes - pendingBytes;
    var requiredBytes = estimatedSize + _reservedBytes;
    logger.verbose(
      "Downloads: Storage check: $estimatedSize bytes needed, "
      "$freeBytes free, $pendingBytes reserved for running downloads",
    );
    if (availableBytes < requiredBytes) {
      throw InsufficientStorageException(
        requiredBytes: requiredBytes,
        availableBytes: availableBytes < 0 ? 0 : availableBytes,
      );
    }
  }

  /// Bytes that the other running downloads still need.
  Future<int> _pendingBytesOfOtherDownloads() async {
    var pending = 0;
    for (var otherId in await getDownloadedItems()) {
      if (otherId == itemId) {
        continue;
      }
      var other = DownloadService._instances[otherId];
      var metadataFile = File(
        "${await getDownloadDirectory()}${Platform.pathSeparator}$otherId${Platform.pathSeparator}metadata.json",
      );
      if (!await metadataFile.exists()) {
        continue;
      }
      DownloadMetadata metadata;
      try {
        metadata = DownloadMetadata.fromJson(
          json.decode(await metadataFile.readAsString()),
        );
      } catch (_) {
        continue;
      }
      if (metadata.isLegacy || metadata.estimatedSize == null) {
        continue;
      }
      var record = await FileDownloader().database.recordForId(
        "media-$otherId",
      );
      var isRunning =
          (other?._isStarting ?? false) ||
          (record != null &&
              const [
                TaskStatus.enqueued,
                TaskStatus.running,
                TaskStatus.waitingToRetry,
                TaskStatus.paused,
              ].contains(record.status));
      if (!isRunning) {
        continue;
      }
      // a transcode reports no progress, count it as a whole
      var progress = (record?.progress ?? 0).clamp(0.0, 1.0);
      pending += (metadata.estimatedSize! * (1 - progress)).ceil();
    }
    return pending;
  }

  /// Localizations of the app's current context, if there is one.
  static AppLocalizations? _localizations() {
    var context = navigatorKey.currentContext;
    return context != null ? AppLocalizations.of(context) : null;
  }

  static String _formatGigabytes(int bytes) =>
      (bytes / (1024 * 1024 * 1024)).toStringAsFixed(1);

  String _displayName(BaseItemDto item) {
    if (item.type == BaseItemKind.episode) {
      return "${item.seriesName} S${(item.parentIndexNumber ?? 0).toString().padLeft(2, '0')}E${(item.indexNumber ?? 0).toString().padLeft(2, '0')} · ${item.name}";
    }
    return item.name ?? "";
  }

  String _fileExtension(MediaSourceInfo source) {
    var path = source.path;
    if (path != null && path.contains(".")) {
      var extension = path.split(".").last;
      if (extension.isNotEmpty &&
          extension.length <= 5 &&
          !extension.contains(RegExp(r"[/\\]"))) {
        return extension;
      }
    }
    // the container can be a list like "mov,mp4,m4a,3gp,3g2,mj2"
    return (source.container ?? "mkv").split(",").first;
  }

  Future<void> _enqueueMediaTask({
    required String url,
    required String fileName,
    required bool transcoded,
    required String displayName,
  }) async {
    if (Platform.isAndroid) {
      // Needed for the foreground service / UIDT notification (Android 13+).
      var status = await FileDownloader().permissions.status(
        PermissionType.notifications,
      );
      if (status != PermissionStatus.granted) {
        await FileDownloader().permissions.request(
          PermissionType.notifications,
        );
      }
    }

    var l10n = _localizations();

    var task = DownloadTask(
      taskId: _taskId,
      url: url,
      headers: _api.headers,
      baseDirectory: BaseDirectory.applicationDocuments,
      directory: "$_downloadsSubdirectory/$itemId",
      filename: fileName,
      group: downloadGroup,
      displayName: displayName,
      updates: Updates.statusAndProgress,
      // An original file can continue where it stopped (Range request).
      // A transcode can't, a retry restarts it.
      allowPause: !transcoded,
      retries: transcoded ? 2 : 5,
      // priority 0 + notification: user-initiated data transfer on
      // Android 14+, no background time limit.
      priority: 0,
      notificationConfig: TaskNotificationConfig(
        running: TaskNotification(
          "{displayName}",
          l10n?.downloadInProgress ?? "Downloading…",
        ),
        complete: TaskNotification(
          "{displayName}",
          l10n?.downloaded ?? "Downloaded",
        ),
        error: TaskNotification(
          "{displayName}",
          l10n?.downloadFailed ?? "Download failed",
        ),
        progressBar: true,
      ),
    );

    var enqueued = await FileDownloader().enqueue(task);
    if (!enqueued) {
      throw Exception("Could not enqueue download task for item $itemId");
    }
    logger.verbose("Downloads: Enqueued task ${task.taskId} ($fileName)");
  }

  /// Whether [subtitle] has to be stored as a separate file. Subtitles that
  /// are inside the downloaded media file don't.
  bool _needsSubtitleFile(MediaStream subtitle, bool transcoded) {
    if (subtitle.deliveryMethod != SubtitleDeliveryMethod.external_ ||
        subtitle.deliveryUrl == null) {
      return false;
    }
    // An original file already contains its internal subtitles.
    return transcoded || subtitle.isExternal == true;
  }

  /// Downloads [subtitle] into the item folder and returns its file name.
  Future<String> _downloadSubtitle(MediaStream subtitle) async {
    var externalSubtitle = await _api.getExternalSubtitle(
      deliveryUrl: subtitle.deliveryUrl!,
    );
    String fileName = subtitle.deliveryUrl!.split("?")[0].split("/").last;
    await File("${await _getItemDirectory()}${Platform.pathSeparator}$fileName")
        .writeAsBytes(externalSubtitle);
    return fileName;
  }

  Future<void> _downloadImage(String itemDirectory) async {
    var imagePath = "$itemDirectory${Platform.pathSeparator}image.jpg";
    try {
      await _dio!.download(
        _api.getImageUrl(itemId, ImageType.backdrop),
        imagePath,
      );
    } on DioException catch (e) {
      if (e.response?.statusCode != 404) {
        logger.warning("Downloads: Could not download backdrop: $e");
        return;
      }
      try {
        await _dio!.download(
          _api.getImageUrl(itemId, ImageType.primary),
          imagePath,
        );
      } on DioException catch (e) {
        logger.warning("Downloads: Could not download primary image: $e");
      }
    }
  }

  /// Stores the playback info the offline player works with. It only lists
  /// the tracks that are actually in the downloaded files, and its defaults
  /// point to the selected tracks.
  Future<void> _writePlaybackInfoToFile(
    PlaybackInfoResponse playbackInfo, {
    required bool transcoded,
    required int? audioStreamIndex,
    required MediaStream? subtitle,
    required String? subtitleFileName,
  }) async {
    MediaSourceInfo source = playbackInfo.mediaSources![0];
    List<MediaStream> streamsToKeep = [];

    for (var stream in source.mediaStreams!) {
      switch (stream.type) {
        case MediaStreamType.video:
          streamsToKeep.add(stream);
        case MediaStreamType.audio:
          // a transcode only contains the selected audio track
          if (!transcoded || stream.index == audioStreamIndex) {
            streamsToKeep.add(stream);
          }
        case MediaStreamType.subtitle:
          if (stream.isExternal == true) {
            // only the selected external subtitle was downloaded (below)
            continue;
          }
          if (!transcoded) {
            // an original file contains all of its internal subtitles
            streamsToKeep.add(stream);
          } else if (stream.index == subtitle?.index &&
              stream.deliveryMethod == SubtitleDeliveryMethod.embed) {
            // a transcode only contains the selected subtitle, if embedded
            streamsToKeep.add(stream);
          }
        default:
          break;
      }
    }

    // A transcode with a single audio track and no audioStreamIndex: use it.
    var keptAudio = streamsToKeep
        .where((s) => s.type == MediaStreamType.audio)
        .toList();
    int? defaultAudio = keptAudio.any((s) => s.index == audioStreamIndex)
        ? audioStreamIndex
        : keptAudio.firstOrNull?.index;

    int defaultSubtitle = -1;
    if (subtitle != null && subtitleFileName != null) {
      streamsToKeep.add(
        subtitle.rebuild(
          (b) => b
            ..deliveryMethod = SubtitleDeliveryMethod.external_
            ..isExternal = true
            // relative to the item folder, resolved in getPlaybackInfoFromFile
            ..deliveryUrl = subtitleFileName,
        ),
      );
      defaultSubtitle = subtitle.index!;
    } else if (subtitle != null &&
        streamsToKeep.any(
          (s) =>
              s.type == MediaStreamType.subtitle && s.index == subtitle.index,
        )) {
      defaultSubtitle = subtitle.index!;
    }

    PlaybackInfoResponse updatedInfo = playbackInfo.rebuild((b) {
      b.mediaSources[0] = b.mediaSources[0].rebuild((ms) {
        ms.mediaStreams.replace(streamsToKeep);
        ms.defaultAudioStreamIndex = defaultAudio;
        ms.defaultSubtitleStreamIndex = defaultSubtitle;
      });
    });

    await File(
      "${await _getItemDirectory()}${Platform.pathSeparator}playback_info.json",
    ).writeAsString(PlaybackInfoResponseSerializer.toJson(updatedInfo));
  }

  Future<PlaybackInfoResponse> getPlaybackInfoFromFile() async {
    var playbackInfo = PlaybackInfoResponseSerializer.fromJson(
      await File(
        "${await _getItemDirectory()}${Platform.pathSeparator}playback_info.json",
      ).readAsString(),
    );

    // resolve stored subtitle file references to the current item folder
    var streams = <MediaStream>[];
    for (var stream in playbackInfo.mediaSources![0].mediaStreams!) {
      if (stream.type == MediaStreamType.subtitle &&
          stream.deliveryMethod == SubtitleDeliveryMethod.external_ &&
          stream.deliveryUrl != null) {
        var path = await _resolveInItemDirectory(stream.deliveryUrl!);
        streams.add(stream.rebuild((b) => b..deliveryUrl = path));
      } else {
        streams.add(stream);
      }
    }
    return playbackInfo.rebuild((b) {
      b.mediaSources[0] = b.mediaSources[0].rebuild(
        (ms) => ms.mediaStreams.replace(streams),
      );
    });
  }

  Future<String> getMetadataImagePath() async {
    return "${await _getItemDirectory()}${Platform.pathSeparator}image.jpg";
  }

  /// Reads the item's metadata. [DownloadMetadata.path] is the absolute path
  /// of the media file in the current item folder.
  Future<DownloadMetadata> getMetadata() async {
    var metadata = await _readMetadata();
    if (metadata == null) {
      throw Exception("Metadata file not found");
    }
    var reference = metadata.fileName ?? metadata.path;
    if (reference == null) {
      return metadata;
    }
    return metadata.copyWith(path: await _resolveInItemDirectory(reference));
  }

  Future<DownloadMetadata?> _readMetadata() async {
    var file = File(
      "${await _getItemDirectory()}${Platform.pathSeparator}metadata.json",
    );
    if (!await file.exists()) {
      return null;
    }
    return DownloadMetadata.fromJson(json.decode(await file.readAsString()));
  }

  /// Continues an interrupted download.
  ///
  /// A paused original-file download continues where it stopped. Everything
  /// else is started again with the options it was started with; for a
  /// transcode this means from the beginning.
  Future<void> resumeDownload() async {
    var metadata = await _readMetadata();
    if (metadata == null || metadata.isLegacy) {
      // Downloads of the old implementation can't be continued.
      logger.warning("Downloads: Can't resume download of item $itemId");
      await removeDownload();
      rootScaffoldMessengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(navigatorKey.currentContext!)!
                .couldNotResumeDownload,
          ),
        ),
      );
      return;
    }

    var record = await FileDownloader().database.recordForId(_taskId);
    if (record != null && record.status == TaskStatus.paused) {
      isDownloading = true;
      if (await FileDownloader().resume(record.task as DownloadTask)) {
        return;
      }
    }

    await FileDownloader().cancelTaskWithId(_taskId);
    await FileDownloader().database.deleteRecordWithId(_taskId);
    downloadItem(
      audioStreamIndex: metadata.audioStreamIndex,
      subtitleStreamIndex: metadata.subtitleStreamIndex,
      downloadBitrate: metadata.downloadBitrate!,
    );
  }

  /// Removes the downloaded files and any task of this item.
  Future<void> removeDownload() async {
    _isStarting = false;
    if (_isDownloaderSupported) {
      await FileDownloader().cancelTaskWithId(_taskId);
      await FileDownloader().database.deleteRecordWithId(_taskId);
    }
    var itemDirectory = await _getItemDirectory();
    if (await Directory(itemDirectory).exists()) {
      await Directory(itemDirectory).delete(recursive: true);
    }
  }

  Stream<int?> downloadProgress(int interval) async* {
    while (true) {
      yield await calculateProgress();
      await Future.delayed(Duration(seconds: interval));
    }
  }

  /// Returns `null` if the item isn't downloaded, 100 if the download is
  /// complete and 0-99 otherwise. Transcodes have no known size and report 0
  /// until they are complete. Also updates [isDownloading].
  Future<int?> calculateProgress() async {
    var metadata = await _readMetadata();
    if (metadata == null) {
      if (!_isStarting) {
        isDownloading = false;
      }
      return _isStarting ? 0 : null;
    }
    if (metadata.isLegacy) {
      isDownloading = false;
      return _calculateLegacyProgress(metadata);
    }

    var mediaFile = File(await _resolveInItemDirectory(metadata.fileName!));
    var record = _isDownloaderSupported
        ? await FileDownloader().database.recordForId(_taskId)
        : null;

    if (record == null) {
      if (_isStarting) {
        isDownloading = true;
        return 0;
      }
      isDownloading = false;
      // The downloader moves the file into place when it's complete.
      return await mediaFile.exists() ? 100 : 0;
    }

    switch (record.status) {
      case TaskStatus.complete:
        isDownloading = false;
        return await mediaFile.exists() ? 100 : 0;
      case TaskStatus.enqueued:
      case TaskStatus.running:
      case TaskStatus.waitingToRetry:
        isDownloading = true;
        return _percentage(record.progress);
      case TaskStatus.paused:
      case TaskStatus.failed:
      case TaskStatus.canceled:
      case TaskStatus.notFound:
        isDownloading = _isStarting;
        return _percentage(record.progress);
    }
  }

  int _percentage(double progress) {
    if (progress <= 0) {
      return 0;
    }
    return (progress * 100).floor().clamp(0, 99);
  }

  /// Progress of a download made by the old implementation. These can't run
  /// anymore, so they're either complete or interrupted.
  Future<int> _calculateLegacyProgress(DownloadMetadata metadata) async {
    var itemDirectory = await _getItemDirectory();
    var mainM3U = File("$itemDirectory${Platform.pathSeparator}main.m3u8");
    if (await mainM3U.exists()) {
      var lines = (await mainM3U.readAsString()).split("\n");
      // downloaded segments were rewritten to plain file names
      var segments = lines
          .where((line) => line.isNotEmpty && !line.startsWith("#"))
          .toList();
      if (segments.isEmpty) {
        return 0;
      }
      var downloaded = 0;
      for (var segment in segments) {
        if (!segment.contains("/") &&
            await File("$itemDirectory${Platform.pathSeparator}$segment")
                .exists()) {
          downloaded++;
        }
      }
      return downloaded == segments.length
          ? 100
          : (downloaded / segments.length * 100).floor().clamp(0, 99);
    }

    if (metadata.path == null) {
      return 0;
    }
    var mediaFile = File(await _resolveInItemDirectory(metadata.path!));
    if (!await mediaFile.exists()) {
      return 0;
    }
    if (metadata.downloadSize == null) {
      return 100;
    }
    var size = await mediaFile.length();
    return size >= metadata.downloadSize!
        ? 100
        : (size / metadata.downloadSize! * 100).floor().clamp(0, 99);
  }

  Future<void> cancelDownload() async {
    isDownloading = false;
    var metadata = await _readMetadata();
    await removeDownload();

    // Closing the connection ends a progressive transcode on the server, but
    // stop it explicitly in case the request is still pending.
    if (metadata != null &&
        metadata.transcoded &&
        metadata.deviceId != null &&
        metadata.playSessionId != null) {
      try {
        await _api.stopActiveEncoding(
          deviceId: metadata.deviceId!,
          playSessionId: metadata.playSessionId!,
        );
      } catch (e) {
        logger.warning("Downloads: Could not stop transcoding job: $e");
      }
    }
  }

  static bool get _isDownloaderSupported =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS ||
      Platform.isWindows ||
      Platform.isLinux;

  static Future<void> cancelAndDeleteAllDownloads() async {
    for (DownloadService instance in _instances.values) {
      if (instance.isDownloading) {
        await instance.cancelDownload();
      }
    }
    if (_isDownloaderSupported) {
      await FileDownloader().reset(group: downloadGroup);
      await FileDownloader().database.deleteAllRecords(group: downloadGroup);
    }
    // delete all downloads
    var downloadDir = await getDownloadDirectory();
    if (await Directory(downloadDir).exists()) {
      await Directory(downloadDir).delete(recursive: true);
    }
    // show snackbar
    rootScaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(
          AppLocalizations.of(navigatorKey.currentContext!)!
              .allDownloadsRemoved,
        ),
      ),
    );
  }
}
