part of 'star.dart';

/// Gradients (WLED custom palettes).
extension StarGradients on StarController {
  /// One of the star's palettes as 32 colours in order along it, for the app's own
  /// animations to draw with. Null when the star does not say.
  Future<List<Color>?> loadPaletteColors(int paletteId) async {
    try {
      // (position 0-255, colour) pairs along the palette
      final stops = <(int, Color)>[];
      if (paletteId >= _paletteNames.length) {
        // one of the star's own gradients: number N has palette number 200 - N
        for (final stop in await loadGradient(200 - paletteId)) {
          stops.add((stop.position, readHexColor(stop.hex)));
        }
      } else {
        // WLED lists palette colours a few to a page; the first page tells how many
        var page = (await _client.getJson('/json/palx?page=0') as Map)['p'] as Map;
        if (!page.containsKey('$paletteId')) {
          page = (await _client.getJson('/json/palx?page=${paletteId ~/ page.length}') as Map)['p'] as Map;
        }
        final entries = page['$paletteId'] as List;
        final random = math.Random();
        for (var index = 0; index < entries.length; index++) {
          final entry = entries[index];
          if (entry is List) {
            stops.add(((entry[0] as num).toInt(), readRgbColor(entry.sublist(1))));
            continue;
          }
          // by name: c1 to c3 are the part's own colours, r is any colour
          final color = entry == 'r'
              ? HSVColor.fromAHSV(1, random.nextDouble() * 360, 1, 1).toColor()
              : readHexColor(segmentColors[int.parse('$entry'.substring(1)) - 1]);
          stops.add((entries.length == 1 ? 0 : index * 255 ~/ (entries.length - 1), color));
        }
      }
      if (stops.isEmpty) return null;
      return [
        for (var sample = 0; sample < 32; sample++)
          () {
            final position = sample * 255 / 31;
            var next = stops.indexWhere((stop) => stop.$1 >= position);
            if (next < 0) return stops.last.$2;
            if (next == 0) return stops.first.$2;
            final before = stops[next - 1];
            final after = stops[next];
            return Color.lerp(before.$2, after.$2, (position - before.$1) / math.max(1, after.$1 - before.$1))!;
          }(),
      ];
    } catch (error) {
      debugPrint('loadPaletteColors: $error');
      return null;
    }
  }

  Future<List<GradientStop>> loadGradient(int paletteIndex) async {
    if (paletteIndex < customPaletteCount) {
      try {
        final file = await _client.getJson('/palette$paletteIndex.json') as Map<String, dynamic>;
        final palette = file['palette'] as List; // [position, red, green, blue, ...]
        return [
          for (var entry = 0; entry + 3 < palette.length; entry += 4)
            GradientStop(
              palette[entry] as int,
              formatHexColor(readRgbColor(palette.sublist(entry + 1, entry + 4))),
            ),
        ];
      } catch (error) {
        debugPrint('loadGradient: $error');
        // fall through to a fresh gradient
      }
    }
    return [GradientStop(0, 'ffb464'), GradientStop(255, 'ff3c00')];
  }

  /// Removes the last gradient. Only the last: WLED numbers them in order, so taking
  /// one out of the middle would renumber the rest under any preset that uses them.
  Future<bool> deleteLastGradient() async {
    if (customPaletteCount == 0) return false;
    await postState({'rmcpal': customPaletteCount - 1});
    try {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      final starInfo = await _client.getJson('/json/info') as Map<String, dynamic>;
      customPaletteCount = (starInfo['cpalcount'] as num).toInt();
    } catch (error) {
      debugPrint('deleteLastGradient: $error');
      return false;
    }
    _listPalettes();
    _notifyListeners();
    return true;
  }

  /// Stores the gradient as a custom palette and puts it on the selected parts.
  Future<bool> saveGradient(
    int paletteIndex,
    List<GradientStop> stops, {
    required bool isShownStill,
  }) async {
    final palette = [
      for (final stop in stops) ...[stop.position, ...listRgbValues(readHexColor(stop.hex))],
    ];
    try {
      await _client.uploadFile('palette$paletteIndex.json', jsonEncode({'palette': palette}));
      // the star reloads its palettes a moment after the upload, and refuses a
      // palette number it does not know yet
      for (var attempt = 0; attempt < 8; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        final starInfo = await _client.getJson('/json/info') as Map<String, dynamic>;
        customPaletteCount = (starInfo['cpalcount'] as num).toInt();
        if (customPaletteCount > paletteIndex) break;
      }
    } catch (error) {
      debugPrint('saveGradient: $error');
      return false;
    }
    _listPalettes();
    // "Palette" (effect 65) with its animation off and size 112 lays the palette once along each part
    await changeTargetSegments({
      'pal': 200 - paletteIndex,
      if (isShownStill) ...{'fx': 65, 'sx': 0, 'ix': 112, 'c1': 0, 'o1': false, 'o2': false},
    });
    return true;
  }
}

/// Corner setup: the shape of the star and which LED sits on each corner.
extension StarShape on StarController {
  bool get canUndoShape => _shapeHistory.isNotEmpty;

  /// Notes the shape as it is, so the next change can be undone. Called by itself for
  /// every change except a drag, which notes the shape once when the finger goes down.
  void rememberShape() {
    _shapeHistory.add(geometry);
    if (_shapeHistory.length > 40) _shapeHistory.removeAt(0);
  }

  void undoShape() {
    if (_shapeHistory.isEmpty) return;
    geometry = _shapeHistory.removeLast();
    if (calibrationCorner != null && calibrationCorner! >= geometry.cornerCount) calibrationCorner = 0;
    _applyStarState(state);
    _notifyListeners();
  }

  /// Makes the shape the same on both sides: the right half, going clockwise from the
  /// first corner, is copied across to the left. For closed paths.
  void mirrorShape() {
    final cornerCount = geometry.cornerCount;
    final mirrored = [...geometry.cornerPoints];
    mirrored[0] = Offset(0, mirrored[0].dy);
    for (var corner = 1; corner * 2 <= cornerCount; corner++) {
      final master = geometry.cornerPoints[corner];
      // the corner straight across from the first one sits on the centre line
      mirrored[corner] = corner * 2 == cornerCount ? Offset(0, master.dy) : master;
      mirrored[cornerCount - corner] = Offset(-mirrored[corner].dx, master.dy);
    }
    _reshapeStar(mirrored, geometry.cornerLeds);
  }

  // Every change to the shape goes through here. Kept on the star by [saveCalibration].
  void _reshapeStar(List<Offset> cornerPoints, List<int> cornerLeds, {bool? isClosed, bool isUndoable = true}) {
    if (isUndoable) rememberShape();
    geometry = StarGeometry(geometry.ledCount, cornerPoints, cornerLeds, isClosed: isClosed ?? geometry.isClosed);
    hasUnsavedShape = true;
    _applyStarState(state);
    _notifyListeners();
  }

  /// Replaces the shape with a new set of corners, as the shape presets do. Without
  /// [cornerLeds], which the camera mapper measures, the LED on each corner is kept
  /// when the number of corners is unchanged, and spread evenly again when it is not.
  void applyShape(List<Offset> cornerPoints, {bool isClosed = true, List<int>? cornerLeds}) => _reshapeStar(
    cornerPoints,
    cornerLeds ??
        (cornerPoints.length == geometry.cornerCount
            ? geometry.cornerLeds
            : StarGeometry.guessCornerLeds(geometry.ledCount, cornerPoints, isClosed: isClosed)),
    isClosed: isClosed,
  );

  /// Drags one corner to a new place on the drawing.
  void moveCorner(int corner, Offset point) => _reshapeStar(
    [...geometry.cornerPoints]..[corner] = Offset(point.dx.clamp(-100, 100), point.dy.clamp(-100, 100)),
    geometry.cornerLeds,
    isUndoable: false, // a drag is one step back, noted when it starts
  );

  /// Adds a corner halfway along the edge that leaves [corner], on the LED that
  /// sits there. Answers the new corner's index, or null on the open end of a path.
  int? addCornerAfter(int corner) {
    if (corner >= geometry.edgeCount) return null;
    final edgeLeds = geometry.edgeLeds[corner];
    final nextCorner = (corner + 1) % geometry.cornerCount;
    _reshapeStar(
      [...geometry.cornerPoints]..insert(
        corner + 1,
        Offset.lerp(geometry.cornerPoints[corner], geometry.cornerPoints[nextCorner], 0.5)!,
      ),
      [...geometry.cornerLeds]..insert(corner + 1, edgeLeds[edgeLeds.length ~/ 2]),
    );
    return corner + 1;
  }

  /// Removes a corner. A path keeps at least three corners.
  bool removeCorner(int corner) {
    if (geometry.cornerCount <= 3) return false;
    _reshapeStar([...geometry.cornerPoints]..removeAt(corner), [...geometry.cornerLeds]..removeAt(corner));
    return true;
  }

  /// Whether the strip comes back to its first corner or just ends.
  void setPathClosed({required bool isClosed}) =>
      _reshapeStar(geometry.cornerPoints, geometry.cornerLeds, isClosed: isClosed);

  /// Lights the corner LEDs dimly and the chosen one white, on a dark star.
  Future<void> showCalibrationLeds(int selectedCorner) {
    calibrationCorner = selectedCorner;
    return paintLeds({
      for (final cornerLed in geometry.cornerLeds) cornerLed: '553300',
      geometry.cornerLeds[selectedCorner]: 'ffffff',
    }, backgroundHex: '000000');
  }

  Future<void> endCalibration() {
    calibrationCorner = null;
    _notifyListeners();
    return clearPainting();
  }

  Future<void> stepCalibrationLed(int selectedCorner, int ledStep) {
    final cornerLeds = [...geometry.cornerLeds];
    cornerLeds[selectedCorner] =
        (cornerLeds[selectedCorner] + ledStep + geometry.ledCount) % geometry.ledCount;
    _reshapeStar(geometry.cornerPoints, cornerLeds);
    return showCalibrationLeds(selectedCorner);
  }

  Future<bool> saveCalibration() async {
    try {
      await _client.uploadFile(
        'star.json',
        jsonEncode({
          // corner positions to one decimal: the drawing is 200 units across
          'corners': [
            for (final point in geometry.cornerPoints)
              [(point.dx * 10).round() / 10, (point.dy * 10).round() / 10],
          ],
          'closed': geometry.isClosed,
          'cornerLeds': geometry.cornerLeds,
        }),
      );
      hasSavedSetup = true;
      hasUnsavedShape = false;
      _notifyListeners();
      return true;
    } catch (error) {
      debugPrint('saveCalibration: $error');
      return false;
    }
  }
}

/// Backup of everything a person set up on the star.
extension StarBackup on StarController {
  /// Everything a person set up on the star, as one piece of JSON text: presets and
  /// playlists, gradients, the schedule, the startup preset and the shape. Null when
  /// the star could not be read.
  Future<String?> exportBackup() async {
    try {
      final starConfig = await _client.getJson('/json/cfg') as Map<String, dynamic>;
      String? setupText;
      try {
        setupText = await _client.getText('/star.json');
      } catch (error) {
        debugPrint('exportBackup: $error');
        // a star that was never set up has no shape to back up
      }
      return jsonEncode({
        'app': 'star',
        'version': 1,
        'name': starName,
        'ledCount': geometry.ledCount,
        'presets': await _client.getText('/presets.json'),
        'gradients': [
          for (var paletteIndex = 0; paletteIndex < customPaletteCount; paletteIndex++)
            await _client.getText('/palette$paletteIndex.json'),
        ],
        'timers': starConfig['timers'],
        'bootPreset': (starConfig['def'] as Map)['ps'],
        'setup': setupText,
      });
    } catch (error) {
      debugPrint('exportBackup: $error');
      return null;
    }
  }

  /// Puts a backup onto the connected star, replacing its presets, gradients,
  /// schedule, startup preset and shape. Answers a message when it cannot.
  Future<String?> restoreBackup(String backupText) async {
    final Map<String, dynamic> backup;
    try {
      backup = jsonDecode(backupText) as Map<String, dynamic>;
      if (backup['app'] != 'star' || backup['presets'] is! String) throw const FormatException();
    } catch (error) {
      debugPrint('restoreBackup: $error');
      return 'That file is not a Star backup';
    }
    try {
      final gradients = (backup['gradients'] as List?)?.cast<String>() ?? const <String>[];
      for (var paletteIndex = 0; paletteIndex < gradients.length; paletteIndex++) {
        await _client.uploadFile('palette$paletteIndex.json', gradients[paletteIndex]);
      }
      await _client.uploadFile('presets.json', backup['presets'] as String);
      // a shape made for a different number of LEDs would put corners on LEDs that are not there
      if (backup['setup'] is String && backup['ledCount'] == geometry.ledCount) {
        await _client.uploadFile('star.json', backup['setup'] as String);
      }
      await _client.postConfig({
        if (backup['timers'] is Map) 'timers': backup['timers'],
        if (backup['bootPreset'] is num) 'def': {'ps': backup['bootPreset']},
      });
    } catch (error) {
      debugPrint('restoreBackup: $error');
      return 'Could not write the backup to the star';
    }
    await loadStar();
    await loadPresets();
    return null;
  }
}
