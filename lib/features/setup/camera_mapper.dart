import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../app/theme.dart';
import '../../core/star_geometry.dart';
import '../../data/star.dart';
import '../play/shape_player.dart';

/// Where one LED shows in a camera frame: the middle of the strongest spot that was
/// not there in [darkFrame], taken with every LED off. Both hold one byte a pixel,
/// [rowLength] bytes a row: brightness, or how much of the LED's colour is there.
/// Only pixels inside [within] are looked at, when it is given.
///
/// Null when nothing stands out: the spot must gain [minGain] or more, averaged over
/// three pixels each way so that one noisy pixel cannot win, and must stand well
/// clear of how much the rest of the picture is changing, which is what daylight
/// and a flickering lamp do. Only the single strongest spot counts, so a reflection
/// of the LED in glass or on a shiny wall, which is always weaker, is left out.
Offset? findBrightSpot(
  Uint8List frame,
  Uint8List darkFrame,
  int width,
  int height,
  int rowLength, {
  int minGain = 30,
  Rect? within,
}) {
  final left = math.max(0, within?.left.floor() ?? 0), top = math.max(0, within?.top.floor() ?? 0);
  final right = math.min(width, within?.right.ceil() ?? width), bottom = math.min(height, within?.bottom.ceil() ?? height);
  if (right - left < 3 || bottom - top < 3) return null;

  var strongest = 0, strongestAt = -1;
  for (var y = top + 1; y < bottom - 1; y++) {
    for (var x = left + 1; x < right - 1; x++) {
      var sum = 0;
      for (var at = (y - 1) * rowLength + x - 1; at <= (y + 1) * rowLength + x - 1; at += rowLength) {
        sum += frame[at] - darkFrame[at] + frame[at + 1] - darkFrame[at + 1] + frame[at + 2] - darkFrame[at + 2];
      }
      if (sum > strongest) {
        strongest = sum;
        strongestAt = y * rowLength + x;
      }
    }
  }
  final peak = strongest / 9;
  if (peak < minGain) return null;

  // how much the picture is changing away from the spot: its average gain and how far that spreads
  final peakX = strongestAt % rowLength, peakY = strongestAt ~/ rowLength;
  var count = 0, sum = 0.0, sumOfSquares = 0.0;
  for (var y = top; y < bottom; y += 2) {
    for (var x = left; x < right; x += 2) {
      if ((x - peakX).abs() < 14 && (y - peakY).abs() < 14) continue;
      final gain = math.max(0, frame[y * rowLength + x] - darkFrame[y * rowLength + x]);
      count++;
      sum += gain;
      sumOfSquares += gain * gain;
    }
  }
  if (count > 0) {
    final average = sum / count;
    final spread = math.sqrt(math.max(0, sumOfSquares / count - average * average));
    if ((peak - average) / math.max(1.5, average + spread) < 2.5) return null;
  }

  // the spot is every pixel joined to the peak that gained at least half as much
  final floor = peak / 2;
  final visited = <int>{strongestAt};
  final toVisit = Queue<int>()..add(strongestAt);
  var weight = 0.0, sumX = 0.0, sumY = 0.0;
  while (toVisit.isNotEmpty) {
    final at = toVisit.removeFirst();
    final x = at % rowLength, y = at ~/ rowLength;
    final gain = math.max(1, frame[at] - darkFrame[at]);
    // the stronger pixels count for more, which pulls the middle onto the LED and off its glow
    weight += gain * gain;
    sumX += x * gain * gain;
    sumY += y * gain * gain;
    // a spot this big is the whole picture changing, the light in the room say, not one LED
    if (visited.length > (right - left) * (bottom - top) * 0.03) return null;
    for (final next in [at - 1, at + 1, at - rowLength, at + rowLength]) {
      final nextX = next % rowLength, nextY = next ~/ rowLength;
      if (next < 0 || nextX < left || nextX >= right || nextY < top || nextY >= bottom || (nextX - x).abs() > 1) {
        continue;
      }
      if (frame[next] - darkFrame[next] >= floor && visited.add(next)) toVisit.add(next);
    }
  }
  return Offset(sumX / weight, sumY / weight);
}

/// The outline of a lit star in a photo, as places going clockwise round its middle
/// from straight up: one for each of 240 directions in which light was found.
/// [values] is the brightest of red, green and blue for each pixel, so LEDs of any
/// colour count.
///
/// ponytail: this looks out from the middle, so it follows shapes whose outline is
/// crossed once by any line from the centre: stars of every kind, not a crossed star
/// or a strip that does not close. Tracing the lit pixels as a path is the upgrade.
List<Offset> findOutline(Uint8List values, int width, int height) {
  var brightest = 0;
  for (final value in values) {
    if (value > brightest) brightest = value;
  }
  final floor = math.max(100, brightest * 0.6);
  var count = 0, middleX = 0.0, middleY = 0.0;
  for (var at = 0; at < width * height; at++) {
    if (values[at] < floor) continue;
    count++;
    middleX += at % width;
    middleY += at ~/ width;
  }
  if (count < 30) return [];
  middleX /= count;
  middleY /= count;
  final weights = List.filled(240, 0.0), sumsX = List.filled(240, 0.0), sumsY = List.filled(240, 0.0);
  for (var at = 0; at < width * height; at++) {
    if (values[at] < floor) continue;
    final x = at % width, y = at ~/ width;
    final turn = (math.atan2(x - middleX, middleY - y) / (2 * math.pi) + 1) % 1; // 0 straight up, clockwise
    final slice = (turn * 240).floor() % 240;
    final weight = values[at] - floor + 1;
    weights[slice] += weight;
    sumsX[slice] += x * weight;
    sumsY[slice] += y * weight;
  }
  return [
    for (var slice = 0; slice < 240; slice++)
      if (weights[slice] > 0) Offset(sumsX[slice] / weights[slice], sumsY[slice] / weights[slice]),
  ];
}

enum _Phase { opening, ready, scanning, result, aligning, failed }

// For tuning the scan: a build made with --dart-define=SCAN_DEBUG=true writes what
// each scan saw to the app's own folder on the phone, to be read from a computer.
const _isSavingScans = bool.fromEnvironment('SCAN_DEBUG');

/// Finds the star's shape with the camera: lights the LEDs one after another, sees
/// where each one is, and fits the corners. "Use this shape" applies the result the
/// way a preset is applied, to be saved from Setup; the screen then closes with true.
class CameraMapperScreen extends ConsumerStatefulWidget {
  const CameraMapperScreen({super.key});

  @override
  ConsumerState<CameraMapperScreen> createState() => _CameraMapperScreenState();
}

class _CameraMapperScreenState extends ConsumerState<CameraMapperScreen> {
  // Magenta, found by its colour, not its brightness: a sunlit wall is as bright as an
  // LED but has no colour to speak of, and next to nothing in a room or garden is magenta.
  static const _litColor = Color(0xFFFF00FF);
  static const _darkColor = Color(0xFF000000);

  late final StarController _star = ref.read(starProvider);
  CameraController? _camera;
  Completer<({Uint8List pixels, int width, int height, int rowLength})>? _frameWaiter;
  var _phase = _Phase.opening;
  var _message = '';
  var _isCancelled = false;
  var _scannedCount = 0;
  bool? _wasOn; // to put the star back as it was
  // where the camera saw each LED, the picture turned upright; null for one it did not see
  List<Offset?> _seenPlaces = [];
  Size _pictureSize = Size.zero;
  ({StarGeometry geometry, List<Offset> ledPoints, double fitError})? _mapped;
  // A photo gives the shape but not which LED is where: these two are set by hand after it.
  var _isFromPhoto = false;
  // drawn by the user round the star, as fractions of the picture; null scans all of it
  Rect? _scanBox;
  Offset? _boxStart;
  final _scanNotes = <String, Object>{}; // only filled in a SCAN_DEBUG build
  var _firstLed = 0;
  var _isStripReversed = false;

  @override
  void initState() {
    super.initState();
    unawaited(SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]));
    unawaited(_openCamera());
  }

  @override
  void dispose() {
    _isCancelled = true;
    unawaited(_endScan());
    unawaited(SystemChrome.setPreferredOrientations([]));
    final camera = _camera;
    _camera = null;
    if (camera != null) {
      unawaited(() async {
        try {
          if (camera.value.isStreamingImages) await camera.stopImageStream();
        } catch (error) {
          debugPrint('cameraMapper: $error');
        }
        await camera.dispose();
      }());
    }
    super.dispose();
  }

  Future<void> _openCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) return _fail('This phone has no camera.');
      final backCamera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      // a sharp picture to aim by; the frames are halved before they are searched
      final camera = CameraController(
        backCamera,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await camera.initialize();
      if (!mounted) return unawaited(camera.dispose());
      await camera.startImageStream((image) {
        final waiter = _frameWaiter;
        if (waiter == null) return;
        _frameWaiter = null;
        // The camera gives brightness and, at half the size, two colour planes: blue
        // against yellow and red against green. Their average is how magenta a pixel is,
        // 128 for no colour at all. It is the same whichever of the two a camera puts
        // first, or if it weaves them into one plane. It is a copy, as the camera
        // reuses its buffers.
        final width = image.width ~/ 2, height = image.height ~/ 2;
        final pixels = Uint8List(width * height);
        if (image.planes.length < 2) {
          // no colour from this camera: fall back to brightness
          final brightness = image.planes.first;
          for (var y = 0; y < height; y++) {
            for (var x = 0; x < width; x++) {
              pixels[y * width + x] = brightness.bytes[y * 2 * brightness.bytesPerRow + x * 2];
            }
          }
        } else {
          final first = image.planes[1], second = image.planes.last;
          final step = first.bytesPerPixel ?? 1;
          // a woven plane holds both colours side by side; separate planes hold one each
          final secondShift = image.planes.length == 2 ? 1 : 0;
          for (var y = 0; y < height; y++) {
            for (var x = 0; x < width; x++) {
              final at = y * first.bytesPerRow + x * step;
              if (at + secondShift >= second.bytes.length || at >= first.bytes.length) continue;
              pixels[y * width + x] = (first.bytes[at] + second.bytes[at + secondShift]) >> 1;
            }
          }
        }
        waiter.complete((pixels: pixels, width: width, height: height, rowLength: width));
      });
      setState(() {
        _camera = camera;
        _phase = _Phase.ready;
      });
    } on CameraException catch (error) {
      debugPrint('cameraMapper: ${error.code}');
      _fail(
        error.code.contains('AccessDenied')
            ? 'Camera access was not allowed. Allow it in the phone\'s settings to map the star.'
            : 'The camera could not be opened.',
      );
    } catch (error) {
      debugPrint('cameraMapper: $error');
      _fail('The camera could not be opened.');
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _phase = _Phase.failed;
      _message = message;
    });
  }

  Future<({Uint8List pixels, int width, int height, int rowLength})> _readFrame() {
    final waiter = Completer<({Uint8List pixels, int width, int height, int rowLength})>();
    _frameWaiter = waiter;
    return waiter.future.timeout(const Duration(seconds: 2));
  }

  void _showLeds(int? litLed, {bool isAllLit = false}) => _star.sendShapeFrame([
    for (var led = 0; led < _star.geometry.ledCount; led++) isAllLit || led == litLed ? _litColor : _darkColor,
  ]);

  /// Lights one LED and reads frames until its spot has left [previousSpot], where the
  /// LED before it was, and held still for two frames. A fixed wait would sometimes
  /// read the LED before, when the Wi-Fi or the camera is slow. Null when it never shows.
  Future<Offset?> _findLed(int led, Uint8List darkFrame, Offset? previousSpot, Rect? within) async {
    final started = DateTime.now();
    Offset? lastSpot;
    var frameCount = 0, strongestGain = 0;
    while (DateTime.now().difference(started).inMilliseconds < 900 && !_isCancelled) {
      _showLeds(led); // sent again each time round: a lost packet must not lose the LED
      final frame = await _readFrame();
      if (_isSavingScans) {
        frameCount++;
        for (var at = 0; at < frame.pixels.length; at++) {
          strongestGain = math.max(strongestGain, frame.pixels[at] - darkFrame[at]);
        }
        if (led == 0 || led == _seenPlaces.length ~/ 2) _scanNotes['frame$led'] = frame.pixels;
        _scanNotes['led$led'] =
            'frames=$frameCount ms=${DateTime.now().difference(started).inMilliseconds} gain=$strongestGain';
      }
      // a camera mutes colours, so a magenta LED gains less here than a white one gains in brightness
      final spot = findBrightSpot(
        frame.pixels,
        darkFrame,
        frame.width,
        frame.height,
        frame.rowLength,
        minGain: 12,
        within: within,
      );
      // A spot still where the last LED was is most likely a frame from before the
      // change. But two LEDs can sit together, at a fold in the strip or behind one
      // stretch of diffuser: after a third of a second it is taken as this LED.
      final isWherePreviousWas = previousSpot != null && (spot != null && (spot - previousSpot).distance < 2);
      if (spot == null || (isWherePreviousWas && DateTime.now().difference(started).inMilliseconds < 350)) {
        lastSpot = null;
        continue;
      }
      if (lastSpot != null && (spot - lastSpot).distance < 1.5) return (spot + lastSpot) / 2;
      lastSpot = spot;
    }
    return null;
  }

  Future<void> _scanStar() async {
    final camera = _camera;
    if (camera == null) return;
    final ledCount = _star.geometry.ledCount;
    setState(() {
      _phase = _Phase.scanning;
      _scannedCount = 0;
      _seenPlaces = List.filled(ledCount, null);
      _mapped = null;
      _isFromPhoto = false;
    });
    _isCancelled = false;
    try {
      ref.read(shapePlayerProvider).stopShape();
      unawaited(WakelockPlus.enable());
      _wasOn ??= _star.isOn;
      if (!_star.isOn) await _star.postState({'on': true});
      await _star.allowRealtimeOnWholeStar();
      _star.isLiveViewPaused = true;

      // The picture is made darker than the camera would choose. Daylight behind the star
      // dims, while an LED, a small strong light, keeps its colour and does not wash out to white.
      try {
        await camera.setExposureOffset(math.max(await camera.getMinExposureOffset(), -2));
      } on CameraException catch (error) {
        debugPrint('cameraMapper: ${error.code}');
      }
      // With every LED lit the camera settles on an exposure that suits them; it is
      // then held there, or it would brighten the dark frames and dim the lit ones.
      for (var wait = 0; wait < 4; wait++) {
        _showLeds(null, isAllLit: true);
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
      try {
        await camera.setExposureMode(ExposureMode.locked);
        await camera.setFocusMode(FocusMode.locked);
      } on CameraException catch (error) {
        debugPrint('cameraMapper: ${error.code}'); // a camera that cannot hold them still scans, less surely
      }
      for (var wait = 0; wait < 2; wait++) {
        _showLeds(null);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      await _readFrame();
      final dark = await _readFrame();
      _scanNotes.clear();
      if (_isSavingScans) _scanNotes['frame-1'] = dark.pixels;

      // the camera's picture lies on its side in a phone held upright: turn each spot to match the screen
      final quarterTurns = camera.description.sensorOrientation ~/ 90 % 4;
      final isSideways = quarterTurns.isOdd;
      _pictureSize = Size(
        (isSideways ? dark.height : dark.width).toDouble(),
        (isSideways ? dark.width : dark.height).toDouble(),
      );
      Offset turnUpright(Offset spot) => switch (quarterTurns) {
        1 => Offset(dark.height - 1 - spot.dy, spot.dx),
        2 => Offset(dark.width - 1 - spot.dx, dark.height - 1 - spot.dy),
        3 => Offset(spot.dy, dark.width - 1 - spot.dx),
        _ => spot,
      };

      // the box drawn round the star, as the camera holds the picture: only inside it is searched
      final box = _scanBox;
      Offset turnBack(Offset place) => switch (quarterTurns) {
        1 => Offset(place.dy, dark.height - 1 - place.dx),
        2 => Offset(dark.width - 1 - place.dx, dark.height - 1 - place.dy),
        3 => Offset(dark.width - 1 - place.dy, place.dx),
        _ => place,
      };
      final within = box == null
          ? null
          : Rect.fromPoints(
              turnBack(Offset(box.left * _pictureSize.width, box.top * _pictureSize.height)),
              turnBack(Offset(box.right * _pictureSize.width, box.bottom * _pictureSize.height)),
            );

      final spots = List<Offset?>.filled(ledCount, null);
      var darkPixels = dark.pixels;
      Offset? previousSpot;
      for (var led = 0; led < ledCount && !_isCancelled; led++) {
        // The light in a room drifts: clouds, a lamp, the camera itself. A new dark
        // picture every 30 LEDs keeps each LED judged against how things look now.
        if (led > 0 && led % 30 == 0) {
          for (var wait = 0; wait < 2; wait++) {
            _showLeds(null);
            await Future<void>.delayed(const Duration(milliseconds: 130));
          }
          await _readFrame();
          darkPixels = (await _readFrame()).pixels;
        }
        final spot = await _findLed(led, darkPixels, previousSpot, within);
        spots[led] = spot;
        previousSpot = spot ?? previousSpot;
        if (!mounted) return;
        setState(() {
          _scannedCount = led + 1;
          _seenPlaces[led] = spot == null ? null : turnUpright(spot);
        });
      }
      if (_isCancelled) return;

      // Had the phone moved, the LEDs seen first would no longer be where they were.
      final seenLeds = [
        for (var led = 0; led < ledCount; led++)
          if (spots[led] != null) led,
      ];
      final mapped = StarGeometry.mapLedPositions(_seenPlaces);
      if (mapped == null) {
        return _fail(
          seenLeds.length < ledCount * 0.7
              ? 'Only ${seenLeds.length} of $ledCount LEDs were seen. Get the whole star in the picture, closer if it is small, and dim the room.'
              : 'The LEDs were seen, but no shape could be made of them. Try again with the phone held still.',
        );
      }
      final gaps = [
        for (var index = 1; index < seenLeds.length; index++)
          (spots[seenLeds[index]]! - spots[seenLeds[index - 1]]!).distance,
      ]..sort();
      final spacing = gaps[gaps.length ~/ 2];
      for (final led in [seenLeds.first, seenLeds[seenLeds.length ~/ 3], seenLeds[seenLeds.length * 2 ~/ 3]]) {
        final spotNow = await _findLed(led, darkPixels, previousSpot, within);
        previousSpot = spotNow ?? previousSpot;
        if (spotNow != null && (spotNow - spots[led]!).distance > math.max(3, spacing)) {
          return _fail('The phone moved during the scan. Prop it against something and scan again.');
        }
      }
      // one line for checking a scan from a computer: corner LEDs and how well the shape fits
      debugPrint(
        'cameraMapper: corners=${mapped.geometry.cornerLeds} closed=${mapped.geometry.isClosed} '
        'seen=${seenLeds.length}/$ledCount fit=${mapped.fitError.toStringAsFixed(2)}',
      );
      if (!mounted) return;
      setState(() {
        _mapped = mapped;
        _phase = _Phase.result;
      });
    } on TimeoutException {
      _fail('The camera stopped sending pictures. Close this and try again.');
    } catch (error) {
      debugPrint('cameraMapper: $error');
      _fail('The scan could not finish. Check the star is reachable and try again.');
    } finally {
      await _endScan();
      if (_isSavingScans) unawaited(_saveScanNotes());
    }
  }

  // What the last scan saw: a line for each LED, and the pictures of a few of them
  // as plain grey images (PGM), in the app's own folder on the phone.
  Future<void> _saveScanNotes() async {
    try {
      final folder = await getExternalStorageDirectory();
      if (folder == null) return;
      final mapped = _mapped;
      final lines = [
        'picture=${_pictureSize.width.round()}x${_pictureSize.height.round()} phase=$_phase message=$_message',
        if (mapped != null)
          'corners=${mapped.geometry.cornerLeds} closed=${mapped.geometry.isClosed} fit=${mapped.fitError.toStringAsFixed(2)}',
        for (var led = 0; led < _seenPlaces.length; led++)
          'led=$led place=${_seenPlaces[led]?.dx.toStringAsFixed(1)},${_seenPlaces[led]?.dy.toStringAsFixed(1)} ${_scanNotes['led$led'] ?? ''}',
      ];
      await File('${folder.path}/scan.txt').writeAsString(lines.join('\n'));
      // the picture is sideways as the camera holds it: its long side is the width here
      final width = math.max(_pictureSize.width, _pictureSize.height).round();
      for (final led in [-1, 0, _seenPlaces.length ~/ 2]) {
        final pixels = _scanNotes['frame$led'];
        if (pixels is! Uint8List || width == 0) continue;
        await File('${folder.path}/led$led.pgm').writeAsBytes([
          ...'P5 $width ${pixels.length ~/ width} 255\n'.codeUnits,
          ...pixels,
        ]);
      }
    } catch (error) {
      debugPrint('cameraMapper: $error');
    }
  }

  /// Takes the shape from a photo of the lit star, picked from the phone. The outline
  /// is traced; which LED sits where is then set by hand in the aligning step.
  Future<void> _mapPhoto() async {
    final pickedPath = (await FilePicker.pickFiles(type: FileType.image)).firstOrNull?.path;
    if (pickedPath == null || !mounted) return;
    try {
      // a small copy is enough to trace an outline, and keeps a large photo quick
      final codec = await ui.instantiateImageCodec(await File(pickedPath).readAsBytes(), targetWidth: 480);
      final photo = (await codec.getNextFrame()).image;
      final colors = (await photo.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final values = Uint8List(photo.width * photo.height);
      for (var at = 0; at < values.length; at++) {
        values[at] = math.max(colors.getUint8(at * 4), math.max(colors.getUint8(at * 4 + 1), colors.getUint8(at * 4 + 2)));
      }
      final outline = findOutline(values, photo.width, photo.height);
      final mapped = outline.length < 20
          ? null
          : StarGeometry.mapLedPositions(outline, bendTolerance: photo.width * 0.02);
      photo.dispose();
      if (mapped == null) {
        return _fail('No lit star could be made out in that photo. Use one taken in the dark, with the whole star lit and little else bright in it.');
      }
      debugPrint('cameraMapper: photo corners=${mapped.geometry.cornerCount} fit=${mapped.fitError.toStringAsFixed(2)}');
      if (!mounted) return;
      setState(() {
        _mapped = mapped;
        _isFromPhoto = true;
        _phase = _Phase.result;
      });
    } catch (error) {
      debugPrint('cameraMapper: $error');
      _fail('That photo could not be read.');
    }
  }

  // The LED on each corner of a shape from a photo: the strip's LEDs spread evenly
  // along the path, starting from the LED the user stepped to, in the way it runs.
  List<int> _listPhotoCornerLeds() {
    final shape = _mapped!.geometry;
    final ledCount = _star.geometry.ledCount;
    return [
      for (final led in StarGeometry.guessCornerLeds(ledCount, shape.cornerPoints, isClosed: shape.isClosed))
        ((_isStripReversed ? -led : led) + _firstLed + ledCount * 2) % ledCount,
    ];
  }

  // Lights the LED now set for the first corner, so the user can see it on the star.
  Future<void> _alignPhoto({int? firstLed, bool? isReversed}) async {
    final ledCount = _star.geometry.ledCount;
    setState(() {
      _firstLed = ((firstLed ?? _firstLed) + ledCount) % ledCount;
      _isStripReversed = isReversed ?? _isStripReversed;
      _phase = _Phase.aligning;
    });
    if (!_star.isLiveViewPaused) {
      ref.read(shapePlayerProvider).stopShape();
      _wasOn ??= _star.isOn;
      if (!_star.isOn) await _star.postState({'on': true});
      await _star.allowRealtimeOnWholeStar();
      _star.isLiveViewPaused = true;
    }
    // the first corner's LED white, and the next few along the strip dim, to show the way it runs
    final cornerLeds = _listPhotoCornerLeds();
    final step = _isStripReversed ? -1 : 1;
    _star.sendShapeFrame([
      for (var led = 0; led < ledCount; led++)
        led == cornerLeds.first
            ? _litColor
            : [1, 2, 3].any((ahead) => led == (cornerLeds.first + ahead * step + ledCount) % ledCount)
            ? const Color(0xFF402800)
            : _darkColor,
    ]);
  }

  // Gives the star back to its own effect, and the camera back its own exposure.
  Future<void> _endScan() async {
    unawaited(WakelockPlus.disable());
    if (!_star.isLiveViewPaused) return;
    _star.endShapeFrames();
    _star.isLiveViewPaused = false;
    if (_wasOn == false) unawaited(_star.postState({'on': false}));
    _wasOn = null;
    try {
      await _camera?.setExposureMode(ExposureMode.auto);
      await _camera?.setExposureOffset(0);
      await _camera?.setFocusMode(FocusMode.auto);
    } catch (error) {
      debugPrint('cameraMapper: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final camera = _camera;
    final mapped = _mapped;
    final ledCount = _star.geometry.ledCount;
    final fitWords = mapped == null
        ? ''
        : mapped.fitError < 0.5
        ? 'Good fit'
        : mapped.fitError < 1
        ? 'Fair fit. Check the corners in Setup.'
        : 'Poor fit. Scanning again in a dimmer room, with the phone propped still, should do better.';

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(false),
                icon: const Icon(Icons.close),
                tooltip: 'Close',
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
                child: (_phase == _Phase.result || _phase == _Phase.aligning) && mapped != null
                    ? CustomPaint(
                        painter: _FitPainter(
                          mapped.geometry,
                          mapped.ledPoints,
                          scheme.primary,
                          hasFirstCornerRing: _phase == _Phase.aligning,
                        ),
                      )
                    : camera == null
                    ? Center(
                        child: _phase == _Phase.failed
                            ? Icon(Icons.videocam_off_outlined, size: 48, color: scheme.onSurfaceVariant)
                            : const CircularProgressIndicator(),
                      )
                    : Center(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(Spacing.md),
                          child: AspectRatio(
                            aspectRatio: 1 / camera.value.aspectRatio,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                CameraPreview(camera),
                                // a dot where each LED was seen, as the scan goes
                                CustomPaint(
                                  painter: _SeenPainter(_seenPlaces, _pictureSize, scheme.primary, _scanBox),
                                ),
                                // before a scan, dragging on the picture draws the box to scan inside
                                if (_phase == _Phase.ready)
                                  LayoutBuilder(
                                    builder: (context, picture) => GestureDetector(
                                      onPanStart: (touch) => _boxStart = touch.localPosition,
                                      onPanUpdate: (touch) => setState(() {
                                        final corner = _boxStart ?? touch.localPosition;
                                        final drawn = Rect.fromPoints(corner, touch.localPosition);
                                        _scanBox = Rect.fromLTRB(
                                          (drawn.left / picture.maxWidth).clamp(0, 1),
                                          (drawn.top / picture.maxHeight).clamp(0, 1),
                                          (drawn.right / picture.maxWidth).clamp(0, 1),
                                          (drawn.bottom / picture.maxHeight).clamp(0, 1),
                                        );
                                      }),
                                      // a tap, or a box too small to mean anything, clears it
                                      onPanEnd: (_) => setState(() {
                                        final box = _scanBox;
                                        if (box != null && (box.width < 0.1 || box.height < 0.1)) _scanBox = null;
                                      }),
                                      onTap: () => setState(() => _scanBox = null),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(Spacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: switch (_phase) {
                  _Phase.opening => [
                    Text('Opening the camera', style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
                  ],
                  _Phase.ready => [
                    Text('Map the star with the camera', style: theme.textTheme.titleLarge),
                    const SizedBox(height: Spacing.sm),
                    Text(
                      'Prop the phone so the whole star is in the picture and it cannot move. If a window, a lamp or a screen is in the picture too, drag a box round the star and only that is searched. The LEDs then light magenta one by one, which takes about ${math.max(10, ledCount ~/ 4)} seconds; the picture goes dark while it scans.',
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: Spacing.lg),
                    FilledButton(onPressed: _scanStar, child: const Text('Start')),
                    const SizedBox(height: Spacing.sm),
                    OutlinedButton.icon(
                      onPressed: _mapPhoto,
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('Use a photo instead'),
                    ),
                  ],
                  _Phase.scanning => [
                    Text('LED $_scannedCount of $ledCount', style: theme.textTheme.titleLarge),
                    const SizedBox(height: Spacing.sm),
                    LinearProgressIndicator(value: ledCount == 0 ? null : _scannedCount / ledCount),
                    const SizedBox(height: Spacing.sm),
                    Text(
                      'Keep the phone still.',
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: Spacing.md),
                    OutlinedButton(
                      onPressed: () {
                        _isCancelled = true;
                        setState(() => _phase = _Phase.ready);
                      },
                      child: const Text('Cancel'),
                    ),
                  ],
                  _Phase.result => [
                    Text(
                      '${mapped!.geometry.cornerCount} corners found',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: Spacing.sm),
                    Text(
                      _isFromPhoto
                          ? 'The dots are the star\'s outline in the photo; the line is the shape fitted to them.'
                          : '$fitWords The dots are where the camera saw each LED; the line is the shape fitted to them.',
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: Spacing.lg),
                    FilledButton(
                      onPressed: () {
                        if (_isFromPhoto) {
                          unawaited(_alignPhoto(firstLed: 0, isReversed: false));
                          return;
                        }
                        _star.applyShape(
                          mapped.geometry.cornerPoints,
                          isClosed: mapped.geometry.isClosed,
                          cornerLeds: mapped.geometry.cornerLeds,
                        );
                        Navigator.of(context).pop(true);
                      },
                      child: Text(_isFromPhoto ? 'Next: match the LEDs' : 'Use this shape'),
                    ),
                    const SizedBox(height: Spacing.sm),
                    OutlinedButton(
                      onPressed: () => setState(() => _phase = _Phase.ready),
                      child: Text(_isFromPhoto ? 'Back' : 'Scan again'),
                    ),
                  ],
                  _Phase.aligning => [
                    Text('Match the LEDs', style: theme.textTheme.titleLarge),
                    const SizedBox(height: Spacing.sm),
                    Text(
                      'A photo cannot tell which LED is where. One LED is lit white on your star: step it until it sits on the corner ringed above. The dim LEDs after it should run towards the next corner clockwise; if they run the other way, switch the direction.',
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: Spacing.sm),
                    Row(
                      children: [
                        IconButton.filledTonal(
                          onPressed: () => _alignPhoto(firstLed: _firstLed - 1),
                          icon: const Icon(Icons.remove),
                          tooltip: 'One LED back',
                        ),
                        Expanded(
                          child: Text('LED $_firstLed', style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
                        ),
                        IconButton.filledTonal(
                          onPressed: () => _alignPhoto(firstLed: _firstLed + 1),
                          icon: const Icon(Icons.add),
                          tooltip: 'One LED on',
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('The strip runs the other way'),
                      value: _isStripReversed,
                      onChanged: (isReversed) => _alignPhoto(isReversed: isReversed),
                    ),
                    const SizedBox(height: Spacing.sm),
                    FilledButton(
                      onPressed: () {
                        _star.applyShape(
                          mapped!.geometry.cornerPoints,
                          isClosed: mapped.geometry.isClosed,
                          cornerLeds: _listPhotoCornerLeds(),
                        );
                        Navigator.of(context).pop(true);
                      },
                      child: const Text('Use this shape'),
                    ),
                  ],
                  _Phase.failed => [
                    Text(_message, style: theme.textTheme.bodyLarge),
                    const SizedBox(height: Spacing.lg),
                    if (camera != null)
                      FilledButton(
                        onPressed: () => setState(() => _phase = _Phase.ready),
                        child: const Text('Try again'),
                      ),
                    const SizedBox(height: Spacing.sm),
                    // a photo needs no camera, so it is offered even when the camera could not be opened
                    OutlinedButton.icon(
                      onPressed: _mapPhoto,
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('Use a photo instead'),
                    ),
                  ],
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A dot over the camera's picture for every LED seen so far.
class _SeenPainter extends CustomPainter {
  _SeenPainter(List<Offset?> seenPlaces, this.pictureSize, this.color, this.scanBox) : seenPlaces = [...seenPlaces];

  final List<Offset?> seenPlaces;
  final Size pictureSize;
  final Color color;
  final Rect? scanBox;

  @override
  void paint(Canvas canvas, Size size) {
    final box = scanBox;
    if (box != null) {
      // what is outside the box is dimmed: it is not searched
      final inside = Rect.fromLTRB(
        box.left * size.width,
        box.top * size.height,
        box.right * size.width,
        box.bottom * size.height,
      );
      canvas.drawPath(
        Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), Path()..addRect(inside)),
        Paint()..color = Colors.black54,
      );
      canvas.drawRect(
        inside,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    if (pictureSize.isEmpty) return;
    final dot = Paint()..color = color;
    for (final place in seenPlaces) {
      if (place == null) continue;
      canvas.drawCircle(
        Offset(place.dx / pictureSize.width * size.width, place.dy / pictureSize.height * size.height),
        3,
        dot,
      );
    }
  }

  @override
  bool shouldRepaint(_SeenPainter oldDelegate) => true;
}

/// The result: where the camera saw the LEDs, and the shape fitted to them, one over
/// the other so a bad fit shows.
class _FitPainter extends CustomPainter {
  _FitPainter(this.geometry, this.ledPoints, this.color, {this.hasFirstCornerRing = false});

  final StarGeometry geometry;
  final List<Offset> ledPoints;
  final Color color;

  /// While the LEDs are matched by hand: only the first corner is ringed, in white.
  final bool hasFirstCornerRing;

  @override
  void paint(Canvas canvas, Size size) {
    // drawing units run from -100 to 100 each way; some room is left round them
    final scale = size.shortestSide / 240;
    Offset place(Offset point) => size.center(Offset.zero) + point * scale;
    final outline = Path()..moveTo(place(geometry.cornerPoints.first).dx, place(geometry.cornerPoints.first).dy);
    for (final corner in geometry.cornerPoints.skip(1)) {
      outline.lineTo(place(corner).dx, place(corner).dy);
    }
    if (geometry.isClosed) outline.close();
    canvas.drawPath(
      outline,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
    final seen = Paint()..color = Colors.white;
    for (final point in ledPoints) {
      canvas.drawCircle(place(point), 2.5, seen);
    }
    final cornerMark = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    if (hasFirstCornerRing) {
      canvas.drawCircle(place(geometry.cornerPoints.first), 12, cornerMark..color = Colors.white..strokeWidth = 3);
      return;
    }
    for (final corner in geometry.cornerPoints) {
      canvas.drawCircle(place(corner), 7, cornerMark);
    }
  }

  @override
  bool shouldRepaint(_FitPainter oldDelegate) =>
      oldDelegate.geometry != geometry || oldDelegate.hasFirstCornerRing != hasFirstCornerRing;
}
