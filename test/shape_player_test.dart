import 'package:flutter_test/flutter_test.dart';
import 'package:starlights/core/star_geometry.dart';
import 'package:starlights/features/play/shape_player.dart';

void main() {
  final geometry = StarGeometry.regular(95);

  test('every animation gives a finite light for every LED, in any tilt and sound', () {
    final heard = SoundLevels()
      ..volume = 0.6
      ..beatAge = 0.1
      ..beatCount = 3;
    heard.bands.setAll(0, [0.9, 0.5, 0.2, 0.7, 0.1]);
    for (final lean in [TiltState(), TiltState()..downX = 0..downY = 0..strength = 0..sandX = 0..sandY = 0]) {
      for (final shapes in [plainShapes, musicShapes, tiltShapes]) {
        shapes.forEach((shapeName, getLedLight) {
          for (final place in geometry.places) {
            final (brightness, colorPick) = getLedLight(place!, 2.5, heard, lean);
            expect(brightness.isFinite && colorPick.isFinite, true, reason: shapeName);
          }
        });
      }
    }
  });

  test('sand lies on the low side and the bubble floats to the high side', () {
    final upright = TiltState(); // down is the bottom of the star
    final places = geometry.places.map((place) => place!).toList();
    final lowest = places.reduce((a, b) => a.y > b.y ? a : b);
    final highest = places.reduce((a, b) => a.y < b.y ? a : b);
    expect(tiltShapes['Sand']!(lowest, 0, SoundLevels(), upright).$1, greaterThan(0.5));
    expect(tiltShapes['Sand']!(highest, 0, SoundLevels(), upright).$1, 0);
    expect(
      tiltShapes['Bubble']!(highest, 0, SoundLevels(), upright).$1,
      greaterThan(tiltShapes['Bubble']!(lowest, 0, SoundLevels(), upright).$1),
    );
  });

  test('spectrum puts bass at the bottom and treble at the top', () {
    final heard = SoundLevels();
    heard.bands.setAll(0, [1, 0, 0, 0, 0]); // bass only
    final places = geometry.places.map((place) => place!).toList();
    final lowest = places.reduce((a, b) => a.y > b.y ? a : b);
    final highest = places.reduce((a, b) => a.y < b.y ? a : b);
    expect(musicShapes['Spectrum']!(lowest, 0, heard, TiltState()).$1, greaterThan(0.5));
    expect(musicShapes['Spectrum']!(highest, 0, heard, TiltState()).$1, lessThan(0.1));
  });
}
