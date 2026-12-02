import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:starlights/core/star_geometry.dart';

void main() {
  // the corner setup measured on the real star: the strip starts just after the top tip
  final geometry = StarGeometry(
    95,
    StarGeometry.listStarCorners(List.filled(5, 1.0), 0.45),
    [94, 8, 18, 27, 37, 46, 56, 65, 75, 84],
  );

  test('every LED is placed on exactly one edge', () {
    final placedLeds = geometry.edgeLeds.expand((leds) => leds).toList()..sort();
    expect(placedLeds, List.generate(95, (led) => led));
    expect(geometry.edgeLeds.first, [94, 0, 1, 2, 3, 4, 5, 6, 7]);
  });

  test('a part that wraps past the end of the strip becomes two ranges', () {
    expect(StarGeometry.listLedRanges(geometry.edgeLeds.first), [
      [0, 8],
      [94, 95],
    ]);
    expect(StarGeometry.listLedRanges(geometry.listLayoutParts(StarLayout.whole).single.leds), [
      [0, 95],
    ]);
  });

  test('inward and outward reverse opposite edges', () {
    // edge 0 runs from the top tip to an inner corner, edge 1 from that corner to a tip
    expect(geometry.isEdgeReversed(0, [0, 8], StarFlow.inward), false);
    expect(geometry.isEdgeReversed(1, [8, 18], StarFlow.inward), true);
    expect(geometry.isEdgeReversed(0, [0, 8], StarFlow.outward), true);
    expect(geometry.isEdgeReversed(1, [8, 18], StarFlow.outward), false);
    expect(geometry.isEdgeReversed(1, [8, 18], StarFlow.around), false);
  });

  test('a regular star knows its points, tips and inner depth', () {
    final sixPoints = StarGeometry.regular(120, pointCount: 6, innerRatio: 0.6);
    expect(sixPoints.cornerCount, 12);
    expect(sixPoints.listLayoutParts(StarLayout.points).length, 6);
    expect(sixPoints.listLayoutParts(StarLayout.edges).length, 12);
    expect(sixPoints.innerRatio, closeTo(0.6, 0.001));
    // the top tip is the top of the box, and belongs to point 0 at its very tip
    final topPlace = sixPoints.places[sixPoints.cornerLeds.first]!;
    expect(topPlace.height, closeTo(1, 0.001));
    expect(topPlace.point, 0);
    expect(topPlace.wayToTip, closeTo(1, 0.001));
    expect(topPlace.radius, closeTo(1, 0.001));
    expect(sixPoints.places.every((place) => place != null && place.pointCount == 6), true);
  });

  test('tips can differ in length', () {
    // the Christmas star: tall top and bottom, shorter sides
    final corners = StarGeometry.listStarCorners(const [1, 0.5, 0.7, 0.5, 1, 0.5, 0.7, 0.5], 0.2);
    final bethlehem = StarGeometry(96, corners, StarGeometry.guessCornerLeds(96, corners));
    expect(bethlehem.bounds.height, closeTo(200, 0.01));
    expect(bethlehem.bounds.width, closeTo(140, 0.01));
    expect(bethlehem.pointCount, 8);
    // LEDs are spread by length: the edge down from the tall top tip holds more than a stubby diagonal's
    expect(bethlehem.edgeLeds[0].length, greaterThan(bethlehem.edgeLeds[2].length));
    expect(bethlehem.edgeLeds.expand((leds) => leds).toList()..sort(), List.generate(96, (led) => led));
  });

  test('an open path places its last LED on its last corner', () {
    // three corners in a line that does not come back: 0 --- 5 --- 10
    final open = StarGeometry(11, const [Offset(-100, 0), Offset(0, 0), Offset(100, 0)], [0, 5, 10], isClosed: false);
    expect(open.edgeCount, 2);
    expect(open.hasPoints, false);
    expect(open.edgeLeds, [
      [0, 1, 2, 3, 4],
      [5, 6, 7, 8, 9, 10],
    ]);
    expect(open.ledPositions[10], const Offset(100, 0));
    expect(open.ledPositions[5], const Offset(0, 0));
    expect(open.listLayoutParts(StarLayout.points).length, 2); // falls back to edges
  });

  group('a shape mapped from where a camera saw each LED', () {
    // what a camera would report for a known shape: its LEDs somewhere in the picture,
    // each a little off, a few not seen at all
    List<Offset?> photograph(StarGeometry shape, {List<int> unseen = const []}) {
      final random = math.Random(7);
      final spacing = (shape.ledPositions[1]! - shape.ledPositions[0]!).distance * 1.3;
      return [
        for (var led = 0; led < shape.ledCount; led++)
          unseen.contains(led)
              ? null
              : shape.ledPositions[led]! * 1.3 +
                    const Offset(160, 120) +
                    Offset(random.nextDouble() - 0.5, random.nextDouble() - 0.5) * (spacing * 0.5),
      ];
    }

    void expectSameCorners(StarGeometry mapped, StarGeometry original) {
      expect(mapped.cornerCount, original.cornerCount);
      for (final cornerLed in original.cornerLeds) {
        final nearest = mapped.cornerLeds
            .map((led) => math.min((led - cornerLed).abs(), mapped.ledCount - (led - cornerLed).abs()))
            .reduce(math.min);
        expect(nearest, lessThanOrEqualTo(1), reason: 'no mapped corner within one LED of $cornerLed');
      }
    }

    test('finds the real star\'s ten corners on the LEDs matched by hand', () {
      final mapped = StarGeometry.mapLedPositions(photograph(geometry, unseen: [30, 31, 70]))!;
      expectSameCorners(mapped.geometry, geometry);
      expect(mapped.geometry.isClosed, true);
      expect(mapped.fitError, lessThan(0.6));
      // the top tip comes first, as the app expects of corner 0
      expect(mapped.geometry.cornerLeds.first, anyOf(93, 94, 0));
    });

    test('keeps a tip as one corner when the LED on it was not seen', () {
      // LED 94 sits on the top tip of the real star and hides from the camera; 46 is another tip
      for (final unseen in [[94], [46], [94, 46, 18]]) {
        final mapped = StarGeometry.mapLedPositions(photograph(geometry, unseen: unseen))!;
        expectSameCorners(mapped.geometry, geometry);
      }
    });

    test('finds the eight rays of a Bethlehem star', () {
      final corners = StarGeometry.listStarCorners(const [1, 0.5, 0.7, 0.5, 1, 0.5, 0.7, 0.5], 0.25);
      final bethlehem = StarGeometry(160, corners, StarGeometry.guessCornerLeds(160, corners));
      expectSameCorners(StarGeometry.mapLedPositions(photograph(bethlehem))!.geometry, bethlehem);
    });

    test('keeps a path that does not come back to its start open', () {
      const corners = [Offset(-100, 60), Offset(-30, -60), Offset(30, 60), Offset(100, -60)];
      final zigzag = StarGeometry(
        60,
        corners,
        StarGeometry.guessCornerLeds(60, corners, isClosed: false),
        isClosed: false,
      );
      final mapped = StarGeometry.mapLedPositions(photograph(zigzag))!.geometry;
      expect(mapped.isClosed, false);
      expectSameCorners(mapped, zigzag);
    });

    test('gives nothing when too few LEDs were seen', () {
      final mostlyUnseen = photograph(geometry, unseen: List.generate(60, (led) => led));
      expect(StarGeometry.mapLedPositions(mostlyUnseen), isNull);
    });
  });
}
