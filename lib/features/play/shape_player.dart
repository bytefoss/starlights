import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fftea/fftea.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:record/record.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/colors.dart';
import '../../core/star_geometry.dart';
import '../../data/star.dart';

/// Android only lets an app keep working with the screen off while it shows a
/// notification from a "foreground service". The service does no work of its own:
/// it keeps this app alive, and the app's own timer keeps sending the frames.
@pragma('vm:entry-point')
void startShapeService() => FlutterForegroundTask.setTaskHandler(_IdleTaskHandler());

class _IdleTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

// read, not watch: watching would make a new player every time the star reports a
// change, leaving the screen holding a dead one whose chips no longer follow it
final shapePlayerProvider = ChangeNotifierProvider(
  (ref) => ShapePlayer(ref.read(starProvider)),
);

/// What the music animations read: volume and five frequency bands (bass to
/// treble), each 0 to 1, and the seconds since the last beat.
class SoundLevels {
  double volume = 0;
  final bands = List<double>.filled(5, 0);
  double beatAge = 9;
  int beatCount = 0;
}

/// Which way is "down" on the star as the phone is held (x right, y down), how
/// strongly it is tilted (0 flat on a table, 1 upright), and the marble that rolls
/// towards the low side.
class TiltState {
  double downX = 0;
  double downY = 1;
  double strength = 1;
  double marbleAngle = 0.5;
  double marbleSpeed = 0;

  /// Where the sand has settled: it follows "down", but slowly, the way sand pours.
  double sandX = 0;
  double sandY = 1;
}

/// What an animation is coloured with: one colour, the rainbow, or one of the star's palettes.
enum ShapeColors { single, rainbow, palette }

/// How one animation is drawn. Every animation keeps its own, remembered on this phone.
class ShapeSettings {
  ShapeColors colors = ShapeColors.rainbow;

  /// The colour for [ShapeColors.single].
  String hex = 'ffaa00';

  /// The palette for [ShapeColors.palette]: its number on the star and its colours
  /// in order, read from the star when it was picked.
  int? paletteId;
  List<Color> paletteColors = const [];
  double speed = 1;

  Map<String, dynamic> toJson() => {
    'colors': colors.name,
    'hex': hex,
    'paletteId': paletteId,
    'paletteColors': [for (final color in paletteColors) formatHexColor(color)],
    'speed': speed,
  };

  static ShapeSettings readJson(Map<String, dynamic> saved) => ShapeSettings()
    ..colors = ShapeColors.values.asNameMap()[saved['colors']] ?? ShapeColors.rainbow
    ..hex = '${saved['hex'] ?? 'ffaa00'}'
    ..paletteId = (saved['paletteId'] as num?)?.toInt()
    ..paletteColors = [for (final hex in saved['paletteColors'] as List? ?? const []) readHexColor('$hex')]
    ..speed = (saved['speed'] as num?)?.toDouble() ?? 1;
}

/// What each animation does, in a line, for the list.
const shapeDescriptions = {
  'Rise': 'Fills from the bottom, then drains',
  'Sweep': 'A clock hand with a fading trail',
  'Ripple': 'Rings spreading out from the middle',
  'Wave': 'Bands of light crossing side to side',
  'Spin': 'One point lit at a time, going round',
  'Rain': 'Drops falling down the star',
  'Beat': 'Every beat throws a ring out to the tips',
  'Points': 'Each point follows one band of the music',
  'Level': 'A volume meter up the star',
  'Spectrum': 'Bass at the bottom, treble at the top',
  'Sparkle': 'Every beat lights a new scatter of LEDs',
  'Liquid': 'Light flows to the low side as you tilt',
  'Marble': 'A bright spot rolls round to the low side',
  'Sand': 'Fills the low third and pours when tilted',
  'Bubble': 'A spirit level: floats to the high side',
};

/// An animation: given an LED's place on the star and the time in seconds, answers
/// (brightness 0 to 1, a 0 to 1 value that picks the colour along the rainbow or palette).
typedef ShapeFunction = (double, double) Function(LedPlace place, double time, SoundLevels heard, TiltState lean);

final Map<String, ShapeFunction> plainShapes = {
  'Rise': (place, time, heard, lean) {
    final level = (1 - (time * 0.25 % 2 - 1).abs()) * 1.2 - 0.1; // fills from the bottom, then drains
    return ((level - place.height) * 8 + 0.5, place.height);
  },
  'Sweep': (place, time, heard, lean) {
    final behindHand = (time * 0.35 - place.angle) % 1; // a clock hand with a fading trail
    return (behindHand < 0.4 ? math.pow(1 - behindHand * 2.5, 2).toDouble() : 0, place.angle);
  },
  'Ripple': (place, time, heard, lean) => (
    math.pow(0.5 + 0.5 * math.sin(2 * math.pi * (place.radius * 2.2 - time * 0.7)), 2).toDouble(),
    place.radius,
  ),
  'Wave': (place, time, heard, lean) => (
    math.pow(0.5 + 0.5 * math.sin(2 * math.pi * (place.across * 1.3 - time * 0.45)), 2).toDouble(),
    place.across,
  ),
  'Spin': (place, time, heard, lean) {
    final points = place.pointCount;
    final pointsAway = (((place.angle * points - time * 1.2) % points + points / 2) % points - points / 2).abs(); // 0 at the lit point
    return (math.max(0.04, 1.2 - pointsAway), place.point / points);
  },
  'Rain': (place, time, heard, lean) {
    final column = (place.across * 9).round();
    final columnOffset = (math.sin(column * 12.9898) * 43758.5453).abs() % 1; // each column falls out of step
    final aboveDrop = (time * 0.35 + place.height * 0.9 + columnOffset) % 1;
    return (1 - aboveDrop * 4, columnOffset);
  },
};

final Map<String, ShapeFunction> musicShapes = {
  'Beat': (place, time, heard, lean) {
    final ringWay = heard.beatAge * 2.7; // each beat throws a ring out from the inner corners to the tips
    final ring = math.max(0.0, 1 - (place.wayToTip - ringWay).abs() * 3.3) * math.max(0.0, 1 - heard.beatAge * 1.5);
    return (math.max(ring, heard.volume * 0.35), heard.beatCount * 0.13 % 1);
  },
  'Points': (place, time, heard, lean) {
    // one band per point, lit from the centre out; past five points the bands repeat
    return ((heard.bands[place.point % 5] * 1.1 - place.wayToTip) * 6 + 0.5, place.point / place.pointCount);
  },
  // a meter up the star
  'Level': (place, time, heard, lean) => ((heard.volume * 1.15 - place.height) * 8 + 0.5, place.height),
  // the five bands stacked up the star: bass at the bottom, treble at the top
  'Spectrum': (place, time, heard, lean) {
    final bandPlace = place.height * 4;
    final lowerBand = bandPlace.floor().clamp(0, 3);
    final level = heard.bands[lowerBand] + (heard.bands[lowerBand + 1] - heard.bands[lowerBand]) * (bandPlace - lowerBand);
    return (level * 1.2 - 0.1, place.height);
  },
  // every beat lights a different scatter of LEDs, which then fade
  'Sparkle': (place, time, heard, lean) {
    final pick = (math.sin(place.x * 127.1 + place.y * 311.7 + heard.beatCount * 74.7) * 43758.5453).abs() % 1;
    final flash = pick < 0.35 ? math.max(0.0, 1 - heard.beatAge * 2.2) : 0.0;
    return (math.max(flash, heard.volume * 0.12), pick);
  },
};

final Map<String, ShapeFunction> tiltShapes = {
  'Liquid': (place, time, heard, lean) {
    final pull = math.max(math.sqrt(lean.downX * lean.downX + lean.downY * lean.downY), 0.05);
    final depth = (place.x * lean.downX + place.y * lean.downY) / pull; // how far downhill this LED sits, -1 to 1
    // lying flat, the light spreads evenly
    return (depth * 4 * math.min(1, lean.strength * 2.5) + 0.5, depth * 0.5 + 0.5);
  },
  'Marble': (place, time, heard, lean) {
    final awayFromMarble = ((place.angle - lean.marbleAngle + 1.5) % 1 - 0.5).abs();
    return (math.max(0.03, 1 - awayFromMarble * 9), lean.marbleAngle);
  },
  // sand fills the low third of the star with a sharp, grainy surface, and pours slowly when tilted
  'Sand': (place, time, heard, lean) {
    final pull = math.max(math.sqrt(lean.sandX * lean.sandX + lean.sandY * lean.sandY), 0.05);
    final depth = (place.x * lean.sandX + place.y * lean.sandY) / pull; // how far downhill this LED sits, -1 to 1
    final grain = (math.sin(place.x * 91.7 + place.y * 47.3) * 43758.5453).abs() % 1;
    return ((depth - 0.2) * 14 > 0 ? 0.55 + grain * 0.45 : 0, grain);
  },
  // a spirit level: the bubble floats to the high side, and sits in the middle when the phone is flat
  'Bubble': (place, time, heard, lean) {
    final bubbleX = -lean.downX * 0.9;
    final bubbleY = -lean.downY * 0.9;
    final awayFromBubble = math.sqrt(math.pow(place.x - bubbleX, 2) + math.pow(place.y - bubbleY, 2));
    return (math.max(0.03, 1.15 - awayFromBubble * 1.6), awayFromBubble.clamp(0, 1).toDouble());
  },
};

/// Plays the shape animations: works out a colour for every LED thirty times a
/// second from the star's shape, and streams the frames to the star.
/// They play until stopped, also with the screen off. Stopping hands the star back to
/// its own effect at once; if the phone just disappears, it goes back after two seconds.
class ShapePlayer extends ChangeNotifier {
  ShapePlayer(this._star) {
    _loadSaved();
  }

  static const _settingsPref = 'animation_settings';
  static const _listeningPref = 'animation_listening';
  static const _favoritesPref = 'favorite_animations';

  static const _sampleRate = 44100;
  static const _fftSize = 1024;

  final StarController _star;
  final _random = math.Random();
  final _recorder = AudioRecorder();
  final _fft = FFT(_fftSize);
  final _samples = Float64List(_fftSize); // the latest microphone samples, oldest first
  final _sound = SoundLevels();
  final _tilt = TiltState();
  List<double> _sparkleLevels = []; // per LED, the white flash left over from a shake

  Timer? _frameTimer;
  StreamSubscription<Uint8List>? _microphoneSubscription;
  StreamSubscription<AccelerometerEvent>? _tiltSubscription;
  StreamSubscription<UserAccelerometerEvent>? _shakeSubscription;
  final _stopwatch = Stopwatch();
  double _clock = 0; // animation time in seconds, scaled by the speed slider
  double _lastTickSeconds = 0;
  double _soundPeak = 0.08; // loudest recent level, so quiet and loud rooms both fill the star
  double _bassAverage = 0;
  double _lastBeatSeconds = -9;
  double _lastTiltSeconds = -9;
  double _lastShakeSeconds = -9;
  bool _isRealtimeAllowed = false;

  /// Name of the animation being streamed, '' when none.
  String activeShape = '';

  /// Name of the animation that was just asked for and is still getting ready, '' when none.
  String startingShape = '';
  final Map<String, ShapeSettings> _settingsByShape = {};

  /// The animations starred in the list, shown first.
  final Set<String> favoriteShapes = {};

  /// How the phone listens and feels, the same for every animation.
  double musicSensitivity = 1;
  bool isTiltFlipped = false;

  Future<void> _loadSaved() async {
    final preferences = await SharedPreferences.getInstance();
    try {
      (jsonDecode(preferences.getString(_settingsPref) ?? '{}') as Map<String, dynamic>).forEach(
        (shapeName, saved) => _settingsByShape[shapeName] = ShapeSettings.readJson(saved as Map<String, dynamic>),
      );
      final listening = jsonDecode(preferences.getString(_listeningPref) ?? '{}') as Map<String, dynamic>;
      musicSensitivity = (listening['musicSensitivity'] as num?)?.toDouble() ?? 1;
      isTiltFlipped = listening['isTiltFlipped'] == true;
    } catch (error) {
      debugPrint('loadSaved: $error'); // unreadable settings: every animation starts from its defaults
    }
    favoriteShapes.addAll(preferences.getStringList(_favoritesPref) ?? const []);
    notifyListeners();
  }

  ShapeSettings getSettings(String shapeName) => _settingsByShape.putIfAbsent(shapeName, ShapeSettings.new);

  void toggleFavorite(String shapeName) {
    if (!favoriteShapes.remove(shapeName)) favoriteShapes.add(shapeName);
    notifyListeners();
    SharedPreferences.getInstance().then((preferences) => preferences.setStringList(_favoritesPref, favoriteShapes.toList()));
  }

  /// The colour an animation shows at its brightest for one LED: [colorPick] is the
  /// 0 to 1 value the animation gave that LED, [clock] makes the colours drift slowly.
  Color pickShapeColor(ShapeSettings settings, double colorPick, double clock) {
    final alongColors = (colorPick + clock * 0.05) % 1;
    if (settings.colors == ShapeColors.rainbow) return HSVColor.fromAHSV(1, alongColors * 360, 1, 1).toColor();
    if (settings.colors == ShapeColors.single || settings.paletteColors.isEmpty) return readHexColor(settings.hex);
    // a palette has two ends, unlike the rainbow: run along it and back, so there is no seam
    final alongPalette = (1 - (alongColors * 2 - 1).abs()) * (settings.paletteColors.length - 1);
    final lowerIndex = alongPalette.floor().clamp(0, settings.paletteColors.length - 1);
    final upperIndex = math.min(lowerIndex + 1, settings.paletteColors.length - 1);
    return Color.lerp(settings.paletteColors[lowerIndex], settings.paletteColors[upperIndex], alongPalette - lowerIndex)!;
  }

  /// Starts an animation. Answers with a message for the user when it cannot.
  Future<String?> startShape(String shapeName) async {
    if (!_star.isReachable) return 'The star is not reachable';
    stopShape(isStartingAnother: true);
    // shown on its chip at once: opening the microphone or the sensors takes a moment
    startingShape = shapeName;
    notifyListeners();
    try {
      if (musicShapes.containsKey(shapeName)) {
        if (!await _recorder.hasPermission()) return 'Microphone access was not allowed';
        final microphone = await _recorder.startStream(
          // raw sound, not a phone call
          const RecordConfig(
            encoder: AudioEncoder.pcm16bits,
            sampleRate: _sampleRate,
            numChannels: 1,
            autoGain: false,
            echoCancel: false,
            noiseSuppress: false,
          ),
        );
        _microphoneSubscription = microphone.listen(_keepSamples);
      }
      _stopwatch
        ..reset()
        ..start();
      // these are times on that stopwatch: left over from the last animation they would
      // sit in the future, and the shake sparkles and the beat would run on until it caught up
      _lastShakeSeconds = -9;
      _lastBeatSeconds = -9;
      if (tiltShapes.containsKey(shapeName)) {
        // tilting the phone moves the light, it must not turn the screen
        unawaited(SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]));
        _lastTiltSeconds = -9;
        _tiltSubscription = accelerometerEventStream(
          samplingPeriod: SensorInterval.gameInterval,
        ).listen(_readTilt, onError: (_) {});
        _shakeSubscription = userAccelerometerEventStream(
          samplingPeriod: SensorInterval.gameInterval,
        ).listen(_readShake, onError: (_) {});
        await Future<void>.delayed(const Duration(milliseconds: 800));
        if (_lastTiltSeconds < 0) {
          _stopListening();
          return 'This device is not reporting any tilt';
        }
      }
      if (!_isRealtimeAllowed) {
        await _star.allowRealtimeOnWholeStar();
        _isRealtimeAllowed = true;
      }
      activeShape = shapeName;
      _lastTickSeconds = _stopwatch.elapsedMicroseconds / 1e6;
      _sparkleLevels = List.filled(_star.geometry.ledCount, 0);
      _star.isLiveViewPaused = true; // the app draws its own frames while it is the one sending them
      _frameTimer = Timer.periodic(const Duration(milliseconds: 33), (_) => _sendFrame());
      if (tiltShapes.containsKey(shapeName)) {
        unawaited(WakelockPlus.enable()); // tilting needs the phone awake and in the hand
      } else {
        unawaited(_keepPlayingInBackground(shapeName));
      }
      return null;
    } finally {
      startingShape = '';
      notifyListeners();
    }
  }

  /// Stops the animation. With [isStartingAnother] the star keeps the last frame for
  /// the moment it takes the next one to start, and does not flash its own effect between.
  void stopShape({bool isStartingAnother = false}) {
    if (activeShape.isEmpty && _frameTimer == null) return;
    _frameTimer?.cancel();
    _frameTimer = null;
    activeShape = '';
    _stopListening();
    if (!isStartingAnother) _star.endShapeFrames();
    _star.isLiveViewPaused = false;
    unawaited(WakelockPlus.disable());
    unawaited(FlutterForegroundTask.stopService());
    notifyListeners();
  }

  // Starts the notification that lets the animation carry on with the screen off or
  // another app in front. If the user refuses notifications the animation still
  // plays, but only while the app is on screen.
  Future<void> _keepPlayingInBackground(String shapeName) async {
    try {
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'star_animation',
          channelName: 'Animation playing',
          channelDescription: 'Shown while an animation is playing on the star',
        ),
        iosNotificationOptions: const IOSNotificationOptions(),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.nothing(),
          allowWifiLock: true, // frames go over Wi-Fi, which Android would otherwise let doze
        ),
      );
      if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      await FlutterForegroundTask.startService(
        serviceTypes: [
          ForegroundServiceTypes.connectedDevice,
          if (musicShapes.containsKey(shapeName)) ForegroundServiceTypes.microphone,
        ],
        notificationTitle: 'StarLights',
        notificationText: '$shapeName is playing',
        callback: startShapeService,
      );
    } catch (error) {
      debugPrint('keepPlayingInBackground: $error');
      // no background play on this device; the animation runs while the app is open
    }
  }

  void _stopListening() {
    if (_tiltSubscription != null) unawaited(SystemChrome.setPreferredOrientations([]));
    _tiltSubscription?.cancel();
    _shakeSubscription?.cancel();
    _tiltSubscription = null;
    _shakeSubscription = null;
    if (_microphoneSubscription != null) {
      _microphoneSubscription!.cancel();
      _microphoneSubscription = null;
      unawaited(_recorder.stop()); // let go of the microphone
    }
  }

  /// Changes how one animation is drawn, and remembers it.
  void changeSettings(
    String shapeName, {
    ShapeColors? colors,
    String? hex,
    int? paletteId,
    List<Color>? paletteColors,
    double? speed,
  }) {
    final settings = getSettings(shapeName);
    settings.colors = colors ?? settings.colors;
    settings.hex = hex ?? settings.hex;
    settings.paletteId = paletteId ?? settings.paletteId;
    settings.paletteColors = paletteColors ?? settings.paletteColors;
    settings.speed = speed ?? settings.speed;
    notifyListeners();
    SharedPreferences.getInstance().then(
      (preferences) => preferences.setString(
        _settingsPref,
        jsonEncode({for (final entry in _settingsByShape.entries) entry.key: entry.value.toJson()}),
      ),
    );
  }

  /// Changes how the phone listens and feels for every animation, and remembers it.
  void changeListening({double? musicSensitivity, bool? isTiltFlipped}) {
    this.musicSensitivity = musicSensitivity ?? this.musicSensitivity;
    this.isTiltFlipped = isTiltFlipped ?? this.isTiltFlipped;
    notifyListeners();
    SharedPreferences.getInstance().then(
      (preferences) => preferences.setString(
        _listeningPref,
        jsonEncode({'musicSensitivity': this.musicSensitivity, 'isTiltFlipped': this.isTiltFlipped}),
      ),
    );
  }

  // Microphone bytes are 16-bit samples; keep the newest _fftSize of them.
  void _keepSamples(Uint8List bytes) {
    final incoming = bytes.buffer.asByteData(bytes.offsetInBytes, bytes.lengthInBytes);
    final incomingCount = math.min(bytes.lengthInBytes ~/ 2, _fftSize);
    final firstIncoming = bytes.lengthInBytes ~/ 2 - incomingCount;
    _samples.setRange(0, _fftSize - incomingCount, _samples, incomingCount);
    for (var index = 0; index < incomingCount; index++) {
      _samples[_fftSize - incomingCount + index] =
          incoming.getInt16((firstIncoming + index) * 2, Endian.little) / 32768;
    }
  }

  void _readSound(double nowSeconds) {
    final windowed = Float64List(_fftSize);
    for (var index = 0; index < _fftSize; index++) {
      // a Hann window keeps one loud note from smearing across every band
      windowed[index] = _samples[index] * (0.5 - 0.5 * math.cos(2 * math.pi * index / (_fftSize - 1)));
    }
    final magnitudes = _fft.realFft(windowed).discardConjugates().magnitudes();
    const hertzPerBin = _sampleRate / _fftSize;
    const bandEdges = [60, 250, 500, 2000, 4000, 8000];
    final bandLevels = <double>[];
    for (var band = 0; band < 5; band++) {
      final firstBin = math.max(1, (bandEdges[band] / hertzPerBin).round());
      final lastBin = math.max(firstBin + 1, (bandEdges[band + 1] / hertzPerBin).round());
      var total = 0.0;
      for (var bin = firstBin; bin < lastBin; bin++) {
        // loudness in decibels, mapped so -100 dB is 0 and -30 dB is 1
        final decibels = 20 * math.log(magnitudes[bin] / (_fftSize / 4) + 1e-12) / math.ln10;
        total += ((decibels + 100) / 70).clamp(0, 1);
      }
      bandLevels.add(total / (lastBin - firstBin) * musicSensitivity);
    }
    _soundPeak = [_soundPeak * 0.995, 0.08, ...bandLevels].reduce(math.max); // slow-falling peak: automatic gain
    for (var band = 0; band < 5; band++) {
      // jump up, fall gently
      _sound.bands[band] = math.max(math.min(1, bandLevels[band] / _soundPeak), _sound.bands[band] * 0.8);
    }
    _sound.volume = _sound.bands.reduce((total, bandLevel) => total + bandLevel) / 5;
    final bassLevel = (bandLevels[0] + bandLevels[1]) / 2 / _soundPeak;
    // a beat: bass well above its recent average
    if (bassLevel > _bassAverage * 1.35 + 0.08 && nowSeconds - _lastBeatSeconds > 0.18) {
      _lastBeatSeconds = nowSeconds;
      _sound.beatCount++;
    }
    _bassAverage = _bassAverage * 0.92 + bassLevel * 0.08;
    _sound.beatAge = nowSeconds - _lastBeatSeconds;
  }

  // Android reports the push back against gravity: up the screen when the phone is
  // upright. The flip switch covers a device that reports it the other way.
  void _readTilt(AccelerometerEvent event) {
    _lastTiltSeconds = _stopwatch.elapsedMicroseconds / 1e6;
    final direction = isTiltFlipped ? -1 : 1;
    // smoothed, so the light flows, not jitters
    _tilt.downX = _tilt.downX * 0.8 + direction * -event.x / 9.8 * 0.2;
    _tilt.downY = _tilt.downY * 0.8 + direction * event.y / 9.8 * 0.2;
    _tilt.strength = math.min(1, math.sqrt(_tilt.downX * _tilt.downX + _tilt.downY * _tilt.downY));
  }

  // A shake: movement well above normal handling.
  void _readShake(UserAccelerometerEvent event) {
    final nowSeconds = _stopwatch.elapsedMicroseconds / 1e6;
    final push = math.sqrt(event.x * event.x + event.y * event.y + event.z * event.z);
    if (push > 13 && nowSeconds - _lastShakeSeconds > 0.4) _lastShakeSeconds = nowSeconds;
  }

  void _sendFrame() {
    final nowSeconds = _stopwatch.elapsedMicroseconds / 1e6;
    final elapsedSeconds = math.min(0.2, nowSeconds - _lastTickSeconds);
    final settings = getSettings(activeShape);
    _clock += (nowSeconds - _lastTickSeconds) * settings.speed;
    _lastTickSeconds = nowSeconds;
    final getLedLight = plainShapes[activeShape] ?? musicShapes[activeShape] ?? tiltShapes[activeShape];
    if (getLedLight == null) return;
    if (musicShapes.containsKey(activeShape)) _readSound(nowSeconds);
    if (tiltShapes.containsKey(activeShape)) {
      // the marble is pulled round the star towards the low side, with some weight and friction
      final lowSideAngle = (math.atan2(_tilt.downX, -_tilt.downY) / (2 * math.pi) + 1) % 1;
      final toLowSide = (lowSideAngle - _tilt.marbleAngle + 1.5) % 1 - 0.5;
      _tilt.marbleSpeed = (_tilt.marbleSpeed + toLowSide * _tilt.strength * elapsedSeconds * 30) * 0.9;
      _tilt.marbleAngle = (_tilt.marbleAngle + _tilt.marbleSpeed * elapsedSeconds) % 1;
      _tilt.sandX = _tilt.sandX * 0.96 + _tilt.downX * 0.04;
      _tilt.sandY = _tilt.sandY * 0.96 + _tilt.downY * 0.04;
    }
    final isSparkling = nowSeconds - _lastShakeSeconds < 0.8;
    final places = _star.geometry.places;
    final ledColors = <Color>[];
    for (var led = 0; led < places.length; led++) {
      final place = places[led];
      final (brightness, huePick) = place == null ? (0.0, 0.0) : getLedLight(place, _clock, _sound, _tilt);
      // the curve keeps the dim end from looking washed out
      final level = math.pow(brightness.clamp(0, 1), 1.6).toDouble();
      final fullColor = pickShapeColor(settings, huePick, _clock);
      var ledColor = Color.lerp(Colors.black, fullColor, level)!;
      // a shake scatters white flashes over the star for a moment, each fading out
      _sparkleLevels[led] = isSparkling && _random.nextDouble() < 0.15 ? 1 : _sparkleLevels[led] * 0.7;
      if (_sparkleLevels[led] > 0.02) ledColor = Color.lerp(ledColor, Colors.white, _sparkleLevels[led])!;
      ledColors.add(ledColor);
    }
    _star.sendShapeFrame(ledColors);
  }

  @override
  void dispose() {
    _frameTimer?.cancel();
    _stopListening();
    _recorder.dispose();
    super.dispose();
  }
}
