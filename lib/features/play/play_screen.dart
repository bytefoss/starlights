import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/star_geometry.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/picker_field.dart';
import '../../data/star.dart';
import 'shape_player.dart';

/// What the phone does itself: animations that follow the star's shape, and painting
/// single LEDs by dragging on the star. One or the other, picked at the top.
class PlayScreen extends ConsumerStatefulWidget {
  const PlayScreen({super.key});

  @override
  ConsumerState<PlayScreen> createState() => _PlayScreenState();
}

class _PlayScreenState extends ConsumerState<PlayScreen> with SingleTickerProviderStateMixin {
  late final ShapePlayer _player;
  late final AppLifecycleListener _lifecycleListener;

  /// The time the small previews in the list are drawn at, moved on a dozen times a second.
  final _previewSeconds = ValueNotifier<double>(0);
  late final Ticker _previewTicker;

  @override
  void initState() {
    super.initState();
    _player = ref.read(shapePlayerProvider);
    // tilting makes no sense with the app out of sight; the other animations carry on
    _lifecycleListener = AppLifecycleListener(
      onHide: () {
        if (tiltShapes.containsKey(_player.activeShape)) _player.stopShape();
      },
    );
    _previewTicker = createTicker((elapsed) {
      final seconds = elapsed.inMilliseconds / 1000;
      if (seconds - _previewSeconds.value > 0.08) _previewSeconds.value = seconds;
    })..start();
  }

  @override
  void dispose() {
    _previewTicker.dispose();
    _previewSeconds.dispose();
    _lifecycleListener.dispose();
    super.dispose();
  }

  Future<void> _toggleShape(String shapeName) async {
    if (_player.startingShape.isNotEmpty) return; // one is already on its way
    if (_player.activeShape == shapeName) {
      _player.stopShape();
      return;
    }
    final problem = await _player.startShape(shapeName);
    if (problem != null && mounted) showSnack(context, problem);
  }

  // The palette's colours are read from the star once, when it is picked.
  Future<void> _pickPalette(String shapeName, int paletteId) async {
    final paletteColors = await ref.read(starProvider).loadPaletteColors(paletteId);
    if (!mounted) return;
    if (paletteColors == null) {
      showSnack(context, 'Could not read that palette from the star');
      return;
    }
    _player.changeSettings(shapeName, colors: ShapeColors.palette, paletteId: paletteId, paletteColors: paletteColors);
  }

  Widget _buildShapeRow(StarController star, String shapeName) {
    final scheme = Theme.of(context).colorScheme;
    final isStarting = _player.startingShape == shapeName;
    final isPlaying = _player.activeShape == shapeName;
    final isFavorite = _player.favoriteShapes.contains(shapeName);
    final shapeFunction = plainShapes[shapeName] ?? musicShapes[shapeName] ?? tiltShapes[shapeName]!;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      selected: isPlaying || isStarting,
      // a small live preview of the animation, in the colours it will play in
      leading: SizedBox.square(
        dimension: 44,
        child: isStarting
            ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2))
            : RepaintBoundary(
                child: CustomPaint(
                  painter: _ShapePreviewPainter(
                    geometry: star.geometry,
                    shapeFunction: shapeFunction,
                    settings: _player.getSettings(shapeName),
                    player: _player,
                    seconds: _previewSeconds,
                  ),
                ),
              ),
      ),
      title: Text(shapeName),
      subtitle: Text(shapeDescriptions[shapeName] ?? ''),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // what it needs from the phone, beyond staying on the Wi-Fi
          if (musicShapes.containsKey(shapeName))
            Icon(Icons.mic_none, size: 20, color: scheme.onSurfaceVariant, semanticLabel: 'Uses the microphone'),
          if (tiltShapes.containsKey(shapeName))
            Icon(Icons.screen_rotation_outlined, size: 20, color: scheme.onSurfaceVariant, semanticLabel: 'Uses tilt'),
          IconButton(
            tooltip: isFavorite ? 'Remove $shapeName from favourites' : 'Add $shapeName to favourites',
            icon: Icon(isFavorite ? Icons.star : Icons.star_border),
            color: isFavorite ? scheme.primary : scheme.onSurfaceVariant,
            onPressed: () => _player.toggleFavorite(shapeName),
          ),
        ],
      ),
      onTap: () => _toggleShape(shapeName),
    );
  }

  // The controls of the animation that is playing, right under its row: only the
  // ones that apply to it.
  Widget _buildShapeControls(StarController star, String shapeName) {
    final settings = _player.getSettings(shapeName);
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<ShapeColors>(
            segments: const [
              ButtonSegment(value: ShapeColors.single, label: Text('One colour')),
              ButtonSegment(value: ShapeColors.rainbow, label: Text('Rainbow')),
              ButtonSegment(value: ShapeColors.palette, label: Text('Palette')),
            ],
            selected: {settings.colors},
            showSelectedIcon: false,
            onSelectionChanged: (picked) => _player.changeSettings(shapeName, colors: picked.first),
          ),
          const SizedBox(height: Spacing.md),
          if (settings.colors == ShapeColors.single)
            ColorPickerPanel(
              hex: settings.hex,
              onPicked: (pickedHex) => _player.changeSettings(shapeName, hex: pickedHex),
            )
          else if (settings.colors == ShapeColors.palette) ...[
            PickerField(
              label: 'Palette',
              listName: 'palettes', // the same favourites and recents as in Style
              options: star.palettes,
              selectedId: settings.paletteId,
              onPicked: (paletteId) => _pickPalette(shapeName, paletteId),
            ),
            if (settings.paletteColors.isNotEmpty)
              Container(
                height: 12,
                margin: const EdgeInsets.only(top: Spacing.sm),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  gradient: LinearGradient(colors: settings.paletteColors),
                ),
              )
            else
              const HintText('Pick a palette. Until then its one colour is used.'),
          ],
          const FieldLabel('Speed'),
          Slider(
            value: settings.speed,
            min: 0.2,
            max: 3,
            onChanged: (speed) => _player.changeSettings(shapeName, speed: speed),
          ),
          if (musicShapes.containsKey(shapeName)) ...[
            const FieldLabel('Music sensitivity'),
            Slider(
              value: _player.musicSensitivity,
              min: 0.3,
              max: 3,
              onChanged: (sensitivity) => _player.changeListening(musicSensitivity: sensitivity),
            ),
          ],
          if (tiltShapes.containsKey(shapeName))
            SwitchRow(
              label: 'Flip tilt direction',
              hint: 'If the light flows uphill',
              value: _player.isTiltFlipped,
              onChanged: (isFlipped) => _player.changeListening(isTiltFlipped: isFlipped),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _player.stopShape,
              icon: const Icon(Icons.stop_circle_outlined),
              label: Text('Stop $shapeName'),
            ),
          ),
          const Divider(),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final star = ref.watch(starProvider);
    final player = ref.watch(shapePlayerProvider);
    // starred ones first, then the rest by what they need from the phone
    final shapeGroups = [
      (
        title: 'Favourites',
        shapeNames: [
          for (final shapeName in [...plainShapes.keys, ...musicShapes.keys, ...tiltShapes.keys])
            if (player.favoriteShapes.contains(shapeName)) shapeName,
        ],
      ),
      for (final (title, shapes) in [
        ('Following the shape', plainShapes),
        ('With music, through this phone\'s microphone', musicShapes),
        ('With tilt, and a shake for sparkles', tiltShapes),
      ])
        (
          title: title,
          shapeNames: [
            for (final shapeName in shapes.keys)
              if (!player.favoriteShapes.contains(shapeName)) shapeName,
          ],
        ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, icon: Icon(Icons.auto_awesome_outlined), label: Text('Animations')),
              ButtonSegment(value: true, icon: Icon(Icons.brush_outlined), label: Text('Paint')),
            ],
            selected: {star.isPainting},
            showSelectedIcon: false,
            onSelectionChanged: (picked) => star.changePainting(isPainting: picked.first),
          ),
          const SizedBox(height: Spacing.md),
          if (!star.isPainting) ...[
            const HintText(
              'Drawn by this phone, following the star\'s shape. They stop when the phone leaves; the effects in Style don\'t.',
            ),
            for (final group in shapeGroups)
              if (group.shapeNames.isNotEmpty) ...[
                FieldLabel(group.title),
                for (final shapeName in group.shapeNames) ...[
                  _buildShapeRow(star, shapeName),
                  if (player.activeShape == shapeName) _buildShapeControls(star, shapeName),
                ],
              ],
          ] else ...[
            const HintText('Drag across the star. A painted part stops its effect until you clear it.'),
            ColorPickerPanel(
              hex: star.paintHex,
              onPicked: (pickedHex) => star.paintHex = pickedHex,
            ),
            const SizedBox(height: Spacing.sm),
            SwitchRow(
              label: 'Soft brush',
              hint: 'Strokes fade into the neighbouring LEDs',
              value: star.isSoftBrush,
              onChanged: (isSoft) => setState(() => star.isSoftBrush = isSoft),
            ),
            const SizedBox(height: Spacing.sm),
            ButtonRow(
              children: [
                FilledButton.tonalIcon(
                  onPressed: () {
                    _player.stopShape();
                    star.fillStar();
                  },
                  icon: const Icon(Icons.format_color_fill),
                  label: const Text('Fill star'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    _player.stopShape();
                    star.clearPainting();
                  },
                  icon: const Icon(Icons.layers_clear_outlined),
                  label: const Text('Clear'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Draws one animation on a thumbnail of the star. Music and tilt animations have
/// nothing to listen to or feel here, so they get a steady made-up beat and a slow
/// rocking, enough to show what they do.
class _ShapePreviewPainter extends CustomPainter {
  _ShapePreviewPainter({
    required this.geometry,
    required this.shapeFunction,
    required this.settings,
    required this.player,
    required this.seconds,
  }) : super(repaint: seconds);

  final StarGeometry geometry;
  final ShapeFunction shapeFunction;
  final ShapeSettings settings;
  final ShapePlayer player;
  final ValueNotifier<double> seconds;

  @override
  void paint(Canvas canvas, Size size) {
    final time = seconds.value;
    final clock = time * settings.speed;
    final heard = SoundLevels()
      ..volume = 0.55 + 0.4 * math.sin(time * 5)
      ..beatAge = time % 0.6
      ..beatCount = time ~/ 0.6;
    for (var band = 0; band < 5; band++) {
      heard.bands[band] = 0.5 + 0.5 * math.sin(time * (2.5 + band) + band * 1.7);
    }
    final lean = TiltState()
      ..downX = math.sin(time * 0.9) * 0.7
      ..downY = 0.6 + 0.3 * math.cos(time * 0.9)
      ..sandX = math.sin(time * 0.9 - 0.6) * 0.7
      ..sandY = 0.6 + 0.3 * math.cos(time * 0.9 - 0.6)
      ..marbleAngle = (0.5 + math.sin(time * 0.9) * 0.2) % 1;
    final bounds = geometry.bounds;
    final scale = math.min(size.width / bounds.width, size.height / bounds.height) * 0.9;
    final ledPaint = Paint();
    for (var led = 0; led < geometry.places.length; led++) {
      final place = geometry.places[led];
      final position = geometry.ledPositions[led];
      if (place == null || position == null) continue;
      final (brightness, colorPick) = shapeFunction(place, clock, heard, lean);
      final level = math.pow(brightness.clamp(0, 1), 1.6).toDouble();
      // an unlit LED stays just visible, so the star's outline shows
      ledPaint.color = Color.lerp(const Color(0xFF2A2A2A), player.pickShapeColor(settings, colorPick, clock), level)!;
      canvas.drawCircle(
        Offset(
          size.width / 2 + (position.dx - bounds.center.dx) * scale,
          size.height / 2 + (position.dy - bounds.center.dy) * scale,
        ),
        1.4,
        ledPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_ShapePreviewPainter old) =>
      old.geometry != geometry || old.shapeFunction != shapeFunction || old.settings != settings;
}
