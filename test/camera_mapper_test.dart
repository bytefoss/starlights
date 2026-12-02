import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:starlights/core/star_geometry.dart';
import 'package:starlights/features/setup/camera_mapper.dart';

void main() {
  // a 40 by 30 picture, 48 bytes a row as cameras pad them, with the room's own light in it
  const width = 40, height = 30, rowLength = 48;
  Uint8List takeFrame(Map<(int, int), int> lit) {
    final frame = Uint8List(rowLength * height)..fillRange(0, rowLength * height, 30);
    for (var y = 10; y < 14; y++) {
      for (var x = 2; x < 6; x++) {
        frame[y * rowLength + x] = 200; // a lamp, on in every frame
      }
    }
    lit.forEach((at, brightness) => frame[at.$2 * rowLength + at.$1] = brightness);
    return frame;
  }

  final darkFrame = takeFrame({});

  // an LED three pixels across, as it is at the size the app looks at
  Map<(int, int), int> light(int x, int y, int brightness) => {
    for (var dy = -1; dy <= 1; dy++)
      for (var dx = -1; dx <= 1; dx++) (x + dx, y + dy): brightness,
  };

  test('finds the middle of the LED and ignores what was already bright', () {
    final spot = findBrightSpot(takeFrame(light(20, 15, 250)), darkFrame, width, height, rowLength)!;
    expect(spot.dx, closeTo(20, 0.01));
    expect(spot.dy, closeTo(15, 0.01));
  });

  test('takes the LED, not its dimmer reflection', () {
    final frame = takeFrame({...light(30, 5, 250), ...light(8, 25, 120)});
    final spot = findBrightSpot(frame, darkFrame, width, height, rowLength)!;
    expect((spot.dx, spot.dy), (30, 5));
  });

  test('looks only inside the box it is given', () {
    final frame = takeFrame({...light(30, 5, 250), ...light(8, 25, 120)});
    final spot = findBrightSpot(
      frame,
      darkFrame,
      width,
      height,
      rowLength,
      within: const Rect.fromLTRB(0, 15, 20, 30),
    )!;
    expect((spot.dx, spot.dy), (8, 25));
  });

  test('sees nothing in a frame that did not change, or one noisy pixel', () {
    expect(findBrightSpot(darkFrame, darkFrame, width, height, rowLength), isNull);
    expect(findBrightSpot(takeFrame({(20, 15): 255}), darkFrame, width, height, rowLength), isNull);
  });

  test('sees nothing when the whole picture got brighter, as when a cloud passes', () {
    final brighter = Uint8List.fromList([for (final value in takeFrame(light(20, 15, 110))) math.min(255, value + 60)]);
    expect(findBrightSpot(brighter, darkFrame, width, height, rowLength), isNull);
  });

  test('traces a lit star in a photo to its ten corners, top tip first', () {
    // a photo of the star: each LED a small bright square on a dark, slightly noisy picture
    const size = 240;
    final photo = Uint8List(size * size)..fillRange(0, size * size, 12);
    final star = StarGeometry.regular(95);
    for (final place in star.ledPositions) {
      final x = (120 + place!.dx * 0.9).round(), y = (130 + place.dy * 0.9).round();
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          photo[(y + dy) * size + x + dx] = 240;
        }
      }
    }
    final outline = findOutline(photo, size, size);
    expect(outline.length, greaterThan(60));
    final mapped = StarGeometry.mapLedPositions(outline, bendTolerance: size * 0.02)!.geometry;
    expect(mapped.cornerCount, 10);
    expect(mapped.isClosed, true);
    // corner 0 is the top tip, and the corners go clockwise from it
    expect(mapped.cornerPoints.first.dx.abs(), lessThan(8));
    expect(mapped.cornerPoints.first.dy, lessThan(-80));
    expect(mapped.cornerPoints[1].dx, greaterThan(0));
  });

  test('finds no outline in a dark photo', () {
    expect(findOutline(Uint8List(100 * 100), 100, 100), isEmpty);
  });
}
