import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/colors.dart';
import '../core/star_geometry.dart';
import 'wled_client.dart';

part 'star_presets.dart';
part 'star_storage.dart';

// Where a WLED device answers on its own Wi-Fi hotspot, before it has joined yours.
// The first-run search finds a star that is already on the home Wi-Fi.
const defaultStarHost = '4.3.2.1';
const starHostPref = 'star_host';

/// Set once the first-run setup has been finished.
const onboardedPref = 'onboarded';

/// The stars this phone knows, as a JSON list of {host, name}.
const savedStarsPref = 'saved_stars';

/// A star the app has connected to before.
typedef SavedStar = ({String host, String name});

List<SavedStar> readSavedStars(String? savedStarsJson) => [
  for (final entry in jsonDecode(savedStarsJson ?? '[]') as List)
    (host: '${(entry as Map)['host']}', name: '${entry['name']}'),
];

/// The preset the "switch off" timer applies: a WLED timer can only apply a preset.
const scheduleOffPresetName = 'Schedule off';

/// What the home-screen widget and the quick-settings tile read to work without the
/// app running. StarRemote.kt on the Android side reads the same keys.
const widgetHostPref = 'widget_host';
const widgetStarNamePref = 'widget_star_name';
const widgetPresetsPref = 'widget_presets';

/// Overridden in main() with the address and the stars saved on this phone.
final initialHostProvider = Provider((ref) => defaultStarHost);
final initialSavedStarsProvider = Provider((ref) => <SavedStar>[]);

final starProvider = ChangeNotifierProvider(
  (ref) => StarController(ref.watch(initialHostProvider), ref.watch(initialSavedStarsProvider))..loadStar(),
);

typedef NamedId = ({int id, String name});

/// One colour of a gradient: [position] 0 to 255 along the palette.
class GradientStop {
  GradientStop(this.position, this.hex);
  int position;
  String hex;
}

/// When a timer fires: at a time of day, or at the sunrise or sunset WLED works out.
enum TimerMoment { time, sunrise, sunset }

/// One of WLED's timers: at a moment, on some days, it shows a preset or switches off.
class StarTimer {
  StarTimer({
    this.isEnabled = true,
    this.moment = TimerMoment.time,
    this.hour = 18,
    this.minute = 0,
    this.presetId = 0,
    this.isOff = false,
    this.days = everyDay,
    this.startMonth = 1,
    this.startDay = 1,
    this.endMonth = 12,
    this.endDay = 31,
  });

  static const everyDay = 127;

  bool isEnabled;
  TimerMoment moment;
  int hour;

  /// The minute of the hour, or for sunrise and sunset the minutes after it
  /// (negative for before). WLED allows -59 to 59 there.
  int minute;
  int presetId;

  /// Switches the star off instead of showing a preset.
  bool isOff;

  /// One bit a day, Monday first: 1 is Monday, 64 is Sunday.
  int days;

  /// The part of the year it runs in. WLED keeps this for timed timers only.
  int startMonth;
  int startDay;
  int endMonth;
  int endDay;

  bool get isAllYear => startMonth == 1 && startDay == 1 && endMonth == 12 && endDay == 31;

  StarTimer copyTimer() => StarTimer(
    isEnabled: isEnabled,
    moment: moment,
    hour: hour,
    minute: minute,
    presetId: presetId,
    isOff: isOff,
    days: days,
    startMonth: startMonth,
    startDay: startDay,
    endMonth: endMonth,
    endDay: endDay,
  );
}

/// The Schedule screen's whole picture.
class StarSchedule {
  StarSchedule({required this.timers, required this.hasLocation, required this.starClock});
  final List<StarTimer> timers;

  /// The star knows where it is, which it needs to work out sunrise and sunset.
  bool hasLocation;
  final String starClock;
}

/// WLED has eight timed timers, and one each for sunrise and sunset.
const maxTimedTimers = 8;

/// Presets whose names start with this are parts of a painted look, kept out of the app's lists.
const helperPresetPrefix = '· ';

/// The star as the app knows it, and every change the app can make to it.
/// WLED's own state is kept as the JSON it sends, read through small getters.
class StarController extends ChangeNotifier {
  StarController(String host, List<SavedStar> savedStars)
    : _client = WledClient(host),
      savedStars = [...savedStars] {
    _loadPreviewSettings();
  }

  /// Every star this phone has connected to, the current one included.
  final List<SavedStar> savedStars;

  WledClient _client;
  WebSocketChannel? _liveSocket;
  StreamSubscription<dynamic>? _liveSubscription;
  Timer? _reconnectTimer;
  Timer? _liveCheckTimer;
  bool _hasLiveFrame = false; // whether a live frame came since the last check

  /// True from connecting until the star's first live colours arrive: the drawing is
  /// still the grey outline, and the screen shows that it is waiting.
  bool isAwaitingLiveColors = false;
  bool _isDisposed = false;
  List<String> _paletteNames = [];
  final Map<int, String> _pendingPaint = {};
  bool _isPaintSending = false;

  bool isReachable = false;
  bool isLoading = true;

  /// The name the star gives itself in WLED.
  String starName = '';
  Map<String, dynamic> state = {
    'on': true,
    'bri': 128,
    'ps': -1,
    'pl': -1,
    'seg': <dynamic>[],
  };
  List<NamedId> effects = [];
  List<NamedId> palettes = [];

  /// WLED's description of every effect's controls, by effect number.
  List<String> _effectData = [];

  /// Gradients already stored on the star as /palette0.json, /palette1.json, ...
  int customPaletteCount = 0;
  int customPaletteMax = 0;
  Map<String, dynamic> presets = {};
  int bootPresetId = 0;
  StarGeometry geometry = StarGeometry.regular(95);

  /// whole, points, edges, or custom when the star is split some other way.
  StarLayout layout = StarLayout.whole;

  /// around, inward, outward, or custom when the edges run some other way.
  StarFlow flow = StarFlow.around;
  List<StarPart> parts = [];

  /// Indexes into [parts]; empty means the whole star.
  final Set<int> selectedParts = {};

  /// LED index -> hex, what has been painted since the last clear.
  final Map<int, String> paintedColors = {};
  String paintHex = 'ffb464';
  bool isSoftBrush = true;

  /// The Play tab is in its Paint mode: a drag on the star paints LEDs.
  bool isPainting = false;

  /// The star's LED colours as last heard from it (or as last sent, while an
  /// animation plays). A notifier of its own so frames do not rebuild the screens.
  final liveColors = ValueNotifier<List<Color>>(const []);

  /// True while the app streams animation frames and draws them itself.
  bool isLiveViewPaused = false;

  /// How the star is drawn in the app, remembered on this phone.
  /// Live: the drawing follows the star's real colours; off, it is a plain outline,
  /// which saves battery and spares the star the work of sending them.
  bool isPreviewLive = true;

  /// A soft glow round every LED and a halo behind the star, as through a diffuser.
  bool hasPreviewGlow = true;

  /// Each LED as its own dot. Without them the strip is drawn as one smooth line.
  bool hasPreviewDots = true;

  /// How strong the glow is: 0.6 soft, 1 medium, 1.6 strong.
  double previewGlowStrength = 1;

  /// How big each LED is drawn, 1 being the usual size.
  double previewLedSize = 1;

  /// LED numbers beside the star while its corners are being edited.
  bool hasPreviewNumbers = true;

  Future<void> _loadPreviewSettings() async {
    final preferences = await SharedPreferences.getInstance();
    isPreviewLive = preferences.getBool('preview_live') ?? true;
    hasPreviewGlow = preferences.getBool('preview_glow') ?? true;
    hasPreviewDots = preferences.getBool('preview_dots') ?? true;
    previewGlowStrength = preferences.getDouble('preview_glow_strength') ?? 1;
    previewLedSize = preferences.getDouble('preview_led_size') ?? 1;
    hasPreviewNumbers = preferences.getBool('preview_numbers') ?? true;
    notifyListeners();
  }

  Future<void> changePreview({
    bool? isLive,
    bool? hasGlow,
    bool? hasDots,
    double? glowStrength,
    double? ledSize,
    bool? hasNumbers,
  }) async {
    isPreviewLive = isLive ?? isPreviewLive;
    hasPreviewGlow = hasGlow ?? hasPreviewGlow;
    hasPreviewDots = hasDots ?? hasPreviewDots;
    previewGlowStrength = glowStrength ?? previewGlowStrength;
    previewLedSize = ledSize ?? previewLedSize;
    hasPreviewNumbers = hasNumbers ?? hasPreviewNumbers;
    if (isLive != null) {
      // ask the star to start or stop sending its colours
      _liveSocket?.sink.add(isPreviewLive ? '{"lv":true}' : '{"lv":false}');
      if (!isPreviewLive) liveColors.value = List.filled(geometry.ledCount, const Color(0xFF222222));
      isAwaitingLiveColors = isPreviewLive && isReachable;
    }
    notifyListeners();
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool('preview_live', isPreviewLive);
    await preferences.setBool('preview_glow', hasPreviewGlow);
    await preferences.setBool('preview_dots', hasPreviewDots);
    await preferences.setDouble('preview_glow_strength', previewGlowStrength);
    await preferences.setDouble('preview_led_size', previewLedSize);
    await preferences.setBool('preview_numbers', hasPreviewNumbers);
  }

  /// False when the star has no corner setup stored, so the drawing is only a guess.
  bool hasSavedSetup = false;

  /// True when the shape or its corner LEDs differ from what the star has stored.
  bool hasUnsavedShape = false;

  /// The corner being placed while the Setup screen is open, otherwise null.
  int? calibrationCorner;

  String get host => _client.host;
  bool get isOn => state['on'] == true;
  int get brightness => (state['bri'] as num?)?.toInt() ?? 128;
  int get currentPresetId => (state['ps'] as num?)?.toInt() ?? -1;
  int get currentPlaylistId => (state['pl'] as num?)?.toInt() ?? -1;

  List<Map<String, dynamic>> get segments =>
      (state['seg'] as List).cast<Map<String, dynamic>>();

  List<Map<String, dynamic>> get activeSegments => segments
      .where((segment) => (segment['stop'] as int) > (segment['start'] as int))
      .toList();

  List<int> get targetSegmentIds => selectedParts.isEmpty
      ? [for (final segment in activeSegments) segment['id'] as int]
      : [for (final partIndex in selectedParts) ...parts[partIndex].segmentIds];

  /// The segment whose effect and colours the Style screen shows.
  Map<String, dynamic>? get shownSegment {
    final targetIds = targetSegmentIds;
    if (targetIds.isEmpty) return null;
    for (final segment in segments) {
      if (segment['id'] == targetIds.first) return segment;
    }
    return null;
  }

  /// The three colour slots of the shown segment, as hex.
  List<String> get segmentColors {
    final colors = shownSegment?['col'] as List?;
    if (colors == null) return ['ffb464', 'ffaa00', '000000'];
    return [
      for (final rgb in colors.take(3))
        formatHexColor(readRgbColor(rgb as List)),
    ];
  }

  int get sleepSecondsLeft {
    final nightlight = state['nl'] as Map<String, dynamic>?;
    return nightlight?['on'] == true ? (nightlight!['rem'] as num).toInt() : -1;
  }

  // ---------------------------------------------------------------------------
  // Connecting
  // ---------------------------------------------------------------------------

  Future<void> loadStar() async {
    isLoading = true;
    isAwaitingLiveColors = isPreviewLive;
    notifyListeners();
    try {
      // one request at a time, the ESP8266 handles few connections
      final starInfo = await _client.getJson('/json/info') as Map<String, dynamic>;
      final ledCount = (starInfo['leds'] as Map)['count'] as int;
      starName = '${starInfo['name'] ?? ''}';
      final effectNames = (await _client.getJson('/json/effects') as List).cast<String>();
      _paletteNames = (await _client.getJson('/json/palettes') as List).cast<String>();
      effects = [
        for (var effectId = 0; effectId < effectNames.length; effectId++)
          if (effectNames[effectId] != 'RSVD' && effectNames[effectId] != '-')
            (id: effectId, name: effectNames[effectId]),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      try {
        _effectData = (await _client.getJson('/json/fxdata') as List).cast<String>();
      } catch (error) {
        debugPrint('loadStar: $error');
        _effectData = []; // an older WLED: every effect then gets speed and intensity
      }
      customPaletteCount = (starInfo['cpalcount'] as num?)?.toInt() ?? 0;
      customPaletteMax = (starInfo['cpalmax'] as num?)?.toInt() ?? 0;
      _listPalettes();
      geometry = StarGeometry.regular(ledCount);
      hasSavedSetup = false;
      hasUnsavedShape = false;
      _shapeHistory.clear();
      try {
        final savedSetup = await _client.getJson('/star.json') as Map<String, dynamic>;
        final cornerLeds = (savedSetup['cornerLeds'] as List).cast<int>();
        // A setup saved before shapes could be edited has no corner positions:
        // it is a regular star, five points unless it says otherwise.
        final cornerPoints = savedSetup['corners'] is List
            ? [
                for (final corner in savedSetup['corners'] as List)
                  Offset(((corner as List)[0] as num).toDouble(), (corner[1] as num).toDouble()),
              ]
            : StarGeometry.listStarCorners(
                List.filled((savedSetup['pointCount'] as num?)?.toInt() ?? 5, 1.0),
                (savedSetup['innerRatio'] as num?)?.toDouble() ?? 0.45,
              );
        if (cornerLeds.length == cornerPoints.length && cornerPoints.length >= 2) {
          geometry = StarGeometry(ledCount, cornerPoints, cornerLeds, isClosed: savedSetup['closed'] != false);
          hasSavedSetup = true;
        }
      } catch (error) {
        debugPrint('loadStar: $error');
        // no saved setup yet: keep the evenly spaced five-point guess
      }
      liveColors.value = List.filled(ledCount, const Color(0xFF222222));
      _applyStarState(await _client.getJson('/json/state') as Map<String, dynamic>);
      isReachable = true;
      await _rememberStar();
      unawaited(_writeWidgetData());
      _openLiveSocket();
      // One at a time, and only once the live connection is open: the ESP8266 answers
      // "busy" to a request that arrives while it is still opening one.
      final liveSocket = _liveSocket;
      unawaited(() async {
        try {
          await liveSocket?.ready;
        } catch (error) {
          debugPrint('loadStar: $error');
        }
        // the presets too, so the widget has them without the Presets tab ever being opened
        await loadPresets();
        // keep the star's clock right for its timers
        await postState({'time': DateTime.now().millisecondsSinceEpoch ~/ 1000});
      }());
    } catch (error) {
      debugPrint('loadStar: $error');
      _markUnreachable();
    }
    isLoading = false;
    notifyListeners();
  }

  /// Points the app at a different address and remembers it on this phone.
  Future<void> changeHost(String newHost) async {
    (await SharedPreferences.getInstance()).setString(starHostPref, newHost);
    _closeLiveSocket();
    _client.close();
    _client = WledClient(newHost);
    selectedParts.clear();
    paintedColors.clear();
    await loadStar();
  }

  // A star that stops answering goes dark in the drawing, so stale colours never pass for live ones.
  void _markUnreachable() {
    isReachable = false;
    isAwaitingLiveColors = false;
    liveColors.value = List.filled(geometry.ledCount, const Color(0xFF222222));
  }

  /// Renames the star itself (WLED's device name), so WLED's own page and every
  /// phone show the new name.
  Future<bool> renameStar(String newName) async {
    try {
      await _client.postConfig({
        'id': {'name': newName},
      });
    } catch (error) {
      debugPrint('renameStar: $error');
      return false;
    }
    starName = newName;
    await _rememberStar();
    notifyListeners();
    return true;
  }

  // Keeps the list of known stars current: adds this one, or updates its name.
  Future<void> _rememberStar() async {
    final thisStar = (host: host, name: starName.isEmpty ? 'Star' : starName);
    final index = savedStars.indexWhere((saved) => saved.host == host);
    if (index >= 0 && savedStars[index] == thisStar) return;
    if (index >= 0) {
      savedStars[index] = thisStar;
    } else {
      savedStars.add(thisStar);
    }
    await _writeSavedStars();
  }

  Future<void> _writeSavedStars() async {
    (await SharedPreferences.getInstance()).setString(
      savedStarsPref,
      jsonEncode([
        for (final saved in savedStars) {'host': saved.host, 'name': saved.name},
      ]),
    );
  }

  /// Puts the chosen things on this star back to plain. The star stays connected, and
  /// its name, Wi-Fi and LED setup are never touched. Answers the names of the things
  /// that could not be reset, empty when all went well.
  Future<List<String>> resetStar({
    required bool isResettingLook,
    required bool isResettingShape,
    required bool isResettingTimers,
    required bool isResettingGradients,
    required bool isResettingPresets,
  }) async {
    final failed = <String>[];
    if (isResettingPresets) {
      try {
        await _client.uploadFile('presets.json', '{"0":{}}'); // WLED's own empty preset file
        await _client.postConfig({
          'def': {'ps': 0}, // no preset is left to start with
        });
      } catch (error) {
        debugPrint('resetStar: $error');
        failed.add('presets');
      }
    }
    if (isResettingTimers && !await saveSchedule(StarSchedule(timers: [], hasLocation: true, starClock: ''))) {
      failed.add('timers');
    }
    if (isResettingGradients) {
      while (customPaletteCount > 0) {
        if (!await deleteLastGradient()) {
          failed.add('gradients');
          break;
        }
      }
    }
    if (isResettingShape && hasSavedSetup) {
      try {
        await _client.deleteFile('star.json');
      } catch (error) {
        debugPrint('resetStar: $error');
        failed.add('shape');
      }
    }
    if (isResettingLook) {
      paintedColors.clear();
      _pendingPaint.clear();
      // one whole part showing plain white, nothing painted, mirrored or reversed
      await postState({
        'on': true,
        'seg': [
          {
            'id': 0,
            'start': 0,
            'stop': geometry.ledCount,
            'frz': false,
            'rev': false,
            'mi': false,
            'fx': 0,
            'pal': 0,
            'sx': 128,
            'ix': 128,
            'col': [
              [255, 255, 255],
              [0, 0, 0],
              [0, 0, 0],
            ],
          },
          for (final segment in segments.skip(1)) {'id': segment['id'], 'stop': 0},
        ],
      });
    }
    selectedParts.clear();
    await loadStar();
    return failed;
  }

  /// Forgets the current star, or the one at [starHost], which is then only taken
  /// off the list. Nothing on the star itself is changed.
  /// With other stars saved the app moves to the first of them and answers true.
  /// With none left it forgets everything it kept on this phone (favourites and
  /// animation settings too), starts from the first-run setup again as if just
  /// installed, and answers false.
  Future<bool> disconnectStar([String? starHost]) async {
    // another star than the one on screen is only taken off the list
    if (starHost != null && starHost != host) {
      savedStars.removeWhere((saved) => saved.host == starHost);
      await _writeSavedStars();
      notifyListeners();
      return true;
    }
    savedStars.removeWhere((saved) => saved.host == host);
    await _writeSavedStars();
    calibrationCorner = null;
    if (savedStars.isNotEmpty) {
      await changeHost(savedStars.first.host);
      return true;
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.clear(); // the widget and tile also stop talking to the forgotten star
    _closeLiveSocket();
    // no star is left: the first-run setup draws the plain star again, not the forgotten one's shape
    geometry = StarGeometry.regular(95);
    starName = '';
    hasSavedSetup = false;
    hasUnsavedShape = false;
    _shapeHistory.clear();
    _markUnreachable();
    selectedParts.clear();
    paintedColors.clear();
    notifyListeners();
    return false;
  }

  /// Switches every saved star on or off. Stars that do not answer are skipped.
  Future<void> switchAllStars({required bool isOn}) async {
    await Future.wait([
      for (final saved in savedStars)
        if (saved.host != host) WledClient.postStateTo(saved.host, {'on': isOn}),
    ]);
    await postState({'on': isOn});
  }

  /// Sets every saved star to one brightness. Stars that do not answer are skipped.
  Future<void> dimAllStars(int brightness) async {
    await Future.wait([
      for (final saved in savedStars)
        if (saved.host != host) WledClient.postStateTo(saved.host, {'bri': brightness}),
    ]);
    await postState({'bri': brightness});
  }

  /// How the star is doing right now, for Setup: Wi-Fi signal, power draw, uptime, version.
  Future<({int wifiSignal, int powerMilliamps, int powerLimitMilliamps, Duration uptime, String wledVersion, int freeMemory})?>
  loadHealth() async {
    try {
      final starInfo = await _client.getJson('/json/info') as Map<String, dynamic>;
      final leds = starInfo['leds'] as Map;
      return (
        wifiSignal: ((starInfo['wifi'] as Map?)?['signal'] as num?)?.toInt() ?? 0,
        powerMilliamps: (leds['pwr'] as num?)?.toInt() ?? 0,
        powerLimitMilliamps: (leds['maxpwr'] as num?)?.toInt() ?? 0,
        uptime: Duration(seconds: (starInfo['uptime'] as num?)?.toInt() ?? 0),
        wledVersion: '${starInfo['ver'] ?? ''}',
        freeMemory: (starInfo['freeheap'] as num?)?.toInt() ?? 0,
      );
    } catch (error) {
      debugPrint('loadHealth: $error');
      return null;
    }
  }

  static const _effectOptionKeys = ['sx', 'ix', 'c1', 'c2', 'c3', 'o1', 'o2', 'o3'];
  static const _effectOptionNames = ['Speed', 'Intensity', 'Custom 1', 'Custom 2', 'Custom 3', 'Option 1', 'Option 2', 'Option 3'];

  /// The sliders (sx, ix, c1, c2, c3) and switches (o1, o2, o3) an effect uses, with
  /// the names WLED gives them. WLED describes them as "Speed,!,,,,Smooth;...": one
  /// name per control in that order, "!" for the usual name, empty for unused.
  List<({String key, String label})> listEffectOptions(int effectId) {
    final effectData = effectId >= 0 && effectId < _effectData.length ? _effectData[effectId] : '';
    if (effectData.isEmpty) return const [(key: 'sx', label: 'Speed'), (key: 'ix', label: 'Intensity')];
    final labels = effectData.split(';').first.split(',');
    return [
      for (var index = 0; index < labels.length && index < _effectOptionKeys.length; index++)
        if (labels[index].isNotEmpty)
          (key: _effectOptionKeys[index], label: labels[index] == '!' ? _effectOptionNames[index] : labels[index]),
    ];
  }

  /// Shows a random effect with a random palette on the parts being changed, and
  /// answers what it picked. Only effects made for a strip of LEDs: not the ones for
  /// a grid, nor the ones that need WLED's own sound input and stay dark without it.
  Future<String> showRandomEffect() async {
    final random = math.Random();
    final candidates = <NamedId>[];
    for (final effect in effects) {
      // WLED's effect description carries flags in its fourth part: 0 and 1 for a single
      // LED and a strip, 2 for a grid, v and f for sound. None at all means a strip.
      final dataParts = (effect.id < _effectData.length ? _effectData[effect.id] : '').split(';');
      final flags = dataParts.length > 3 ? dataParts[3] : '';
      final isForSound = flags.contains('v') || flags.contains('f');
      final isForGridOnly = flags.contains('2') && !flags.contains('1');
      if (effect.id != 0 && !isForSound && !isForGridOnly) candidates.add(effect); // 0 is Solid, one plain colour
    }
    final effect = candidates[random.nextInt(candidates.length)];
    final palette = palettes[random.nextInt(palettes.length)];
    await changeTargetSegments({'fx': effect.id, 'pal': palette.id});
    return '${effect.name} · ${palette.name}';
  }

  /// How long the star takes to fade from one look to the next, in tenths of a second.
  int get fadeTenths => (state['transition'] as num?)?.toInt() ?? 7;

  /// Sets the fade for now and as the star's default after a restart.
  Future<void> setFadeTime(int tenths) async {
    await postState({'transition': tenths});
    try {
      await _client.postConfig({
        'light': {
          'tr': {'dur': tenths},
        },
      });
    } catch (error) {
      debugPrint('setFadeTime: $error');
      // the fade still changed for now; only the default after a restart did not
    }
  }

  Future<void> restartStar() => postState({'rb': true});

  /// The most current the star may draw; WLED dims a look that would need more.
  Future<bool> setPowerLimit(int milliamps) async {
    try {
      await _client.postConfig({
        'hw': {
          'led': {'maxpwr': milliamps},
        },
      });
      return true;
    } catch (error) {
      debugPrint('setPowerLimit: $error');
      return false;
    }
  }

  /// True while this star sends its changes to the other WLED devices on the Wi-Fi.
  bool get isLeadingOthers => (state['udpn'] as Map?)?['send'] == true;

  /// WLED's own sync: the other stars copy this one's effect, colours and brightness.
  Future<void> leadOtherStars({required bool isLeading}) => postState({
    'udpn': {'send': isLeading},
  });

  // On WLED 16.0.1 custom palette N has palette number 200 - N (checked on the
  // star: 200, 199, ...), and the palette list does not name them.
  void _listPalettes() {
    palettes = [
      for (var paletteId = 0; paletteId < _paletteNames.length; paletteId++)
        (id: paletteId, name: _paletteNames[paletteId]),
      for (var paletteIndex = 0; paletteIndex < customPaletteCount; paletteIndex++)
        (id: 200 - paletteIndex, name: 'My gradient ${paletteIndex + 1}'),
    ];
  }

  void _openLiveSocket() {
    _closeLiveSocket();
    final liveSocket = _client.openLiveSocket();
    _liveSocket = liveSocket;
    _liveSubscription = liveSocket.stream.listen(
      (message) {
        if (message is String) {
          final pushed = jsonDecode(message);
          // error 3: the star was busy and dropped what it was asked, so ask for live colours again
          if (pushed is Map && pushed['error'] == 3 && isPreviewLive) {
            Timer(const Duration(milliseconds: 300), () => liveSocket.sink.add('{"lv":true}'));
          }
          if (pushed is Map<String, dynamic> && pushed['state'] is Map) {
            _applyStarState(pushed['state'] as Map<String, dynamic>);
            notifyListeners();
          }
          return;
        }
        final liveBytes = message as Uint8List;
        _hasLiveFrame = true;
        if (isAwaitingLiveColors) {
          isAwaitingLiveColors = false;
          notifyListeners();
        }
        if (isLiveViewPaused || !isPreviewLive || liveBytes.length < 5 || liveBytes[0] != 76) return; // 'L' marks a live frame
        final firstColorByte = liveBytes[1] == 2 ? 4 : 2;
        final ledCount = geometry.ledCount;
        liveColors.value = [
          for (var led = 0; led < ledCount; led++)
            if (firstColorByte + led * 3 + 2 < liveBytes.length)
              Color.fromARGB(
                255,
                liveBytes[firstColorByte + led * 3],
                liveBytes[firstColorByte + led * 3 + 1],
                liveBytes[firstColorByte + led * 3 + 2],
              )
            else
              const Color(0xFF000000),
        ];
      },
      onDone: _scheduleReconnect,
      onError: (_) => _scheduleReconnect(),
      cancelOnError: true,
    );
    if (isPreviewLive) liveSocket.sink.add('{"lv":true}');
    // WLED sends live colours to one client only, and drops the request when it arrives
    // while the star is busy with another. So ask again whenever nothing has come.
    _hasLiveFrame = false;
    _liveCheckTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!_hasLiveFrame && isPreviewLive && !isLiveViewPaused) liveSocket.sink.add('{"lv":true}');
      _hasLiveFrame = false;
    });
  }

  void _scheduleReconnect() {
    if (_isDisposed) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 3), () {
      if (!_isDisposed && isReachable) _openLiveSocket();
    });
  }

  void _closeLiveSocket() {
    _reconnectTimer?.cancel();
    _liveCheckTimer?.cancel();
    _liveSubscription?.cancel();
    _liveSocket?.sink.close();
    _liveSocket = null;
  }

  @override
  void dispose() {
    _isDisposed = true;
    _closeLiveSocket();
    _client.close();
    liveColors.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // State
  // ---------------------------------------------------------------------------

  Future<void> postState(Map<String, dynamic> statePatch) async {
    try {
      final newState = await _client.postState(statePatch);
      if (newState != null) _applyStarState(newState);
      isReachable = true;
    } catch (error) {
      debugPrint('postState: $error');
      _markUnreachable();
    }
    notifyListeners();
  }

  /// Takes a state from the star and works out which layout and flow it is in.
  void _applyStarState(Map<String, dynamic> newState) {
    state = newState;
    final active = activeSegments;
    String formatRanges(Iterable<List<int>> ranges) =>
        (ranges.map((range) => '${range[0]}-${range[1]}').toList()..sort()).join(',');
    final deviceRanges = formatRanges(
      active.map((segment) => [segment['start'] as int, segment['stop'] as int]),
    );
    final previousLayout = layout;
    layout = StarLayout.custom;
    parts = [
      for (final segment in active)
        StarPart('Segment ${segment['id']}', [
          for (var led = segment['start'] as int; led < (segment['stop'] as int); led++) led,
        ]),
    ];
    for (final candidateLayout in [StarLayout.whole, StarLayout.points, StarLayout.edges]) {
      final layoutParts = geometry.listLayoutParts(candidateLayout);
      final layoutRanges = formatRanges(
        layoutParts.expand((part) => StarGeometry.listLedRanges(part.leds)),
      );
      if (layoutRanges == deviceRanges) {
        layout = candidateLayout;
        parts = layoutParts;
        break;
      }
    }
    for (final part in parts) {
      part.segmentIds = [
        for (final segment in active)
          if (part.leds.contains(segment['start'])) segment['id'] as int,
      ];
    }
    if (layout != previousLayout || layout == StarLayout.custom) selectedParts.clear();
    flow = StarFlow.around;
    if (layout == StarLayout.edges) {
      // the flow is the first one that every edge's direction agrees with
      flow = StarFlow.custom;
      for (final candidateFlow in [StarFlow.around, StarFlow.inward, StarFlow.outward]) {
        var isEveryEdgeRunning = true;
        for (var edge = 0; edge < parts.length; edge++) {
          for (final segment in active) {
            if (!parts[edge].segmentIds.contains(segment['id'])) continue;
            final ledRange = [segment['start'] as int, segment['stop'] as int];
            if ((segment['rev'] == true) != geometry.isEdgeReversed(edge, ledRange, candidateFlow)) {
              isEveryEdgeRunning = false;
            }
          }
        }
        if (isEveryEdgeRunning) {
          flow = candidateFlow;
          break;
        }
      }
    }
  }

  Future<void> changeTargetSegments(Map<String, dynamic> segmentPatch) => postState({
    'seg': [
      // a painted part holds its pixels and would hide the change, so the effect runs again
      for (final segmentId in targetSegmentIds) {'id': segmentId, 'frz': false, ...segmentPatch},
    ],
  });

  void changePainting({required bool isPainting}) {
    this.isPainting = isPainting;
    notifyListeners();
  }

  void togglePart(int partIndex) {
    if (!selectedParts.remove(partIndex)) selectedParts.add(partIndex);
    notifyListeners();
  }

  /// Re-splits the star. New parts start with the look of the first segment, so
  /// the star keeps what it shows.
  Future<void> applyLayout(StarLayout wantedLayout, StarFlow wantedFlow) {
    final firstSegment = segments.first;
    final look = {
      for (final key in ['fx', 'sx', 'ix', 'pal', 'col']) key: firstSegment[key],
    };
    final newSegments = <Map<String, dynamic>>[];
    final layoutParts = geometry.listLayoutParts(wantedLayout);
    for (var partIndex = 0; partIndex < layoutParts.length; partIndex++) {
      for (final ledRange in StarGeometry.listLedRanges(layoutParts[partIndex].leds)) {
        newSegments.add({
          'id': newSegments.length,
          'start': ledRange[0],
          'stop': ledRange[1],
          'frz': false,
          'rev': wantedLayout == StarLayout.edges &&
              geometry.isEdgeReversed(partIndex, ledRange, wantedFlow),
          ...look,
        });
      }
    }
    final newSegmentCount = newSegments.length;
    for (final segment in segments) {
      if ((segment['id'] as int) >= newSegmentCount) {
        newSegments.add({'id': segment['id'], 'stop': 0}); // stop 0 removes a segment
      }
    }
    paintedColors.clear();
    return postState({'seg': newSegments});
  }

  Future<void> changeFlow(StarFlow wantedFlow) {
    if (layout == StarLayout.edges) {
      // already split into edges: only turn the edges round, so each keeps its own look
      return postState({
        'seg': [
          for (var edge = 0; edge < parts.length; edge++)
            for (final segment in activeSegments)
              if (parts[edge].segmentIds.contains(segment['id']))
                {
                  'id': segment['id'],
                  'rev': geometry.isEdgeReversed(
                    edge,
                    [segment['start'] as int, segment['stop'] as int],
                    wantedFlow,
                  ),
                },
        ],
      });
    }
    if (wantedFlow == StarFlow.around) {
      return postState({
        'seg': [
          for (final segment in activeSegments) {'id': segment['id'], 'rev': false},
        ],
      });
    }
    return applyLayout(StarLayout.edges, wantedFlow);
  }

  // ---------------------------------------------------------------------------
  // Painting
  // ---------------------------------------------------------------------------

  /// Sets single LEDs through WLED's per-segment pixel list. Indexes there count
  /// from the segment's start; in a reversed segment, from its far end.
  // ponytail: assumes segments without grouping, spacing or offset, which is all this app creates.
  Future<void> paintLeds(Map<int, String> ledColors, {String? backgroundHex}) {
    final segmentPatches = <Map<String, dynamic>>[];
    for (final segment in activeSegments) {
      final start = segment['start'] as int;
      final stop = segment['stop'] as int;
      final pixels = <dynamic>[];
      ledColors.forEach((led, hex) {
        if (led >= start && led < stop) {
          pixels..add(segment['rev'] == true ? stop - 1 - led : led - start)..add(hex);
        }
      });
      if (pixels.isEmpty && backgroundHex == null) continue;
      // the first stroke on a running part blacks it out, so a painting never
      // keeps a stray frame of the old effect
      final segmentBackground = backgroundHex ?? (segment['frz'] == true ? null : '000000');
      if (segmentBackground != null) pixels.insertAll(0, [0, stop - start, segmentBackground]);
      segmentPatches.add({'id': segment['id'], 'frz': true, 'i': pixels});
    }
    return postState({'seg': segmentPatches});
  }

  /// One brush touch on [led]. The soft brush gives the neighbours along the strip
  /// a share of the colour, inside the touched part only.
  void paintWithBrush(int led) {
    if (paintedColors[led] == paintHex) return;
    Map<String, dynamic>? brushSegment;
    for (final segment in activeSegments) {
      if (led >= (segment['start'] as int) && led < (segment['stop'] as int)) brushSegment = segment;
    }
    if (brushSegment == null) return;
    final brushStrengths = isSoftBrush
        ? const [(0, 1.0), (-1, 0.5), (1, 0.5), (-2, 0.2), (2, 0.2)]
        : const [(0, 1.0)];
    for (final (ledOffset, strength) in brushStrengths) {
      final brushLed = led + ledOffset;
      if (brushLed < (brushSegment['start'] as int) || brushLed >= (brushSegment['stop'] as int)) continue;
      final mixedHex = mixHexColors(paintedColors[brushLed] ?? '000000', paintHex, strength);
      paintedColors[brushLed] = mixedHex;
      _pendingPaint[brushLed] = mixedHex;
    }
    _sendPendingPaint();
  }

  // One request at a time: the ESP8266 drops connections when a drag floods it.
  Future<void> _sendPendingPaint() async {
    if (_isPaintSending) return;
    _isPaintSending = true;
    while (_pendingPaint.isNotEmpty) {
      final ledColors = Map.of(_pendingPaint);
      _pendingPaint.clear();
      await paintLeds(ledColors);
    }
    _isPaintSending = false;
  }

  Future<void> fillStar() {
    for (var led = 0; led < geometry.ledCount; led++) {
      paintedColors[led] = paintHex;
    }
    return paintLeds({}, backgroundHex: paintHex);
  }

  /// Lets the effects run again.
  Future<void> clearPainting() {
    paintedColors.clear();
    _pendingPaint.clear();
    return postState({
      'seg': [
        for (final segment in activeSegments) {'id': segment['id'], 'frz': false},
      ],
    });
  }

  // What the part files (presets, schedule, gradients, shape, backup) need from the class
  // itself: an extension cannot hold a field or a static method, or call the protected
  // notifyListeners.

  void _notifyListeners() => notifyListeners();

  final List<StarGeometry> _shapeHistory = [];

  /// True for a painted preset saved the old way, with its pixels inside one preset.
  /// WLED often loads those blank; painted looks saved now are playlists and do not.
  static bool isPaintedPreset(Map<String, dynamic> preset) =>
      jsonEncode(preset).contains('"i":');

  // ---------------------------------------------------------------------------
  // Animation frames
  // ---------------------------------------------------------------------------

  /// Shows one animation frame on the star and on the drawing.
  void sendShapeFrame(List<Color> ledColors) {
    liveColors.value = ledColors;
    unawaited(
      _client
          .sendRealtimeFrame([for (final color in ledColors) ...listRgbValues(color)])
          .catchError((_) {}),
    );
  }

  /// Hands the star back to its own effect at once, where it would otherwise hold
  /// the last frame for two seconds. Sent twice: these messages can get lost.
  void endShapeFrames() {
    final blackFrame = List.filled(geometry.ledCount * 3, 0);
    for (var attempt = 0; attempt < 2; attempt++) {
      unawaited(_client.sendRealtimeFrame(blackFrame, holdSeconds: 0).catchError((_) {}));
    }
  }

  /// Realtime frames only cover the whole strip when WLED is not told to keep them
  /// to its main segment. Checked before the first animation of a session.
  Future<void> allowRealtimeOnWholeStar() async {
    try {
      final starConfig = await _client.getJson('/json/cfg') as Map<String, dynamic>;
      final live = (starConfig['if'] as Map)['live'] as Map;
      if (live['rlm'] == true || live['en'] != true) {
        await _client.postConfig({
          'if': {
            'live': {'en': true, 'rlm': false},
          },
        });
      }
    } catch (error) {
      debugPrint('allowRealtimeOnWholeStar: $error');
      // the animation still plays on a whole-star layout
    }
  }
}
