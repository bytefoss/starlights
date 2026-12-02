import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/router.dart';
import '../../app/theme.dart';
import '../../core/star_geometry.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/star_view.dart';
import '../../data/star.dart';
import '../../data/wled_client.dart';
import '../setup/camera_mapper.dart';
import '../setup/setup_screen.dart';

enum _Step { find, connected, shape }

// the usual number of points for each shape preset, to be changed in Setup
const _presetPointCounts = {'Star': 5, 'Long and short': 8, 'Bethlehem': 8, 'Crossed': 5};

/// The first-run setup: a radar finds the stars on the Wi-Fi, the chosen one lights
/// up LED by LED as it connects, and a star with no saved shape gets to pick one.
/// A star that already has a shape goes straight in.
///
/// With [isFindOnly] it is just the star finder, opened from the main screen to add
/// a star or when the saved one cannot be reached.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key, this.isFindOnly = false});

  final bool isFindOnly;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> with TickerProviderStateMixin {
  final _hostController = TextEditingController();
  final List<FoundStar> _foundStars = [];
  StreamSubscription<FoundStar>? _scan;
  // the radar's sweep while searching, and the star filling with light once connected
  late final _sweep = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
  late final _lighting = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  // a small star for each found card, and each shape preset drawn in LED dots
  final _cardStar = StarGeometry.regular(30);
  late final _presetStars = {
    for (final preset in shapePresets.entries)
      preset.key: () {
        final corners = preset.value(_presetPointCounts[preset.key] ?? 5, 0.45);
        return StarGeometry(60, corners, StarGeometry.guessCornerLeds(60, corners));
      }(),
  };
  var _step = _Step.find;
  var _isScanning = false;
  var _isTypingAddress = false;
  var _pickedPreset = 'Star';
  String? _connectingHost;
  String? _blinkingHost;
  var _isBlinkLit = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_scanForStars);
  }

  @override
  void dispose() {
    _scan?.cancel();
    _hostController.dispose();
    _sweep.dispose();
    _lighting.dispose();
    super.dispose();
  }

  Future<void> _scanForStars() async {
    await _scan?.cancel();
    if (!mounted) return;
    setState(() {
      _foundStars.clear();
      _isScanning = true;
    });
    if (!MediaQuery.disableAnimationsOf(context)) unawaited(_sweep.repeat());
    // the address the app already knows may be on another network than this phone's own
    final knownStar = await WledClient.probeHost(ref.read(starProvider).host);
    if (!mounted) return;
    if (knownStar != null) setState(() => _foundStars.add(knownStar));
    _scan = WledClient.scanNetwork().listen(
      (found) {
        if (_foundStars.every((star) => star.host != found.host)) setState(() => _foundStars.add(found));
      },
      onDone: () {
        if (!mounted) return;
        _sweep.stop();
        setState(() => _isScanning = false);
      },
    );
  }

  Future<void> _connectTo(String host) async {
    if (host.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() => _connectingHost = host);
    final star = ref.read(starProvider);
    await star.changeHost(host);
    if (!mounted) return;
    setState(() => _connectingHost = null);
    if (!star.isReachable) {
      showSnack(context, 'No star answered at $host');
      return;
    }
    if (widget.isFindOnly) {
      context.go(AppRoutes.style);
      return;
    }
    // the star fills with light, then the app opens, or asks for a shape if it has none
    setState(() => _step = _Step.connected);
    if (!MediaQuery.disableAnimationsOf(context)) {
      await _lighting.forward(from: 0);
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    if (!mounted) return;
    if (star.hasSavedSetup) {
      await _finishOnboarding(AppRoutes.style);
    } else {
      setState(() => _step = _Step.shape);
    }
  }

  /// Flashes the real star white three times, and its card with it, to tell it from
  /// the others. The frames time out by themselves, so nothing on the star is changed.
  Future<void> _blinkStar(FoundStar found) async {
    final client = WledClient(found.host);
    // one realtime packet carries 490 LEDs at most
    final ledBytes = math.min(found.ledCount, 490) * 3;
    setState(() => _blinkingHost = found.host);
    try {
      for (var flash = 0; flash < 3 && mounted; flash++) {
        setState(() => _isBlinkLit = true);
        await client.sendRealtimeFrame(List.filled(ledBytes, 255), holdSeconds: 1);
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (!mounted) break;
        setState(() => _isBlinkLit = false);
        await client.sendRealtimeFrame(List.filled(ledBytes, 0), holdSeconds: 1);
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      await client.sendRealtimeFrame(List.filled(ledBytes, 0), holdSeconds: 0);
    } catch (error) {
      debugPrint('blinkStar: $error');
    }
    client.close();
    if (mounted) setState(() => _blinkingHost = null);
  }

  Future<void> _finishOnboarding(String location) async {
    (await SharedPreferences.getInstance()).setBool(onboardedPref, true);
    if (mounted) context.go(location);
  }

  // Which of the two steps this is. The connected moment belongs to the first.
  Widget _buildProgress(ThemeData theme) => Padding(
    padding: const EdgeInsets.only(top: Spacing.md, bottom: Spacing.sm),
    child: Semantics(
      label: _step == _Step.shape ? 'Step 2 of 2' : 'Step 1 of 2',
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var bar = 0; bar < 2; bar++)
            Container(
              width: 28,
              height: 4,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                color: bar == 0 || _step == _Step.shape
                    ? theme.colorScheme.primary
                    : theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      ),
    ),
  );

  List<Widget> _buildFindStep(ThemeData theme) {
    final scheme = theme.colorScheme;
    final dimStar = scheme.surfaceContainerHighest;
    // with nothing found yet the radar is the screen: large and centred, the words under
    // it centred too. The first star found shrinks it to make room for the cards.
    final isEmpty = _foundStars.isEmpty;
    final centredOrNot = isEmpty ? TextAlign.center : TextAlign.start;
    return [
      AnimatedContainer(
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        height: isEmpty ? MediaQuery.sizeOf(context).height * 0.46 : 200,
        child: ExcludeSemantics(
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(painter: _RadarPainter(_sweep, scheme.primary, isSweeping: _isScanning)),
              ),
              // each found star pops onto the radar, spread round the middle
              for (var index = 0; index < _foundStars.length; index++)
                Align(
                  alignment: Alignment(0.6 * math.cos(index * 2.4 - 0.9), 0.6 * math.sin(index * 2.4 - 0.9)),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 350),
                    curve: Curves.easeOutBack,
                    builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                    child: Icon(Icons.star_rounded, color: scheme.primary, size: 26),
                  ),
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: Spacing.md),
      Text(
        _isScanning
            ? 'Looking for your star'
            : _foundStars.isEmpty
            ? 'No star found'
            : 'Pick your star',
        style: theme.textTheme.headlineSmall,
        textAlign: centredOrNot,
      ),
      const SizedBox(height: Spacing.xs),
      HintText(
        _foundStars.isNotEmpty
            ? '${_foundStars.length} found on this Wi-Fi. Blink flashes a star, to tell which is which.'
            : _isScanning
            ? 'Your phone and the star need to be on the same Wi-Fi.'
            : 'Check the star is switched on and on the same Wi-Fi as this phone, then search again.',
        textAlign: centredOrNot,
      ),
      const SizedBox(height: Spacing.sm),
      for (final found in _foundStars)
        Container(
          margin: const EdgeInsets.only(top: Spacing.sm),
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(Spacing.md),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  SizedBox.square(
                    dimension: 48,
                    child: ExcludeSemantics(
                      child: IgnorePointer(
                        child: StarView(
                          geometry: _cardStar,
                          // lit with the real star while it blinks
                          liveColors: AlwaysStoppedAnimation(
                            List.filled(
                              _cardStar.ledCount,
                              _blinkingHost == found.host
                                  ? (_isBlinkLit ? Colors.white : dimStar)
                                  : scheme.primary,
                            ),
                          ),
                          accentColor: scheme.primary,
                          hasGlow: false,
                          ledSize: 3,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: Spacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(found.name, style: theme.textTheme.titleMedium),
                        Text(
                          '${found.ledCount} LEDs',
                          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Spacing.md),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _blinkingHost == null ? () => _blinkStar(found) : null,
                      icon: const Icon(Icons.lightbulb_outline),
                      label: const Text('Blink'),
                    ),
                  ),
                  const SizedBox(width: Spacing.sm),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: _connectingHost == null ? () => _connectTo(found.host) : null,
                      child: _connectingHost == found.host
                          ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
                          : const Text('Connect'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      if (!_isScanning)
        Align(
          alignment: isEmpty ? Alignment.center : Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _scanForStars,
            icon: const Icon(Icons.refresh),
            label: const Text('Search again'),
          ),
        ),
      const SizedBox(height: Spacing.sm),
      // typing an address is the way round a search that finds nothing, not the first thing shown
      if (_isTypingAddress)
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _hostController,
                autofocus: true,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'The star\'s address', hintText: '192.168.1.50'),
                onSubmitted: (typed) => _connectTo(typed.trim()),
              ),
            ),
            const SizedBox(width: Spacing.sm),
            FilledButton.tonal(
              onPressed: _connectingHost == null ? () => _connectTo(_hostController.text.trim()) : null,
              child: const Text('Connect'),
            ),
          ],
        )
      else
        Center(
          child: TextButton(
            onPressed: () => setState(() => _isTypingAddress = true),
            child: const Text('Enter an address instead'),
          ),
        ),
      if (widget.isFindOnly)
        Center(
          child: TextButton(onPressed: () => context.go(AppRoutes.style), child: const Text('Cancel')),
        ),
    ];
  }

  List<Widget> _buildConnectedStep(ThemeData theme, StarController star) {
    final scheme = theme.colorScheme;
    final ledCount = star.geometry.ledCount;
    return [
      SizedBox(
        height: 280,
        child: ExcludeSemantics(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _lighting,
              builder: (context, _) {
                final litCount = (_lighting.value * ledCount).round();
                return StarView(
                  geometry: star.geometry,
                  liveColors: AlwaysStoppedAnimation([
                    for (var led = 0; led < ledCount; led++)
                      led < litCount ? scheme.primary : scheme.surfaceContainerHighest,
                  ]),
                  accentColor: scheme.primary,
                );
              },
            ),
          ),
        ),
      ),
      const SizedBox(height: Spacing.lg),
      Text(
        'Connected to ${star.starName.isEmpty ? 'your star' : star.starName}',
        style: theme.textTheme.headlineSmall,
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: Spacing.xs),
      AnimatedBuilder(
        animation: _lighting,
        builder: (context, _) => Text(
          'Lighting up ${(_lighting.value * ledCount).round()} of $ledCount LEDs',
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          textAlign: TextAlign.center,
        ),
      ),
    ];
  }

  List<Widget> _buildShapeStep(ThemeData theme) {
    final scheme = theme.colorScheme;
    return [
      Text('What shape is it?', style: theme.textTheme.headlineSmall),
      const SizedBox(height: Spacing.sm),
      const HintText('Pick the closest. In Setup you can adjust it and match it to the real LEDs.'),
      const SizedBox(height: Spacing.lg),
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: Spacing.md,
        crossAxisSpacing: Spacing.md,
        children: [
          for (final preset in _presetStars.entries)
            Semantics(
              button: true,
              selected: preset.key == _pickedPreset,
              label: preset.key,
              child: InkWell(
                onTap: () => setState(() => _pickedPreset = preset.key),
                borderRadius: BorderRadius.circular(Spacing.md),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.all(Spacing.sm),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(Spacing.md),
                    border: Border.all(
                      color: preset.key == _pickedPreset ? scheme.primary : scheme.outlineVariant,
                      width: preset.key == _pickedPreset ? 2 : 1,
                    ),
                  ),
                  child: ExcludeSemantics(
                    child: Column(
                      children: [
                        Expanded(
                          child: IgnorePointer(
                            child: StarView(
                              geometry: preset.value,
                              liveColors: AlwaysStoppedAnimation(
                                List.filled(
                                  preset.value.ledCount,
                                  preset.key == _pickedPreset ? scheme.primary : scheme.outline,
                                ),
                              ),
                              accentColor: scheme.primary,
                              hasGlow: preset.key == _pickedPreset,
                            ),
                          ),
                        ),
                        const SizedBox(height: Spacing.sm),
                        Text(
                          preset.key,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: preset.key == _pickedPreset ? scheme.onSurface : scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: Spacing.xl),
      FilledButton(
        onPressed: () {
          ref
              .read(starProvider)
              .applyShape(shapePresets[_pickedPreset]!(_presetPointCounts[_pickedPreset] ?? 5, 0.45));
          _finishOnboarding(AppRoutes.setup);
        },
        child: const Text('Use this shape'),
      ),
      const SizedBox(height: Spacing.sm),
      OutlinedButton.icon(
        onPressed: () async {
          final didMap = await Navigator.of(context).push(
            MaterialPageRoute<bool>(builder: (context) => const CameraMapperScreen()),
          );
          if (didMap != true) return;
          // A mapped shape has its LEDs matched already, so there is nothing left to do
          // in Setup: it is saved to the star here and the app opens. Only if the star
          // does not take it does the user land in Setup, where it can be saved again.
          final isSaved = await ref.read(starProvider).saveCalibration();
          if (!mounted) return;
          if (!isSaved) showSnack(context, 'Could not save the shape to the star. Save it from Setup.');
          await _finishOnboarding(isSaved ? AppRoutes.style : AppRoutes.setup);
        },
        icon: const Icon(Icons.photo_camera_outlined),
        label: const Text('Map it with the camera'),
      ),
      const SizedBox(height: Spacing.sm),
      Center(
        child: TextButton(onPressed: () => _finishOnboarding(AppRoutes.style), child: const Text('Skip for now')),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final star = ref.watch(starProvider);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                if (!widget.isFindOnly) _buildProgress(theme),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    // A step shorter than the screen sits in the middle of it, not at the top
                    // with the rest left empty; a longer one scrolls. The search keeps to the
                    // top, since its cards grow downwards as stars are found.
                    child: LayoutBuilder(
                      key: ValueKey(_step),
                      builder: (context, box) => SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.lg),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: math.max(0, box.maxHeight - Spacing.sm - Spacing.lg)),
                          child: Column(
                            mainAxisAlignment: _step == _Step.find
                                ? MainAxisAlignment.start
                                : MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: switch (_step) {
                              _Step.find => _buildFindStep(theme),
                              _Step.connected => _buildConnectedStep(theme, star),
                              _Step.shape => _buildShapeStep(theme),
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Rings spreading out from the phone while it searches the Wi-Fi; still when it is done.
class _RadarPainter extends CustomPainter {
  _RadarPainter(this.sweep, this.color, {required this.isSweeping}) : super(repaint: sweep);

  final Animation<double> sweep;
  final Color color;
  final bool isSweeping;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final reach = size.shortestSide / 2;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (var index = 0; index < 3; index++) {
      // while searching each ring grows and fades; afterwards three stay where they are
      final spread = isSweeping ? (sweep.value + index / 3) % 1 : (index + 1) / 3;
      canvas.drawCircle(
        center,
        reach * spread,
        ring..color = color.withValues(alpha: isSweeping ? 0.5 * (1 - spread) : 0.14),
      );
    }
    canvas.drawCircle(center, 5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_RadarPainter oldDelegate) =>
      oldDelegate.isSweeping != isSweeping || oldDelegate.color != color;
}
