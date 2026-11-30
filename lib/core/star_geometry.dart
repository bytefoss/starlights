import 'dart:math' as math;
import 'dart:ui';

/// Where one LED sits on the star, for the shape animations. Everything is 0 to 1
/// except [x] and [y] (-1 to 1 from the centre, x right, y down) and [point].
class LedPlace {
  const LedPlace({
    required this.x,
    required this.y,
    required this.height,
    required this.across,
    required this.angle,
    required this.radius,
    required this.point,
    required this.wayToTip,
    required this.pointCount,
  });

  final double x;
  final double y;

  /// 0 at the lowest part of the shape, 1 at the top.
  final double height;

  /// 0 at the far left, 1 at the far right.
  final double across;

  /// 0 straight up from the centre, growing clockwise.
  final double angle;

  /// Distance from the centre, 1 at the farthest corner.
  final double radius;

  /// Which point of the star this LED belongs to, 0 being the first.
  final int point;

  /// 0 at an inner corner, 1 at a tip.
  final double wayToTip;

  /// How many points the star has.
  final int pointCount;
}

/// A selectable piece of the star (the whole star, a point, or an edge) and the
/// WLED segments that currently cover it.
class StarPart {
  StarPart(this.name, this.leds);

  final String name;
  final List<int> leds;
  List<int> segmentIds = [];
}

/// How the star is split into parts. [custom] is a split made elsewhere, in WLED's
/// own page say, that matches none of the app's.
enum StarLayout { whole, points, edges, custom }

/// Which way effects run along the edges. [custom] is a mix that matches none of the app's.
enum StarFlow { around, inward, outward, custom }

/// The star as drawn: the path the LED strip follows, as a list of corners, and
/// which LED of the strip sits on each corner.
///
/// Corners are free points in drawing units (-100 to 100, x right, y down), so the
/// path can be a regular star, one with long and short rays, or anything dragged
/// into place, lines through the middle included. Even corners are treated as tips
/// and odd ones as inner corners, which is what the star presets produce.
class StarGeometry {
  StarGeometry(this.ledCount, this.cornerPoints, this.cornerLeds, {this.isClosed = true}) {
    bounds = cornerPoints
        .skip(1)
        .fold(Rect.fromPoints(cornerPoints.first, cornerPoints.first), (box, point) => box.expandToInclude(Rect.fromPoints(point, point)));
    // a flat or single-point shape still needs a box with some size
    if (bounds.width < 1 || bounds.height < 1) bounds = bounds.inflate(1);
    center = cornerPoints.reduce((sum, point) => sum + point) / cornerCount.toDouble();
    final reach = cornerPoints.map((point) => (point - center).distance).reduce(math.max);

    // the strip may run clockwise or anticlockwise
    final forwardGap = (cornerLeds[1] - cornerLeds[0] + ledCount) % ledCount;
    final ledStep = forwardGap <= ledCount / 2 ? 1 : -1;
    ledPositions = List<Offset?>.filled(ledCount, null);
    places = List<LedPlace?>.filled(ledCount, null);
    for (var edge = 0; edge < edgeCount; edge++) {
      final isLastOpenEdge = !isClosed && edge == edgeCount - 1;
      final nextCornerLed = cornerLeds[(edge + 1) % cornerCount];
      final leds = <int>[];
      var led = cornerLeds[edge];
      do {
        leds.add(led);
        led = (led + ledStep + ledCount) % ledCount;
      } while (led != nextCornerLed && leds.length < ledCount);
      // an open path ends on its last corner, so that corner's LED belongs to the last edge
      if (isLastOpenEdge && leds.length < ledCount) leds.add(nextCornerLed);
      final steps = isLastOpenEdge ? math.max(1, leds.length - 1) : leds.length;
      for (var position = 0; position < leds.length; position++) {
        final alongEdge = position / steps;
        final point = Offset.lerp(cornerPoints[edge], cornerPoints[(edge + 1) % cornerCount], alongEdge)!;
        final fromCenter = point - center;
        ledPositions[leds[position]] = point;
        places[leds[position]] = LedPlace(
          x: fromCenter.dx / 100,
          y: fromCenter.dy / 100,
          height: (bounds.bottom - point.dy) / bounds.height,
          across: (point.dx - bounds.left) / bounds.width,
          angle: (math.atan2(fromCenter.dx, -fromCenter.dy) / (2 * math.pi) + 1) % 1,
          radius: reach == 0 ? 0 : fromCenter.distance / reach,
          // edges 2k-1 and 2k meet at tip 2k, which is point k
          point: ((edge + 1) ~/ 2) % pointCount,
          wayToTip: edge.isEven ? 1 - alongEdge : alongEdge,
          pointCount: pointCount,
        );
      }
      edgeLeds.add(leds);
    }
  }

  /// A regular star: [pointCount] tips, evenly spaced corners.
  factory StarGeometry.regular(int ledCount, {int pointCount = 5, double innerRatio = 0.45}) {
    final corners = listStarCorners(List.filled(pointCount, 1.0), innerRatio);
    return StarGeometry(ledCount, corners, guessCornerLeds(ledCount, corners));
  }

  final int ledCount;

  /// The path's corners in drawing order.
  final List<Offset> cornerPoints;

  /// LED index on each corner.
  final List<int> cornerLeds;

  /// True when the strip comes back to its first corner.
  final bool isClosed;

  /// For each edge, its LED indexes in corner-to-corner order.
  final List<List<int>> edgeLeds = [];

  /// The box the drawn shape fills, in drawing units.
  late Rect bounds;

  /// The middle of the shape: the average of its corners.
  late final Offset center;
  late final List<Offset?> ledPositions;
  late final List<LedPlace?> places;

  int get cornerCount => cornerPoints.length;
  int get edgeCount => isClosed ? cornerCount : cornerCount - 1;
  int get pointCount => (cornerCount / 2).ceil();

  /// Points only make sense when every tip has an edge on both sides.
  bool get hasPoints => isClosed && cornerCount.isEven;

  /// How deep the inner corners sit compared with the tips, for the shape slider.
  double get innerRatio {
    var tipReach = 0.0, innerReach = 0.0;
    for (var corner = 0; corner < cornerCount; corner++) {
      final distance = (cornerPoints[corner] - center).distance;
      if (corner.isEven) {
        tipReach = math.max(tipReach, distance);
      } else {
        innerReach += distance / (cornerCount ~/ 2);
      }
    }
    return tipReach == 0 ? 0.45 : (innerReach / tipReach).clamp(0.1, 0.9);
  }

  /// Corners of a star whose tips can differ in length: tip k points
  /// 360° × k / n clockwise from straight up and reaches 100 × tipLengths[k];
  /// the inner corners sit halfway between, at 100 × innerRatio.
  static List<Offset> listStarCorners(List<double> tipLengths, double innerRatio) => [
    for (var corner = 0; corner < tipLengths.length * 2; corner++)
      Offset.fromDirection(
        (-90 + corner * 180 / tipLengths.length) * math.pi / 180,
        corner.isEven ? 100 * tipLengths[corner ~/ 2] : 100 * innerRatio,
      ),
  ];

  /// A first guess at the LED on each corner, used until the corners have been
  /// placed: the strip's LEDs spread evenly along the path, so a long edge gets more
  /// of them than a short one.
  static List<int> guessCornerLeds(int ledCount, List<Offset> cornerPoints, {bool isClosed = true}) {
    final distances = [0.0]; // along the path from the first corner to each corner
    for (var corner = 1; corner < cornerPoints.length; corner++) {
      distances.add(distances.last + (cornerPoints[corner] - cornerPoints[corner - 1]).distance);
    }
    final pathLength = isClosed ? distances.last + (cornerPoints.first - cornerPoints.last).distance : distances.last;
    return [
      for (final distance in distances)
        pathLength == 0
            ? 0
            : isClosed
            ? (distance / pathLength * ledCount).round() % ledCount
            : (distance / pathLength * (ledCount - 1)).round(),
    ];
  }

  List<StarPart> listLayoutParts(StarLayout layout) {
    if (layout == StarLayout.whole) {
      // every LED of the strip, also any the path does not reach
      return [StarPart('Whole star', List.generate(ledCount, (led) => led))];
    }
    if (layout == StarLayout.edges || !hasPoints) {
      return [
        for (var edge = 0; edge < edgeCount; edge++) StarPart('Edge ${edge + 1}', edgeLeds[edge]),
      ];
    }
    // a point is the two edges that meet at an outer tip
    return [
      for (var point = 0; point < pointCount; point++)
        StarPart('Point ${point + 1}', [
          ...edgeLeds[(point * 2 + cornerCount - 1) % cornerCount],
          ...edgeLeds[point * 2],
        ]),
    ];
  }

  /// WLED segments are continuous runs, so a part that wraps past the end of the
  /// strip becomes two ranges. Each range is [start, stop).
  static List<List<int>> listLedRanges(List<int> leds) {
    final sortedLeds = [...leds]..sort();
    final ranges = <List<int>>[];
    for (final led in sortedLeds) {
      if (ranges.isNotEmpty && ranges.last[1] == led) {
        ranges.last[1] = led + 1;
      } else {
        ranges.add([led, led + 1]);
      }
    }
    return ranges;
  }

  /// Symmetry: with the star split into edges, reversing every other edge makes an
  /// effect run from every tip towards the centre (inward) or the other way
  /// (outward), instead of round the outline.
  bool isEdgeReversed(int edge, List<int> ledRange, StarFlow flow) {
    if (flow == StarFlow.around) return false;
    final isStartingAtTip = edge.isEven; // even corners are the outer tips
    final isRunningCornerOrder = (flow == StarFlow.inward) == isStartingAtTip;
    final ledsInRange = edgeLeds[edge]
        .where((led) => led >= ledRange[0] && led < ledRange[1])
        .toList();
    // strip direction along this edge
    final isAscending = ledsInRange.length < 2 || ledsInRange[1] > ledsInRange[0];
    return isRunningCornerOrder != isAscending;
  }
}
