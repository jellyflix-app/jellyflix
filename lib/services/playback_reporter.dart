import 'dart:async';

import 'package:jellyflix/services/api_service.dart';
import 'package:jellyflix/services/jfx_logger.dart';
import 'package:media_kit/media_kit.dart' show PlayerState;
import 'package:tentacle/tentacle.dart' show PlaybackInfoResponse;

/// Tells the server what the player is actually doing.
///
/// Follows the player instead of the app lifecycle: going to the background
/// pauses playback on mobile, but not on desktop or web.
class PlaybackReporter {
  PlaybackReporter({
    required this.apiService,
    required this.logger,
    required this.playing,
    required this.playerState,
    required this.playbackInfo,
    required this.audioStreamIndex,
    required this.subtitleStreamIndex,
  });

  final ApiService apiService;
  final JfxLogger logger;
  final Stream<bool> playing;
  final PlayerState Function() playerState;
  final PlaybackInfoResponse Function() playbackInfo;
  final int? Function() audioStreamIndex;
  final int? Function() subtitleStreamIndex;

  Timer? _timer;
  StreamSubscription<bool>? _playingSubscription;
  Future<void>? _stopped;

  /// Reports are sent one after another, so that an older one can't overwrite
  /// a newer one on the server.
  Future<void> _queue = Future.value();
  int _pending = 0;

  /// Last known position, null until playback was reported as started.
  int? _positionTicks;

  void start(int startTimeTicks) {
    // The player may have been closed while the stream was still opening.
    if (_stopped != null) return;
    _positionTicks = startTimeTicks;
    final isPaused = !playerState().playing;
    _send(
      () => apiService.reportStartPlayback(startTimeTicks, isPaused: isPaused),
    );
    // Report changes immediately: in the background the app may be suspended
    // before the timer fires again.
    _playingSubscription = playing.listen((_) => _reportProgress());
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_pending == 0) _reportProgress();
    });
  }

  /// Ends the session on the server. Only the first call has an effect.
  Future<void> stop() => _stopped ??= _stop();

  Future<void> _stop() {
    _timer?.cancel();
    _playingSubscription?.cancel();
    // Read now, disposing the player resets its position.
    _updatePosition(playerState());
    final position = _positionTicks;
    if (position == null) return Future.value();
    final info = playbackInfo();
    return _send(
      () => apiService.reportStopPlayback(
        position,
        itemId: info.mediaSources?.first.id,
        playSessionId: info.playSessionId,
      ),
    );
  }

  void _reportProgress() {
    final state = playerState();
    if (!_updatePosition(state)) return;
    final position = _positionTicks!;
    final audio = audioStreamIndex();
    final subtitle = subtitleStreamIndex();
    _send(
      () => apiService.reportPlaybackProgress(
        position,
        isPaused: !state.playing,
        audioStreamIndex: audio,
        subtitleStreamIndex: subtitle,
      ),
    );
  }

  Future<void> _send(Future<void> Function() report) {
    _pending++;
    return _queue = _queue.then((_) async {
      try {
        await report();
      } catch (e) {
        logger.warning("Player: Couldn't report playback state: $e");
      } finally {
        _pending--;
      }
    });
  }

  /// Returns false while nothing is loaded, i.e. while a stream is (re)opened.
  /// The player is at zero then, reporting that would lose the resume position.
  bool _updatePosition(PlayerState state) {
    if (state.duration == Duration.zero && state.position == Duration.zero) {
      return false;
    }
    if (_positionTicks != null) {
      _positionTicks = state.position.inMilliseconds * 10000;
    }
    return true;
  }
}
