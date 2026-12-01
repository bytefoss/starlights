import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/router.dart';
import 'data/star.dart';

/// For performance checks: built with `--dart-define=FRAME_TIMINGS=true` the app logs
/// once a second how long its frames took to build and to draw. Off in normal builds.
const _isLoggingFrameTimings = bool.fromEnvironment('FRAME_TIMINGS');

void _logFrameTimings() {
  final frames = <FrameTiming>[];
  var lastLog = DateTime.now();
  SchedulerBinding.instance.addTimingsCallback((timings) {
    frames.addAll(timings);
    if (DateTime.now().difference(lastLog).inMilliseconds < 1000 || frames.isEmpty) return;
    double findLongest(Duration Function(FrameTiming) pick) =>
        frames.map((frame) => pick(frame).inMicroseconds / 1000).reduce(math.max);
    double findAverage(Duration Function(FrameTiming) pick) =>
        frames.map((frame) => pick(frame).inMicroseconds / 1000).reduce((total, milliseconds) => total + milliseconds) / frames.length;
    final slowFrames = frames.where((frame) => frame.totalSpan.inMicroseconds > 16667).length;
    debugPrint(
      'FRAMES count=${frames.length} slow=$slowFrames '
      'build_avg=${findAverage((frame) => frame.buildDuration).toStringAsFixed(1)} build_max=${findLongest((frame) => frame.buildDuration).toStringAsFixed(1)} '
      'raster_avg=${findAverage((frame) => frame.rasterDuration).toStringAsFixed(1)} raster_max=${findLongest((frame) => frame.rasterDuration).toStringAsFixed(1)} '
      'total_max=${findLongest((frame) => frame.totalSpan).toStringAsFixed(1)}',
    );
    frames.clear();
    lastLog = DateTime.now();
  });
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (_isLoggingFrameTimings) _logFrameTimings();
  final preferences = await SharedPreferences.getInstance();
  runApp(
    ProviderScope(
      overrides: [
        initialHostProvider.overrideWithValue(
          preferences.getString(starHostPref) ?? defaultStarHost,
        ),
        initialSavedStarsProvider.overrideWithValue(readSavedStars(preferences.getString(savedStarsPref))),
        initialLocationProvider.overrideWithValue(
          preferences.getBool(onboardedPref) == true ? AppRoutes.style : AppRoutes.welcome,
        ),
      ],
      child: const StarApp(),
    ),
  );
}
