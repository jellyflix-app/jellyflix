import 'package:tentacle/tentacle.dart';

class DownloadMetadata {
  final String id;
  String name;
  final BaseItemKind type;
  final int runTimeTicks;
  final String? seriesName;
  final String? seriesId;
  final int? indexNumber;
  final int? parentIndexNumber;

  /// Absolute path of the playable media file.
  ///
  /// Downloads created by the current download engine store [fileName]
  /// instead and the path is resolved against the item's download folder when
  /// the metadata is read, so it survives app container moves on iOS.
  /// Legacy downloads stored an absolute path here.
  final String? path;
  final int? downloadSize;

  /// Expected size of the media file in bytes: exact for an original file,
  /// estimated from the target bitrates for a transcode. Used to reserve
  /// space for running downloads when another one is started.
  final int? estimatedSize;

  /// Name of the media file inside the item's download folder.
  /// `null` for downloads created before the background_downloader migration.
  final String? fileName;

  /// Whether the media file is a server-side transcode (no Content-Length,
  /// cannot be resumed with a Range request).
  final bool transcoded;

  /// The options the download was started with, used to restart it.
  final int? downloadBitrate;
  final int? audioStreamIndex;
  final int? subtitleStreamIndex;

  /// Identifies the server-side transcoding job so it can be stopped when the
  /// download is canceled.
  final String? playSessionId;
  final String? deviceId;

  DownloadMetadata({
    required this.id,
    required this.name,
    required this.type,
    required this.runTimeTicks,
    required this.seriesName,
    required this.seriesId,
    required this.indexNumber,
    required this.parentIndexNumber,
    required this.path,
    this.downloadSize,
    this.estimatedSize,
    this.fileName,
    this.transcoded = false,
    this.downloadBitrate,
    this.audioStreamIndex,
    this.subtitleStreamIndex,
    this.playSessionId,
    this.deviceId,
  });

  /// Whether this download was created by the legacy (flutter_downloader /
  /// HLS segment) implementation.
  bool get isLegacy => fileName == null;

  DownloadMetadata copyWith({String? path}) {
    return DownloadMetadata(
      id: id,
      name: name,
      type: type,
      runTimeTicks: runTimeTicks,
      seriesName: seriesName,
      seriesId: seriesId,
      indexNumber: indexNumber,
      parentIndexNumber: parentIndexNumber,
      path: path ?? this.path,
      downloadSize: downloadSize,
      estimatedSize: estimatedSize,
      fileName: fileName,
      transcoded: transcoded,
      downloadBitrate: downloadBitrate,
      audioStreamIndex: audioStreamIndex,
      subtitleStreamIndex: subtitleStreamIndex,
      playSessionId: playSessionId,
      deviceId: deviceId,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      "Id": id,
      "Name": name,
      "Type": type.name,
      "RunTimeTicks": runTimeTicks,
      "SeriesName": seriesName,
      "SeriesId": seriesId,
      "IndexNumber": indexNumber,
      "ParentIndexNumber": parentIndexNumber,
      "Path": path,
      "DownloadSize": downloadSize,
      "EstimatedSize": estimatedSize,
      "FileName": fileName,
      "Transcoded": transcoded,
      "DownloadBitrate": downloadBitrate,
      "AudioStreamIndex": audioStreamIndex,
      "SubtitleStreamIndex": subtitleStreamIndex,
      "PlaySessionId": playSessionId,
      "DeviceId": deviceId,
    };
  }

  static DownloadMetadata fromJson(Map<String, dynamic> json) {
    return DownloadMetadata(
      id: json["Id"],
      name: json["Name"],
      type: BaseItemKind.values.firstWhere((p0) => p0.name == json["Type"]),
      runTimeTicks: json["RunTimeTicks"],
      seriesName: json["SeriesName"],
      seriesId: json["SeriesId"],
      indexNumber: json["IndexNumber"],
      parentIndexNumber: json["ParentIndexNumber"],
      path: json["Path"],
      downloadSize: json["DownloadSize"],
      estimatedSize: json["EstimatedSize"],
      fileName: json["FileName"],
      transcoded: json["Transcoded"] ?? false,
      downloadBitrate: json["DownloadBitrate"],
      audioStreamIndex: json["AudioStreamIndex"],
      subtitleStreamIndex: json["SubtitleStreamIndex"],
      playSessionId: json["PlaySessionId"],
      deviceId: json["DeviceId"],
    );
  }
}
