import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starlights/data/star.dart';
import 'package:starlights/features/play/shape_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the animation player stays the same one when the star reports a change', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final playerBefore = container.read(shapePlayerProvider);
    container.read(starProvider).togglePart(0); // any change the star announces
    await Future<void>.delayed(Duration.zero);
    expect(identical(container.read(shapePlayerProvider), playerBefore), true);
  });
}
