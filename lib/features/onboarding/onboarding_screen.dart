import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/router.dart';
import '../../app/theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/star_view.dart';
import '../../data/star.dart';
import '../../data/wled_client.dart';

enum _Step { find, corners, tips }

/// The first-run setup: find the star on the Wi-Fi, offer to place its corners if
/// that was never done, and show how the screen works.
///
/// With [isFindOnly] it is just the star finder, opened from the main screen when
/// the saved star cannot be reached.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key, this.isFindOnly = false});

  final bool isFindOnly;

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _hostController = TextEditingController();
  final List<FoundStar> _foundStars = [];
  StreamSubscription<FoundStar>? _scan;
  late final ValueNotifier<List<Color>> _goldStar;
  var _step = _Step.find;
  var _isScanning = false;
  String? _connectingHost;

  @override
  void initState() {
    super.initState();
    _goldStar = ValueNotifier(const []);
    Future.microtask(_scanForStars);
  }

  @override
  void dispose() {
    _scan?.cancel();
    _hostController.dispose();
    _goldStar.dispose();
    super.dispose();
  }

  Future<void> _scanForStars() async {
    await _scan?.cancel();
    setState(() {
      _foundStars.clear();
      _isScanning = true;
    });
    // the address the app already knows may be on another network than this phone's own
    final knownStar = await WledClient.probeHost(ref.read(starProvider).host);
    if (!mounted) return;
    if (knownStar != null) setState(() => _foundStars.add(knownStar));
    _scan = WledClient.scanNetwork().listen(
      (found) {
        if (_foundStars.every((star) => star.host != found.host)) setState(() => _foundStars.add(found));
      },
      onDone: () {
        if (mounted) setState(() => _isScanning = false);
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
    } else {
      // a star that already knows its corners skips that step
      setState(() => _step = star.hasSavedSetup ? _Step.tips : _Step.corners);
    }
  }

  Future<void> _finishOnboarding(String location) async {
    (await SharedPreferences.getInstance()).setBool(onboardedPref, true);
    if (mounted) context.go(location);
  }

  List<Widget> _buildFindStep(ThemeData theme) => [
    Text('Find your star', style: theme.textTheme.headlineSmall),
    const SizedBox(height: Spacing.sm),
    const HintText('Your phone and the star need to be on the same Wi-Fi.'),
    if (_isScanning) const LinearProgressIndicator(),
    for (final found in _foundStars)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.star_outline),
        title: Text(found.name),
        subtitle: Text('${found.host} · ${found.ledCount} LEDs'),
        trailing: _connectingHost == found.host
            ? const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3))
            : const Icon(Icons.chevron_right),
        onTap: _connectingHost == null ? () => _connectTo(found.host) : null,
      ),
    if (!_isScanning && _foundStars.isEmpty)
      const HintText('No star found on this Wi-Fi. Check it is switched on, then search again or type its address.'),
    if (!_isScanning)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _scanForStars,
          icon: const Icon(Icons.refresh),
          label: const Text('Search again'),
        ),
      ),
    const SizedBox(height: Spacing.md),
    Row(
      children: [
        Expanded(
          child: TextField(
            controller: _hostController,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Or type the star\'s address'),
            onSubmitted: (typed) => _connectTo(typed.trim()),
          ),
        ),
        const SizedBox(width: Spacing.sm),
        FilledButton.tonal(
          onPressed: _connectingHost == null ? () => _connectTo(_hostController.text.trim()) : null,
          child: const Text('Connect'),
        ),
      ],
    ),
    if (widget.isFindOnly)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(onPressed: () => context.go(AppRoutes.style), child: const Text('Cancel')),
      ),
  ];

  List<Widget> _buildCornersStep(ThemeData theme) => [
    Text('Match the drawing to your star', style: theme.textTheme.headlineSmall),
    const SizedBox(height: Spacing.sm),
    const HintText(
      'This star has no corner setup yet, so the app is guessing where each LED sits. Setting its shape and corners takes about two minutes and makes tapping and painting land on the right LEDs.',
    ),
    const SizedBox(height: Spacing.md),
    FilledButton.icon(
      onPressed: () => _finishOnboarding(AppRoutes.setup),
      icon: const Icon(Icons.my_location),
      label: const Text('Place the corners now'),
    ),
    const SizedBox(height: Spacing.sm),
    TextButton(onPressed: () => setState(() => _step = _Step.tips), child: const Text('Later, in Setup')),
  ];

  List<Widget> _buildTipsStep(ThemeData theme) => [
    Text('You are connected', style: theme.textTheme.headlineSmall),
    const SizedBox(height: Spacing.sm),
    const ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.swipe_vertical),
      title: Text('Pull the controls up and down'),
      subtitle: Text('Down, the star fills the screen. Up, you get more controls.'),
    ),
    const ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.touch_app_outlined),
      title: Text('Tap the star to pick a part'),
      subtitle: Text('In Style, split it into points or edges, then tap the ones to change.'),
    ),
    const ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.brush_outlined),
      title: Text('Drag on the star to paint'),
      subtitle: Text('In Paint, colour single LEDs or play animations that follow its shape.'),
    ),
    const SizedBox(height: Spacing.md),
    FilledButton(onPressed: () => _finishOnboarding(AppRoutes.style), child: const Text('Start')),
  ];

  @override
  Widget build(BuildContext context) {
    final star = ref.watch(starProvider);
    final theme = Theme.of(context);
    // before a star is connected the drawing glows plain gold, as the app's emblem
    final isShowingLive = _step != _Step.find && star.isReachable;
    if (_goldStar.value.length != star.geometry.ledCount) {
      _goldStar.value = List.filled(star.geometry.ledCount, theme.colorScheme.primary);
    }
    final stepNumber = _step.index + 1;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                SizedBox(
                  height: MediaQuery.sizeOf(context).height * 0.3,
                  child: IgnorePointer(
                    child: StarView(
                      geometry: star.geometry,
                      liveColors: isShowingLive ? star.liveColors : _goldStar,
                      accentColor: theme.colorScheme.primary,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
                    children: [
                      if (!widget.isFindOnly)
                        Padding(
                          padding: const EdgeInsets.only(bottom: Spacing.sm),
                          child: Text(
                            'Step $stepNumber of 3',
                            style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary),
                          ),
                        ),
                      ...switch (_step) {
                        _Step.find => _buildFindStep(theme),
                        _Step.corners => _buildCornersStep(theme),
                        _Step.tips => _buildTipsStep(theme),
                      },
                      const SizedBox(height: Spacing.lg),
                    ],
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
