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

  /// Builds the shape from where a camera saw each LED, in strip order: any units,
  /// x right and y down, null for an LED it did not see. The corners are where the
  /// strip's path bends, each already tied to its LED. Null when too few LEDs were
  /// seen to tell a shape.
  ///
  /// [ledPoints] are the measured places in drawing units, and [fitError] is how far
  /// they sit, on average, from where the fitted shape puts them, in LED spacings.
  ///
  /// [bendTolerance] is how far a stretch of the path may bow and still count as one
  /// straight edge, in the units of [positions]. It defaults to one LED spacing,
  /// which suits LEDs seen one at a time; an outline traced from a photo is rougher
  /// and passes more.
  static ({StarGeometry geometry, List<Offset> ledPoints, double fitError})? mapLedPositions(
    List<Offset?> positions, {
    double? bendTolerance,
  }) {
    final ledCount = positions.length;
    final seenLeds = [
      for (var led = 0; led < ledCount; led++)
        if (positions[led] != null) led,
    ];
    if (seenLeds.length < 6 || seenLeds.length < ledCount * 0.7) return null;

    // an unseen LED sits between its seen neighbours, going round the strip
    final points = List<Offset>.generate(ledCount, (led) {
      if (positions[led] != null) return positions[led]!;
      final before = seenLeds.lastWhere((seen) => seen < led, orElse: () => seenLeds.last);
      final after = seenLeds.firstWhere((seen) => seen > led, orElse: () => seenLeds.first);
      final gap = (after - before + ledCount) % ledCount;
      final along = gap == 0 ? 0.0 : ((led - before + ledCount) % ledCount) / gap;
      return Offset.lerp(positions[before]!, positions[after]!, along)!;
    });

    final gaps = [for (var led = 1; led < ledCount; led++) (points[led] - points[led - 1]).distance]..sort();
    final spacing = math.max(gaps[gaps.length ~/ 2], 1e-6);
    final isClosed = (points.first - points.last).distance < spacing * 2.5;

    // Corners: the LEDs left when every stretch of the path that is straight to
    // within one LED spacing is drawn as one line (Ramer-Douglas-Peucker).
    final cornerSet = <int>{};
    void keepBends(int first, int last) {
      final lineStart = points[first % ledCount], lineEnd = points[last % ledCount];
      final line = lineEnd - lineStart;
      var farthest = -1;
      var farthestDistance = bendTolerance ?? spacing;
      for (var step = first + 1; step < last; step++) {
        final point = points[step % ledCount] - lineStart;
        final distance = line.distance < 1e-9
            ? point.distance
            : (line.dx * point.dy - line.dy * point.dx).abs() / line.distance;
        if (distance > farthestDistance) {
          farthest = step;
          farthestDistance = distance;
        }
      }
      if (farthest < 0) return;
      cornerSet.add(farthest % ledCount);
      keepBends(first, farthest);
      keepBends(farthest, last);
    }

    if (isClosed) {
      // a loop has no ends to start from: the LED farthest from the middle, and the one farthest from it
      final middle = points.reduce((sum, point) => sum + point) / ledCount.toDouble();
      var anchor = 0;
      for (var led = 1; led < ledCount; led++) {
        if ((points[led] - middle).distance > (points[anchor] - middle).distance) anchor = led;
      }
      var opposite = anchor;
      for (var led = 0; led < ledCount; led++) {
        if ((points[led] - points[anchor]).distance > (points[opposite] - points[anchor]).distance) opposite = led;
      }
      final oppositeStep = anchor + (opposite - anchor + ledCount) % ledCount;
      cornerSet.addAll([anchor, opposite]);
      keepBends(anchor, oppositeStep);
      keepBends(oppositeStep, anchor + ledCount);
    } else {
      cornerSet.addAll([0, ledCount - 1]);
      keepBends(0, ledCount - 1);
    }
    var cornerLeds = cornerSet.toList()..sort();
    // Two corners one or two LEDs apart are one corner cut in two, which is what an
    // unseen LED on a tip does: its place, guessed between its neighbours, lies across
    // the tip. They become one corner on the LED between them.
    for (var corner = 0; corner < cornerLeds.length && cornerLeds.length > 3; corner++) {
      final next = (corner + 1) % cornerLeds.length;
      if (!isClosed && next == 0) break;
      final gap = (cornerLeds[next] - cornerLeds[corner] + ledCount) % ledCount;
      if (gap > 2) continue;
      cornerLeds[corner] = (cornerLeds[corner] + gap ~/ 2) % ledCount;
      cornerLeds.removeAt(next);
      corner--;
    }
    cornerLeds.sort();
    if (cornerLeds.length < (isClosed ? 3 : 2)) return null;

    // Each corner is then put where the straight lines through its two edges meet,
    // which is steadier than any single LED's measured place.
    ({Offset middle, Offset direction}) fitEdge(int fromCorner) {
      final first = cornerLeds[fromCorner];
      final length = (cornerLeds[(fromCorner + 1) % cornerLeds.length] - first + ledCount) % ledCount;
      // the corner LEDs themselves sit on the bend, so they are left out when there are enough others
      final inset = length >= 5 ? 1 : 0;
      final edgePoints = [for (var step = inset; step <= length - inset; step++) points[(first + step) % ledCount]];
      final middle = edgePoints.reduce((sum, point) => sum + point) / edgePoints.length.toDouble();
      var spreadX = 0.0, spreadY = 0.0, spreadBoth = 0.0;
      for (final point in edgePoints) {
        final offset = point - middle;
        spreadX += offset.dx * offset.dx;
        spreadY += offset.dy * offset.dy;
        spreadBoth += offset.dx * offset.dy;
      }
      return (middle: middle, direction: Offset.fromDirection(0.5 * math.atan2(2 * spreadBoth, spreadX - spreadY)));
    }

    final edgeLines = [for (var edge = 0; edge < (isClosed ? cornerLeds.length : cornerLeds.length - 1); edge++) fitEdge(edge)];
    final cornerPoints = <Offset>[];
    final refinedLeds = <int>[];
    for (var corner = 0; corner < cornerLeds.length; corner++) {
      final measured = points[cornerLeds[corner]];
      final isPathEnd = !isClosed && (corner == 0 || corner == cornerLeds.length - 1);
      var cornerPoint = measured;
      if (!isPathEnd) {
        final into = edgeLines[(corner - 1 + edgeLines.length) % edgeLines.length];
        final out = edgeLines[corner % edgeLines.length];
        final cross = into.direction.dx * out.direction.dy - into.direction.dy * out.direction.dx;
        if (cross.abs() > 0.05) {
          final between = out.middle - into.middle;
          final along = (between.dx * out.direction.dy - between.dy * out.direction.dx) / cross;
          final meeting = into.middle + into.direction * along;
          // a meeting point far from the measured corner means the fit went wrong: keep the measurement
          if ((meeting - measured).distance < spacing * 2) cornerPoint = meeting;
        }
      }
      var nearestLed = cornerLeds[corner];
      if (!isPathEnd) {
        for (var shift = -2; shift <= 2; shift++) {
          final led = (cornerLeds[corner] + shift + ledCount) % ledCount;
          if ((points[led] - cornerPoint).distance < (points[nearestLed] - cornerPoint).distance) nearestLed = led;
        }
      }
      cornerPoints.add(cornerPoint);
      refinedLeds.add(nearestLed);
    }
    cornerLeds = refinedLeds;
    if (cornerLeds.toSet().length != cornerLeds.length) return null;

    // into drawing units: centred, the longer side reaching 100 each way
    var box = Rect.fromPoints(cornerPoints.first, cornerPoints.first);
    for (final point in cornerPoints) {
      box = box.expandToInclude(Rect.fromPoints(point, point));
    }
    final scale = 100 / math.max(math.max(box.width, box.height) / 2, 1e-6);
    Offset toDrawing(Offset point) => (point - box.center) * scale;
    var drawnCorners = [for (final point in cornerPoints) toDrawing(point)];

    // The app treats even corners as tips. On a closed shape with an even number of
    // corners, start from the topmost of whichever half reaches farther out.
    if (isClosed && cornerLeds.length.isEven) {
      var evenReach = 0.0, oddReach = 0.0;
      for (var corner = 0; corner < drawnCorners.length; corner++) {
        if (corner.isEven) {
          evenReach += drawnCorners[corner].distance;
        } else {
          oddReach += drawnCorners[corner].distance;
        }
      }
      var firstCorner = evenReach >= oddReach ? 0 : 1;
      for (var corner = firstCorner; corner < drawnCorners.length; corner += 2) {
        if (drawnCorners[corner].dy < drawnCorners[firstCorner].dy) firstCorner = corner;
      }
      drawnCorners = [...drawnCorners.skip(firstCorner), ...drawnCorners.take(firstCorner)];
      cornerLeds = [...cornerLeds.skip(firstCorner), ...cornerLeds.take(firstCorner)];
    }

    final geometry = StarGeometry(ledCount, drawnCorners, cornerLeds, isClosed: isClosed);
    final ledPoints = [for (final point in points) toDrawing(point)];
    var fitError = 0.0;
    for (final led in seenLeds) {
      fitError += ((geometry.ledPositions[led] ?? ledPoints[led]) - ledPoints[led]).distance;
    }
    return (geometry: geometry, ledPoints: ledPoints, fitError: fitError / seenLeds.length / (spacing * scale));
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
