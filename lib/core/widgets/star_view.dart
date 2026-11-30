import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../star_geometry.dart';

/// The live drawing of the star: one glowing dot per LED in the star's real colours,
/// over a soft halo of whatever colour the star is showing right now.
///
/// Normally touches are reported as the nearest LED. While the shape is being
/// edited ([isEditing]) the path and its corners are drawn too, and touches pick
/// and drag corners.
class StarView extends StatelessWidget {
  const StarView({
    super.key,
    required this.geometry,
    required this.liveColors,
    required this.accentColor,
    this.highlightedLeds = const [],
    this.ringedCorner,
    this.onLedTouched,
    this.isEditing = false,
    this.hasGlow = true,
    this.hasDots = true,
    this.glowStrength = 1,
    this.ledSize = 1,
    this.hasNumbers = false,
    this.onCornerPicked,
    this.onCornerMoved,
    this.onTouchEnded,
  });

  final StarGeometry geometry;
  final ValueListenable<List<Color>> liveColors;

  /// The theme's primary colour, for the selection band and the corner marks.
  final Color accentColor;

  /// Runs of LEDs to mark as selected, each drawn as a soft band.
  final List<List<int>> highlightedLeds;

  /// The selected corner, ringed.
  final int? ringedCorner;

  /// Called with the LED under the finger; `isFirstTouch` is false while dragging.
  final void Function(int led, {required bool isFirstTouch})? onLedTouched;

  final bool isEditing;

  /// The soft glow round every LED and the halo behind the star. Without it the
  /// star is plain dots, which is also the cheapest to draw.
  final bool hasGlow;

  /// Each LED as its own dot. Without them the strip is drawn as one smooth line,
  /// each LED's colour running into the next.
  final bool hasDots;

  /// How strong the glow is, 1 being the usual, and how big each LED is drawn.
  final double glowStrength;
  final double ledSize;

  /// While editing: the number of every fifth LED and of each corner's LED, beside it.
  final bool hasNumbers;

  /// While editing: a touch landed on this corner, at this place in drawing units.
  final void Function(int corner, Offset touched)? onCornerPicked;

  /// While editing: the finger moved to this place, in drawing units.
  final ValueChanged<Offset>? onCornerMoved;
  final VoidCallback? onTouchEnded;

  void _reportTouch(Offset localPosition, Size size, {required bool isFirstTouch}) {
    final frame = _StarPainter.getFrame(geometry, isEditing);
    // the same mapping the painter uses: the frame centred in the widget
    final touched = (localPosition - size.center(Offset.zero)) / _StarPainter.getScale(size, frame) + frame.center;
    if (isEditing) {
      if (!isFirstTouch) {
        onCornerMoved?.call(touched);
        return;
      }
      var nearestCorner = -1;
      var nearestDistance = 22.0; // a finger is wider than a corner mark
      for (var corner = 0; corner < geometry.cornerCount; corner++) {
        final distance = (touched - geometry.cornerPoints[corner]).distance;
        if (distance < nearestDistance) {
          nearestDistance = distance;
          nearestCorner = corner;
        }
      }
      if (nearestCorner >= 0) onCornerPicked?.call(nearestCorner, touched);
      return;
    }
    var nearestLed = -1;
    var nearestDistance = 18.0; // ignore touches further than this from the outline
    for (var led = 0; led < geometry.ledCount; led++) {
      final position = geometry.ledPositions[led];
      if (position == null) continue;
      final distance = (touched - position).distance;
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearestLed = led;
      }
    }
    if (nearestLed >= 0) onLedTouched?.call(nearestLed, isFirstTouch: isFirstTouch);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanDown: (details) => _reportTouch(details.localPosition, size, isFirstTouch: true),
        onPanUpdate: (details) => _reportTouch(details.localPosition, size, isFirstTouch: false),
        onPanEnd: (_) => onTouchEnded?.call(),
        onPanCancel: () => onTouchEnded?.call(),
        child: Semantics(
          label: isEditing ? 'The star\'s shape. Drag a corner to move it.' : 'Live view of the star',
          image: true,
          child: CustomPaint(
            size: size,
            painter: _StarPainter(
              geometry,
              liveColors,
              accentColor,
              highlightedLeds,
              ringedCorner,
              isEditing,
              hasGlow,
              hasDots,
              glowStrength,
              ledSize,
              hasNumbers,
            ),
          ),
        ),
      );
    },
  );
}

class _StarPainter extends CustomPainter {
  _StarPainter(
    this.geometry,
    this.liveColors,
    this.accentColor,
    this.highlightedLeds,
    this.ringedCorner,
    this.isEditing,
    this.hasGlow,
    this.hasDots,
    this.glowStrength,
    this.ledSize,
    this.hasNumbers,
  ) : super(repaint: liveColors);

  final StarGeometry geometry;
  final ValueListenable<List<Color>> liveColors;
  final Color accentColor;
  final List<List<int>> highlightedLeds;
  final int? ringedCorner;
  final bool isEditing;
  final bool hasGlow;
  final bool hasDots;
  final double glowStrength;
  final double ledSize;
  final bool hasNumbers;

  /// What the drawing is fitted to: the star's own box, or while editing the whole
  /// drawing area, so the star does not resize under the finger that is reshaping it.
  static Rect getFrame(StarGeometry geometry, bool isEditing) =>
      isEditing ? const Rect.fromLTRB(-100, -100, 100, 100) : geometry.bounds;

  /// Fits the frame in the widget, with room round it for the glow.
  static double getScale(Size size, Rect frame) {
    final widthScale = size.width / (frame.width + 36);
    final heightScale = size.height / (frame.height + 31);
    return widthScale < heightScale ? widthScale : heightScale;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final frame = getFrame(geometry, isEditing);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(getScale(size, frame));
    canvas.translate(-frame.center.dx, -frame.center.dy);
    final colors = liveColors.value;

    // The halo: the star lights the dark around it in its own average colour.
    var redTotal = 0, greenTotal = 0, blueTotal = 0;
    for (final color in colors) {
      final argb = color.toARGB32();
      redTotal += (argb >> 16) & 0xFF;
      greenTotal += (argb >> 8) & 0xFF;
      blueTotal += argb & 0xFF;
    }
    if (hasGlow && colors.isNotEmpty && redTotal + greenTotal + blueTotal > 0) {
      final brightest = [redTotal, greenTotal, blueTotal].reduce((a, b) => a > b ? a : b);
      final halo = Color.fromARGB(255, redTotal * 255 ~/ brightest, greenTotal * 255 ~/ brightest, blueTotal * 255 ~/ brightest);
      // a brighter star throws a stronger halo
      final strength = ((brightest / colors.length / 255).clamp(0.0, 1.0) * 0.34 * glowStrength).clamp(0.0, 0.7);
      canvas.drawCircle(
        geometry.bounds.center,
        150,
        Paint()
          ..shader = RadialGradient(
            colors: [halo.withValues(alpha: strength), halo.withValues(alpha: strength * 0.35), halo.withValues(alpha: 0)],
            stops: const [0, 0.55, 1],
          ).createShader(Rect.fromCircle(center: geometry.bounds.center, radius: 150)),
      );
    }

    for (final leds in highlightedLeds) {
      final band = Path();
      var isStarted = false;
      for (final led in leds) {
        final position = geometry.ledPositions[led];
        if (position == null) continue;
        if (isStarted) {
          band.lineTo(position.dx, position.dy);
        } else {
          band.moveTo(position.dx, position.dy);
          isStarted = true;
        }
      }
      canvas.drawPath(
        band,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 17
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = accentColor.withValues(alpha: 0.4),
      );
    }

    if (isEditing) {
      // the path the strip follows, so the shape reads even where LEDs are dark
      final path = Path()..addPolygon(geometry.cornerPoints, geometry.isClosed);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = accentColor.withValues(alpha: 0.5),
      );
    }

    // lift dark LEDs slightly so the outline stays visible
    Color getShownColor(int led) {
      final argb = (led < colors.length ? colors[led] : const Color(0xFF000000)).toARGB32();
      final red = (argb >> 16) & 0xFF, green = (argb >> 8) & 0xFF, blue = argb & 0xFF;
      return Color.fromARGB(255, red < 34 ? 34 : red, green < 34 ? 34 : green, blue < 34 ? 34 : blue);
    }

    bool isLit(int led) {
      if (led >= colors.length) return false;
      final argb = colors[led].toARGB32();
      return ((argb >> 16) & 0xFF) + ((argb >> 8) & 0xFF) + (argb & 0xFF) > 60;
    }

    final glowAlpha = (0.75 * glowStrength).clamp(0.0, 1.0);
    if (hasDots) {
      final glow = Paint()..maskFilter = MaskFilter.blur(BlurStyle.normal, 5 * glowStrength);
      final dot = Paint();
      for (var led = 0; led < geometry.ledCount; led++) {
        final position = geometry.ledPositions[led];
        if (position == null) continue;
        final shown = getShownColor(led);
        if (hasGlow && isLit(led)) canvas.drawCircle(position, 7.5 * ledSize, glow..color = shown.withValues(alpha: glowAlpha));
        canvas.drawCircle(position, 3.8 * ledSize, dot..color = shown);
      }
    } else {
      // Without dots the strip is one smooth line, each LED's colour running into the
      // next, as behind a diffuser. The glow is a second, wider line kept close to it,
      // so the star looks like a lit tube, not a blur.
      final segments = <(Offset, Offset, Color, Color, bool)>[];
      for (var led = 0; led < geometry.ledCount; led++) {
        final nextLed = (led + 1) % geometry.ledCount;
        if (nextLed == 0 && !geometry.isClosed) break; // an open strip does not run back to its start
        final from = geometry.ledPositions[led];
        final to = geometry.ledPositions[nextLed];
        if (from == null || to == null) continue;
        segments.add((from, to, getShownColor(led), getShownColor(nextLed), isLit(led) || isLit(nextLed)));
      }
      if (hasGlow) {
        // One blur for the whole glow, not one per piece: blurring each of the strip's
        // pieces by itself took about 20 ms a frame on a phone, far too slow for 60 a second.
        canvas.saveLayer(
          geometry.bounds.inflate(40),
          Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 3 * glowStrength, sigmaY: 3 * glowStrength),
        );
        final glowLine = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 9 * ledSize;
        for (final (from, to, fromColor, toColor, isSegmentLit) in segments) {
          if (!isSegmentLit) continue;
          canvas.drawLine(
            from,
            to,
            glowLine
              ..shader = ui.Gradient.linear(from, to, [
                fromColor.withValues(alpha: glowAlpha * 0.8),
                toColor.withValues(alpha: glowAlpha * 0.8),
              ]),
          );
        }
        canvas.restore();
      }
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 4.6 * ledSize;
      for (final (from, to, fromColor, toColor, _) in segments) {
        canvas.drawLine(from, to, line..shader = ui.Gradient.linear(from, to, [fromColor, toColor]));
      }
    }

    if (isEditing && hasNumbers) {
      // Numbers help find a corner's LED: every fifth one and each corner's own, set just
      // outside the star so they do not sit on the LEDs.
      final center = geometry.bounds.center;
      for (var led = 0; led < geometry.ledCount; led++) {
        final position = geometry.ledPositions[led];
        if (position == null) continue;
        final isCornerLed = geometry.cornerLeds.contains(led);
        // a fifth LED right next to a corner would print over that corner's number
        final isBesideCorner = geometry.cornerLeds.any((cornerLed) {
          final ledsApart = (cornerLed - led).abs();
          return ledsApart <= 2 || geometry.ledCount - ledsApart <= 2;
        });
        if (!isCornerLed && (led % 5 != 0 || isBesideCorner)) continue;
        final outward = position - center;
        final label = TextPainter(
          text: TextSpan(
            text: '$led',
            style: TextStyle(fontSize: 6, color: accentColor.withValues(alpha: isCornerLed ? 1 : 0.6)),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        // a corner's number clears the ring drawn round a selected corner
        final labelCenter = position + (outward.distance == 0 ? Offset.zero : outward / outward.distance * (isCornerLed ? 16 : 10));
        label.paint(canvas, labelCenter - Offset(label.width / 2, label.height / 2));
      }
    }

    if (isEditing) {
      // corner marks on top: every corner a small ring, the first one filled to show where the strip starts
      for (var corner = 0; corner < geometry.cornerCount; corner++) {
        canvas.drawCircle(
          geometry.cornerPoints[corner],
          5,
          Paint()
            ..style = corner == 0 ? PaintingStyle.fill : PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = accentColor,
        );
      }
    }
    if (ringedCorner != null && ringedCorner! < geometry.cornerCount) {
      canvas.drawCircle(
        geometry.cornerPoints[ringedCorner!],
        11,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = accentColor,
      );
    }
  }

  @override
  bool shouldRepaint(_StarPainter oldDelegate) =>
      oldDelegate.geometry != geometry ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.highlightedLeds != highlightedLeds ||
      oldDelegate.ringedCorner != ringedCorner ||
      oldDelegate.isEditing != isEditing ||
      oldDelegate.hasGlow != hasGlow ||
      oldDelegate.hasDots != hasDots ||
      oldDelegate.glowStrength != glowStrength ||
      oldDelegate.ledSize != ledSize ||
      oldDelegate.hasNumbers != hasNumbers;
}
