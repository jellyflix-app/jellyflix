import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyflix/services/api_service.dart';
import 'package:jellyflix/services/jfx_logger.dart';
import 'package:jellyflix/services/playback_reporter.dart';
import 'package:media_kit/media_kit.dart' show PlayerState;
import 'package:tentacle/tentacle.dart'
    show MediaSourceInfo, PlaybackInfoResponse;

class _FakeApi implements ApiService {
  final reports = <String>[];

  /// Set to keep reports waiting for the server.
  Completer<void>? gate;
  bool offline = false;

  Future<void> _record(String report) async {
    await gate?.future;
    if (offline) throw Exception('offline');
    reports.add(report);
  }

  String _state(bool isPaused) => isPaused ? 'paused' : 'playing';

  @override
  Future<void> reportStartPlayback(
    int positionTicks, {
    bool isPaused = false,
  }) => _record('start ${_state(isPaused)} ${positionTicks ~/ 10000000}');

  @override
  Future<void> reportPlaybackProgress(
    int positionTicks, {
    required bool isPaused,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  }) => _record('${_state(isPaused)} ${positionTicks ~/ 10000000}');

  @override
  Future<void> reportStopPlayback(
    int positionTicks, {
    String? itemId,
    String? playSessionId,
  }) => _record('stop ${positionTicks ~/ 10000000} $itemId $playSessionId');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _QuietLogger extends JfxLogger {
  @override
  void warning(String message) {}
}

void main() {
  late _FakeApi api;
  late StreamController<bool> playing;
  late PlayerState state;
  late PlaybackReporter reporter;

  void create() {
    api = _FakeApi();
    playing = StreamController<bool>.broadcast();
    state = const PlayerState(
      playing: true,
      position: Duration(seconds: 10),
      duration: Duration(minutes: 90),
    );
    reporter = PlaybackReporter(
      apiService: api,
      logger: _QuietLogger(),
      playing: playing.stream,
      playerState: () => state,
      playbackInfo: () => PlaybackInfoResponse(
        (b) => b
          ..playSessionId = 'session'
          ..mediaSources.add(MediaSourceInfo((b) => b..id = 'item')),
      ),
      audioStreamIndex: () => 1,
      subtitleStreamIndex: () => -1,
    );
  }

  /// Creates everything inside the test, i.e. in its fake async zone.
  void testReporter(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) {
        create();
        return body(tester);
      }, timeout: const Timeout(Duration(seconds: 20)));

  void setPlaying(bool value) {
    state = state.copyWith(playing: value);
    playing.add(value);
  }

  testReporter('pausing and resuming are reported right away', (tester) async {
    reporter.start(100000000);
    await tester.pump();
    setPlaying(false);
    await tester.pump();
    setPlaying(true);
    await tester.pump();
    expect(api.reports, ['start playing 10', 'paused 10', 'playing 10']);
    await reporter.stop();
  });

  testReporter('the regular report keeps the actual state', (tester) async {
    reporter.start(100000000);
    await tester.pump(const Duration(seconds: 5));
    setPlaying(false);
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(api.reports, [
      'start playing 10',
      'playing 10',
      'paused 10',
      'paused 10',
    ]);
    await reporter.stop();
  });

  testReporter('going to the background alone does not report a pause', (
    tester,
  ) async {
    reporter.start(100000000);
    for (final lifecycle in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(lifecycle);
    }
    await tester.pump(const Duration(seconds: 5));
    expect(api.reports, ['start playing 10', 'playing 10']);
    await reporter.stop();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testReporter('a player paused while opening starts as paused', (
    tester,
  ) async {
    state = state.copyWith(playing: false);
    reporter.start(100000000);
    await tester.pump();
    expect(api.reports, ['start paused 10']);
    await reporter.stop();
  });

  testReporter('stopping is reported once and ends all reports', (
    tester,
  ) async {
    reporter.start(100000000);
    final stopped = reporter.stop();
    // Disposing the player resets its state.
    state = const PlayerState();
    await stopped;
    await reporter.stop();
    setPlaying(false);
    await tester.pump(const Duration(seconds: 20));
    expect(api.reports, ['start playing 10', 'stop 10 item session']);
  });

  testReporter('a player closed while opening is not reported', (tester) async {
    await reporter.stop();
    reporter.start(100000000);
    await tester.pump(const Duration(seconds: 20));
    expect(api.reports, isEmpty);
  });

  testReporter('reopening the stream does not reset the position', (
    tester,
  ) async {
    reporter.start(100000000);
    await tester.pump();
    state = const PlayerState();
    setPlaying(false);
    await tester.pump(const Duration(seconds: 5));
    expect(api.reports, ['start playing 10']);
    await reporter.stop();
    expect(api.reports.last, 'stop 10 item session');
  });

  testReporter(
    'a slow server gets the reports in order and without a backlog',
    (tester) async {
      api.gate = Completer();
      reporter.start(100000000);
      await tester.pump(const Duration(seconds: 20));
      setPlaying(false);
      await tester.pump();
      final stopped = reporter.stop();
      api.gate!.complete();
      await stopped;
      expect(api.reports, [
        'start playing 10',
        'paused 10',
        'stop 10 item session',
      ]);
    },
  );

  testReporter('a failed report does not prevent later ones', (tester) async {
    api.offline = true;
    reporter.start(100000000);
    await tester.pump();
    api.offline = false;
    setPlaying(false);
    await tester.pump();
    expect(api.reports, ['paused 10']);
    await reporter.stop();
  });
}
