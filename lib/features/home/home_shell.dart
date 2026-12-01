import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/star_view.dart';
import '../../data/star.dart';
import '../play/shape_player.dart';
import 'star_switcher.dart';

// route, the outlined icon, its filled twin for the tab that is open, label
const _tabs = [
  (AppRoutes.style, Icons.tune, Icons.tune, 'Style'),
  (AppRoutes.play, Icons.auto_awesome_outlined, Icons.auto_awesome, 'Play'),
  (AppRoutes.presets, Icons.bookmark_outline, Icons.bookmark, 'Presets'),
  (AppRoutes.schedule, Icons.schedule, Icons.watch_later, 'Schedule'),
  (AppRoutes.setup, Icons.settings_outlined, Icons.settings, 'Setup'),
];

const _styleHint = 'Tap a part of the star to change only that part';
const _wholeStarHint = 'Split the star into points or edges to change one part';
const _paintHint = 'Drag across the star to paint';

/// Height of the sheet's pinned header: the drag handle and the tabs.
const _sheetHeaderHeight = 92.0;

/// The frame around every screen. The star is the page: it glows on black and takes
/// all the room the controls leave. The controls sit in a sheet pulled up from the
/// bottom: down, only its tabs show and the star fills the screen; up, the star
/// shrinks to stay in view above it.
///
/// On a window 600dp or wider there is room for both, so the star gets its own pane
/// beside the controls and the tabs become a navigation rail.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  static const _restingSize = 0.5;
  static const _fullSize = 0.74;

  final _sheetController = DraggableScrollableController();
  final _sheetSize = ValueNotifier<double>(_restingSize);

  /// The corner under the finger while the shape is being edited, and how far the
  /// finger landed from it: the corner keeps that distance, so it is not hidden
  /// under the fingertip and does not jump when touched.
  int? _draggedCorner;
  Offset _dragGrip = Offset.zero;

  @override
  void initState() {
    super.initState();
    _sheetController.addListener(() => _sheetSize.value = _sheetController.size);
  }

  @override
  void dispose() {
    _sheetController.dispose();
    _sheetSize.dispose();
    super.dispose();
  }

  void _openTab(int index) {
    context.go(_tabs[index].$1);
    // picking a tab while the sheet is down brings its controls up
    if (_sheetController.isAttached && _sheetController.size < _restingSize - 0.05) {
      _sheetController.animateTo(
        _restingSize,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Widget _buildStage(StarController star, {required bool isRoomy}) {
    final player = ref.watch(shapePlayerProvider);
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    // dragging on the star paints only while the Play tab is in its Paint mode
    final isPainting = widget.location == AppRoutes.play && star.isPainting;
    final stageHint = isPainting
        ? _paintHint
        : widget.location == AppRoutes.style
        // tapping picks a part, and the whole star is only one
        ? (star.parts.length > 1 ? _styleHint : _wholeStarHint)
        : null;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.md, 0),
          child: Row(
            children: [
              // the star's name is also the way to your other stars
              InkWell(
                onTap: () => showStarSwitcher(context),
                borderRadius: BorderRadius.circular(Spacing.sm),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        star.starName.isEmpty ? 'Star' : star.starName,
                        style: textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      Icon(Icons.expand_more, color: scheme.onSurfaceVariant, semanticLabel: 'Your stars'),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: Spacing.md),
              // No status label: a glowing star is the sign of a connection, and a star that
              // cannot be reached goes dark with a message under it. Only the wait shows here.
              if (star.isLoading)
                Semantics(
                  label: 'Connecting to the star',
                  child: const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                ),
              const Spacer(),
              IconButton.filled(
                // with no star to switch, the button is plainly out of use, not gold
                onPressed: star.isReachable ? () => star.postState({'on': !star.isOn}) : null,
                isSelected: star.isOn && star.isReachable,
                tooltip: star.isOn ? 'Switch the star off' : 'Switch the star on',
                style: IconButton.styleFrom(
                  backgroundColor: star.isOn ? scheme.primary : scheme.surfaceContainerHighest,
                  foregroundColor: star.isOn ? scheme.onPrimary : scheme.onSurfaceVariant,
                ),
                icon: const Icon(Icons.power_settings_new),
              ),
            ],
          ),
        ),
        Expanded(
          child: _WaitingPulse(
            isWaiting: star.isAwaitingLiveColors,
            child: StarView(
              geometry: star.geometry,
              liveColors: star.liveColors,
              accentColor: scheme.primary,
              highlightedLeds: widget.location == AppRoutes.style
                  ? [for (final partIndex in star.selectedParts) star.parts[partIndex].leds]
                  : const [],
              ringedCorner: star.calibrationCorner,
              isEditing: star.calibrationCorner != null,
              hasGlow: star.hasPreviewGlow,
              hasDots: star.hasPreviewDots,
              glowStrength: star.previewGlowStrength,
              ledSize: star.previewLedSize,
              hasNumbers: star.hasPreviewNumbers,
              onCornerPicked: (corner, touched) {
                _draggedCorner = corner;
                _dragGrip = star.geometry.cornerPoints[corner] - touched;
                star.rememberShape(); // the whole drag is one step to undo
                star.showCalibrationLeds(corner);
              },
              onCornerMoved: (point) {
                if (_draggedCorner != null) star.moveCorner(_draggedCorner!, point + _dragGrip);
              },
              onTouchEnded: () => _draggedCorner = null,
              onLedTouched: (led, {required isFirstTouch}) {
                if (isPainting && star.calibrationCorner == null) {
                  ref.read(shapePlayerProvider).stopShape();
                  star.paintWithBrush(led);
                }
                if (widget.location == AppRoutes.style && isFirstTouch && star.parts.length > 1) {
                  star.togglePart(star.parts.indexWhere((part) => part.leds.contains(led)));
                }
              },
            ),
          ),
        ),
        if (!star.isReachable && !star.isLoading)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'No star answered at ${star.host}.',
                    style: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                TextButton(onPressed: star.loadStar, child: const Text('Try again')),
                FilledButton.tonal(
                  onPressed: () => context.go('${AppRoutes.welcome}?only=find'),
                  child: const Text('Find star'),
                ),
              ],
            ),
          )
        // an animation keeps playing on every tab, so it can be stopped from every tab
        else if (player.activeShape.isNotEmpty && widget.location != AppRoutes.play)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '${player.activeShape} is playing',
                style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              TextButton(onPressed: player.stopShape, child: const Text('Stop')),
            ],
          )
        else if (stageHint != null && isRoomy)
          Text(stageHint, style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
          child: Semantics(
            label: 'Brightness',
            child: ReleaseSlider(
              value: star.brightness.toDouble(),
              min: 1,
              leading: Icon(Icons.brightness_6_outlined, color: scheme.onSurfaceVariant),
              onReleased: (brightness) => star.postState({'bri': brightness.round()}),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final star = ref.watch(starProvider);
    // editing the shape happens on the star itself, so give it room: bring a raised sheet back down
    ref.listen(starProvider.select((star) => star.calibrationCorner != null), (_, isEditing) {
      if (isEditing && _sheetController.isAttached && _sheetController.size > _restingSize) {
        _sheetController.animateTo(
          _restingSize,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
    });
    final scheme = Theme.of(context).colorScheme;
    final tabIndex = _tabs.indexWhere((tab) => tab.$1 == widget.location).clamp(0, _tabs.length - 1);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    if (MediaQuery.sizeOf(context).width >= 600) {
      return Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              NavigationRail(
                selectedIndex: tabIndex,
                labelType: NavigationRailLabelType.all,
                backgroundColor: scheme.surface,
                onDestinationSelected: _openTab,
                destinations: [
                  for (final (_, icon, selectedIcon, label) in _tabs)
                    NavigationRailDestination(icon: Icon(icon), selectedIcon: Icon(selectedIcon), label: Text(label)),
                ],
              ),
              Expanded(child: _buildStage(star, isRoomy: true)),
              // a readable width for the controls, however wide the window
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Material(
                  color: scheme.surfaceContainerLow,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(top: Spacing.lg, bottom: Spacing.lg),
                    child: widget.child,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final pageHeight = constraints.maxHeight;
            final peekSize = ((_sheetHeaderHeight + bottomInset) / pageHeight).clamp(0.1, 0.3);
            return Stack(
              children: [
                // the star takes whatever the sheet leaves
                ValueListenableBuilder<double>(
                  valueListenable: _sheetSize,
                  builder: (context, sheetSize, _) => Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: pageHeight * (1 - sheetSize),
                    // Pulling the star down reads it again from the star: for a look changed
                    // elsewhere, or a star that did not answer. Not while painting or editing
                    // corners, where a drag on the star means something else.
                    child: RefreshIndicator(
                      onRefresh: () async {
                        await star.loadStar();
                        if (star.isReachable) await star.loadPresets();
                      },
                      child: SingleChildScrollView(
                        physics: (widget.location == AppRoutes.play && star.isPainting) || star.calibrationCorner != null
                            ? const NeverScrollableScrollPhysics()
                            : const AlwaysScrollableScrollPhysics(),
                        child: SizedBox(
                          height: pageHeight * (1 - sheetSize),
                          child: _buildStage(star, isRoomy: sheetSize < 0.6),
                        ),
                      ),
                    ),
                  ),
                ),
                DraggableScrollableSheet(
                  controller: _sheetController,
                  initialChildSize: _restingSize,
                  minChildSize: peekSize,
                  maxChildSize: _fullSize,
                  snap: true,
                  snapSizes: const [_restingSize],
                  builder: (context, scrollController) => Material(
                    color: scheme.surfaceContainerLow,
                    clipBehavior: Clip.antiAlias,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                    ),
                    child: CustomScrollView(
                      controller: scrollController,
                      slivers: [
                        SliverPersistentHeader(
                          pinned: true,
                          delegate: _SheetHeader(
                            color: scheme.surfaceContainerLow,
                            handleColor: scheme.onSurfaceVariant,
                            tabIndex: tabIndex,
                            onTabSelected: _openTab,
                          ),
                        ),
                        // breathing room under the tabs; also keeps the first title out of the collapsed sheet
                        const SliverToBoxAdapter(child: SizedBox(height: Spacing.lg)),
                        SliverToBoxAdapter(child: widget.child),
                        SliverToBoxAdapter(child: SizedBox(height: bottomInset + Spacing.lg)),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The part of the sheet that never scrolls away: a drag handle and the tabs.
class _SheetHeader extends SliverPersistentHeaderDelegate {
  _SheetHeader({
    required this.color,
    required this.handleColor,
    required this.tabIndex,
    required this.onTabSelected,
  });

  final Color color;
  final Color handleColor;
  final int tabIndex;
  final ValueChanged<int> onTabSelected;

  @override
  double get minExtent => _sheetHeaderHeight;

  @override
  double get maxExtent => _sheetHeaderHeight;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => ColoredBox(
    color: color,
    child: Column(
      children: [
        Container(
          width: 32,
          height: 4,
          margin: const EdgeInsets.only(top: Spacing.sm + Spacing.xs, bottom: Spacing.sm),
          decoration: ShapeDecoration(
            color: handleColor.withValues(alpha: 0.4),
            shape: const StadiumBorder(),
          ),
        ),
        // the navigation bar pads for the system gesture area; here it sits mid-screen
        MediaQuery.removePadding(
          context: context,
          removeBottom: true,
          child: NavigationBar(
            height: 68,
            selectedIndex: tabIndex,
            onDestinationSelected: onTabSelected,
            destinations: [
              for (final (_, icon, selectedIcon, label) in _tabs)
                NavigationDestination(icon: Icon(icon), selectedIcon: Icon(selectedIcon), label: label),
            ],
          ),
        ),
      ],
    ),
  );

  @override
  bool shouldRebuild(_SheetHeader oldDelegate) =>
      oldDelegate.tabIndex != tabIndex || oldDelegate.color != color;
}

/// Breathes the star's grey outline while the app waits for its colours, so a slow
/// connection does not look like a star that is switched off. It starts only after
/// a moment, since a quick connection needs no sign, and gives up after a while: a
/// star that never sends colours should sit still.
class _WaitingPulse extends StatefulWidget {
  const _WaitingPulse({required this.isWaiting, required this.child});

  final bool isWaiting;
  final Widget child;

  @override
  State<_WaitingPulse> createState() => _WaitingPulseState();
}

class _WaitingPulseState extends State<_WaitingPulse> with SingleTickerProviderStateMixin {
  late final _breath = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  Timer? _startTimer;
  Timer? _giveUpTimer;

  @override
  void initState() {
    super.initState();
    if (widget.isWaiting) _startWaiting();
  }

  @override
  void didUpdateWidget(_WaitingPulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isWaiting == oldWidget.isWaiting) return;
    if (widget.isWaiting) {
      _startWaiting();
    } else {
      _stopWaiting();
    }
  }

  void _startWaiting() {
    _startTimer = Timer(const Duration(milliseconds: 600), () => _breath.repeat(reverse: true));
    _giveUpTimer = Timer(const Duration(seconds: 12), _stopWaiting);
  }

  void _stopWaiting() {
    _startTimer?.cancel();
    _giveUpTimer?.cancel();
    _breath.animateTo(0, duration: const Duration(milliseconds: 200));
  }

  @override
  void dispose() {
    _startTimer?.cancel();
    _giveUpTimer?.cancel();
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // with animations switched off on the phone, the outline simply waits
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return FadeTransition(opacity: Tween<double>(begin: 1, end: 0.35).animate(_breath), child: widget.child);
  }
}
