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
}
