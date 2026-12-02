import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/router.dart';
import '../../app/theme.dart';
import '../../core/star_geometry.dart';
import '../../core/widgets/common.dart';
import '../../data/star.dart';
import 'camera_mapper.dart';
import '../../data/wled_releases.dart';

/// Ready-made shapes to start from. Each answers the corners for a number of points
/// and an inner-corner depth; from there any corner can be dragged by hand.
final shapePresets = <String, List<Offset> Function(int pointCount, double innerRatio)>{
  'Star': (pointCount, innerRatio) => StarGeometry.listStarCorners(List.filled(pointCount, 1.0), innerRatio),
  // every other ray shorter, as on a starburst
  'Long and short': (pointCount, innerRatio) => StarGeometry.listStarCorners([
    for (var point = 0; point < pointCount; point++) point.isEven ? 1.0 : 0.6,
  ], innerRatio),
  // the Christmas star: eight rays, tall top and bottom, shorter sides, stubby diagonals
  'Bethlehem': (pointCount, innerRatio) =>
      StarGeometry.listStarCorners(const [1, 0.5, 0.7, 0.5, 1, 0.5, 0.7, 0.5], math.min(innerRatio, 0.25)),
  // straight lines from tip to tip that cross in the middle, like a star bent from one wire
  'Crossed': (pointCount, innerRatio) {
    final tipCount = pointCount.isOdd ? pointCount : pointCount + 1; // an even count would never reach half the tips
    return [
      for (var visit = 0; visit < tipCount; visit++)
        Offset.fromDirection((-90 + (visit * 2 % tipCount) * 360 / tipCount) * math.pi / 180, 100),
    ];
  },
};

/// The connected star: its shape, which LED sits on each corner, and forgetting it.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  late final StarController _star;

  /// The star's health figures, read when "About this star" is opened.
  Future<({int wifiSignal, int powerMilliamps, int powerLimitMilliamps, Duration uptime, String wledVersion, int freeMemory})?>? _health;

  /// WLED's newest release, asked for when "About this star" is opened.
  Future<String?>? _latestWledVersion;

  @override
  void initState() {
    super.initState();
    _star = ref.read(starProvider);
  }

  Future<void> _restartStar() async {
    final isConfirmed = await confirmAction(
      context,
      title: 'Restart this star?',
      message: 'It goes dark for a few seconds and comes back with its startup preset.',
      confirmLabel: 'Restart',
    );
    if (!isConfirmed) return;
    await _star.restartStar();
    if (mounted) showSnack(context, 'Restarting. Pull the star down to refresh in a few seconds.');
  }

  @override
  void dispose() {
    // leaving mid-edit puts the star's effect back, and a shape that was tried but
    // not saved goes back to the one on the star
    if (_star.calibrationCorner != null) Future.microtask(_star.endCalibration);
    if (_star.hasUnsavedShape) Future.microtask(_star.loadStar);
    super.dispose();
  }

  Future<void> _renameStar() async {
    final newName = await askForName(
      context,
      title: 'Rename this star',
      label: 'Star name',
      currentName: _star.starName,
      helperText: 'Shown at the top of the app and in WLED',
      capitalization: TextCapitalization.words,
    );
    if (newName == null || newName.isEmpty || newName == _star.starName) return;
    final isRenamed = await _star.renameStar(newName);
    if (mounted) showSnack(context, isRenamed ? 'Renamed to "$newName"' : 'Could not rename the star');
  }

  Future<void> _saveBackup() async {
    final backupText = await _star.exportBackup();
    if (!mounted) return;
    if (backupText == null) {
      showSnack(context, 'Could not read the star for a backup');
      return;
    }
    // a file in the app's own temporary folder, handed to the share sheet to save or send
    final starName = _star.starName.isEmpty ? 'star' : _star.starName.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-');
    final backupFile = File('${(await getTemporaryDirectory()).path}/$starName-backup-${DateTime.now().toIso8601String().substring(0, 10)}.json');
    await backupFile.writeAsString(backupText);
    await SharePlus.instance.share(ShareParams(files: [XFile(backupFile.path, mimeType: 'application/json')]));
  }

  Future<void> _restoreBackup() async {
    final pickedFiles = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['json']);
    final pickedPath = pickedFiles.firstOrNull?.path;
    if (pickedPath == null || !mounted) return;
    final isConfirmed = await confirmAction(
      context,
      icon: Icons.settings_backup_restore,
      title: 'Restore this backup?',
      message:
          'It replaces the presets, playlists, gradients, schedule and shape on '
          '${_star.starName.isEmpty ? 'this star' : _star.starName}. What is on the star now cannot be brought back.',
      confirmLabel: 'Restore',
    );
    if (!isConfirmed) return;
    final problem = await _star.restoreBackup(await File(pickedPath).readAsString());
    if (mounted) showSnack(context, problem ?? 'Backup restored');
  }

  Future<void> _saveSetup() async {
    final isSaved = await _star.saveCalibration();
    if (!mounted) return;
    showSnack(context, isSaved ? 'Setup saved to the star' : 'Could not save the setup');
    if (isSaved && _star.calibrationCorner != null) await _star.endCalibration();
  }

  Future<void> _disconnectStar() async {
    final hasOtherStars = _star.savedStars.length > 1;
    final isConfirmed = await confirmAction(
      context,
      icon: Icons.link_off,
      title: 'Disconnect this star?',
      message:
          'The app will forget the star at ${_star.host}'
          '${hasOtherStars ? ' and move to your next star' : ', clear your favourites and go back to the first setup'}. '
          'The star keeps its presets, schedule and setup.',
      confirmLabel: 'Disconnect',
      cancelLabel: 'Stay connected',
    );
    if (!isConfirmed) return;
    // leave the star showing its own effect, not the corner markers
    if (_star.calibrationCorner != null) await _star.endCalibration();
    final isOnAnotherStar = await _star.disconnectStar();
    if (mounted) context.go(isOnAnotherStar ? AppRoutes.style : AppRoutes.welcome);
  }

  Future<void> _resetStar() async {
    final choice = await showDialog<_ResetChoice>(
      context: context,
      builder: (context) => _ResetStarDialog(
        starName: _star.starName.isEmpty ? 'this star' : _star.starName,
        onBackupWanted: _saveBackup,
      ),
    );
    if (choice == null || !mounted) return;
    showSnack(context, 'Resetting…');
    // leave the star showing its own effect, not the corner markers
    if (_star.calibrationCorner != null) await _star.endCalibration();
    final failed = await _star.resetStar(
      isResettingLook: choice.isResettingLook,
      isResettingShape: choice.isResettingShape,
      isResettingTimers: choice.isResettingTimers,
      isResettingGradients: choice.isResettingGradients,
      isResettingPresets: choice.isResettingPresets,
    );
    if (!mounted) return;
    showSnack(context, failed.isEmpty ? 'The star is reset' : 'Could not reset: ${failed.join(', ')}');
  }

  @override
  Widget build(BuildContext context) {
    final star = ref.watch(starProvider);
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final geometry = star.geometry;
    final selectedCorner = star.calibrationCorner;

    if (!star.isReachable) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
        child: Section(
          title: 'Your star',
          children: [
            HintText('Not connected. No star answered at ${star.host}.'),
            ButtonRow(
              children: [
                FilledButton.icon(
                  onPressed: () => context.go('${AppRoutes.welcome}?only=find'),
                  icon: const Icon(Icons.search),
                  label: const Text('Find star'),
                ),
                OutlinedButton(onPressed: star.loadStar, child: const Text('Try again')),
              ],
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The name sits next to its Rename button, so it is plain what gets renamed.
          // The address is not edited: it changes by disconnecting and finding the star again.
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(star.starName.isEmpty ? 'Star' : star.starName, style: textTheme.titleMedium),
                    Text(
                      'Connected · ${star.host}',
                      style: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: _renameStar,
                tooltip: 'Rename star',
                icon: const Icon(Icons.edit_outlined),
              ),
            ],
          ),
          const SizedBox(height: Spacing.xl),
          Section(
            title: 'Shape',
            children: [
              if (selectedCorner == null) ...[
                const HintText('The path the LED strip follows. Match it to your real star.'),
                FilledButton.tonalIcon(
                  onPressed: () => star.showCalibrationLeds(0),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit corners by hand'),
                ),
                const SizedBox(height: Spacing.sm),
                // presets are for the first setup of a star, so they stay out of the way
                OutlinedButton.icon(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    useRootNavigator: true, // over the whole screen, not just this tab's area
                    showDragHandle: true,
                    isScrollControlled: true,
                    barrierColor: Colors.transparent, // the star above shows each change as it is made
                    builder: (context) => const _PresetSheet(),
                  ),
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: const Text('Start from a preset'),
                ),
                const SizedBox(height: Spacing.sm),
                // the camera sees where each LED is, so nothing has to be matched by hand
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context, rootNavigator: true).push(
                    MaterialPageRoute<bool>(builder: (context) => const CameraMapperScreen()),
                  ),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Map with the camera'),
                ),
              ]
              else ...[
                const HintText(
                  'Drag a corner on the star above to move it. Its LED lights white on the real star; step it until it sits on that corner. The filled mark is where the strip starts.',
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Corner ${selectedCorner + 1} of ${geometry.cornerCount}',
                        style: textTheme.bodyLarge,
                      ),
                    ),
                    IconButton.filledTonal(
                      onPressed: () => star.stepCalibrationLed(selectedCorner, -1),
                      tooltip: 'Previous LED',
                      icon: const Icon(Icons.remove),
                    ),
                    SizedBox(
                      width: 88,
                      child: Text(
                        'LED ${geometry.cornerLeds[selectedCorner]}',
                        textAlign: TextAlign.center,
                        style: textTheme.titleMedium,
                      ),
                    ),
                    IconButton.filledTonal(
                      onPressed: () => star.stepCalibrationLed(selectedCorner, 1),
                      tooltip: 'Next LED',
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
                const SizedBox(height: Spacing.sm),
                ButtonRow(
                  children: [
                    OutlinedButton.icon(
                      onPressed: () {
                        final newCorner = star.addCornerAfter(selectedCorner);
                        if (newCorner == null) {
                          showSnack(context, 'The path ends at this corner');
                        } else {
                          star.showCalibrationLeds(newCorner);
                        }
                      },
                      icon: const Icon(Icons.add),
                      label: const Text('Add after'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        if (star.removeCorner(selectedCorner)) {
                          star.showCalibrationLeds(math.min(selectedCorner, star.geometry.cornerCount - 1));
                        } else {
                          showSnack(context, 'A shape needs three corners');
                        }
                      },
                      icon: const Icon(Icons.remove),
                      label: const Text('Remove'),
                    ),
                  ],
                ),
                const SizedBox(height: Spacing.sm),
                ButtonRow(
                  children: [
                    OutlinedButton.icon(
                      onPressed: star.canUndoShape ? star.undoShape : null,
                      icon: const Icon(Icons.undo),
                      label: const Text('Undo'),
                    ),
                    OutlinedButton.icon(
                      // only a closed path has a left side to match its right
                      onPressed: geometry.isClosed ? star.mirrorShape : null,
                      icon: const Icon(Icons.flip),
                      label: const Text('Mirror'),
                    ),
                  ],
                ),
                SwitchRow(
                  label: 'Closed loop',
                  hint: 'The strip comes back to its first corner',
                  value: geometry.isClosed,
                  onChanged: (isClosed) => star.setPathClosed(isClosed: isClosed),
                ),
                OutlinedButton(onPressed: star.endCalibration, child: const Text('Done editing')),
              ],
              if (star.hasUnsavedShape) ...[
                const SizedBox(height: Spacing.md),
                FilledButton(onPressed: _saveSetup, child: const Text('Save setup to the star')),
              ],
            ],
          ),
          Section(
            title: 'Preview',
            children: [
              const HintText('How the star is drawn at the top of the app. Kept on this phone.'),
              SwitchRow(
                label: 'Live colours',
                hint: 'Follow what the star is showing. Off saves battery and spares the star the work.',
                value: star.isPreviewLive,
                onChanged: (isLive) => star.changePreview(isLive: isLive),
              ),
              SwitchRow(
                label: 'Diffuser',
                hint: 'A soft glow round every LED',
                value: star.hasPreviewGlow,
                onChanged: (hasGlow) => star.changePreview(hasGlow: hasGlow),
              ),
              // how strong, only while there is a glow to set
              if (star.hasPreviewGlow) ...[
                SegmentedButton<double>(
                  segments: const [
                    ButtonSegment(value: 0.6, label: Text('Soft')),
                    ButtonSegment(value: 1, label: Text('Medium')),
                    ButtonSegment(value: 1.6, label: Text('Strong')),
                  ],
                  selected: {star.previewGlowStrength},
                  showSelectedIcon: false,
                  onSelectionChanged: (picked) => star.changePreview(glowStrength: picked.first),
                ),
                const SizedBox(height: Spacing.sm),
              ],
              SwitchRow(
                label: 'LED dots',
                hint: 'Each LED as its own dot. Off draws the strip as one smooth line.',
                value: star.hasPreviewDots,
                onChanged: (hasDots) => star.changePreview(hasDots: hasDots),
              ),
              const FieldLabel('LED size'),
              Row(
                children: [
                  Expanded(
                    child: Slider(
                      value: star.previewLedSize,
                      min: 0.6,
                      max: 1.6,
                      onChanged: (ledSize) => star.changePreview(ledSize: ledSize),
                    ),
                  ),
                  IconButton(
                    // back to the usual size; nothing to undo while it is already there
                    onPressed: star.previewLedSize == 1 ? null : () => star.changePreview(ledSize: 1),
                    tooltip: 'Reset LED size',
                    icon: const Icon(Icons.restart_alt),
                  ),
                ],
              ),
              SwitchRow(
                label: 'LED numbers',
                hint: 'Beside the star while you edit its corners',
                value: star.hasPreviewNumbers,
                onChanged: (hasNumbers) => star.changePreview(hasNumbers: hasNumbers),
              ),
            ],
          ),
          Section(
            title: 'Backup',
            children: [
              const HintText('Presets, playlists, gradients, the schedule and the shape, in one file. Restore it to this star or to another.'),
              ButtonRow(
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _saveBackup,
                    icon: const Icon(Icons.ios_share),
                    label: const Text('Save a backup'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _restoreBackup,
                    icon: const Icon(Icons.settings_backup_restore),
                    label: const Text('Restore'),
                  ),
                ],
              ),
            ],
          ),
          // read from the star only when opened: it is rarely looked at
          Material(
            type: MaterialType.transparency,
            child: ExpansionTile(
              title: const Text('About this star'),
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              onExpansionChanged: (isOpen) {
                if (!isOpen) return;
                setState(() {
                  _health = star.loadHealth();
                  _latestWledVersion ??= WledReleases.readLatestVersion();
                });
              },
              children: [
                FutureBuilder(
                  future: _health,
                  builder: (context, snapshot) {
                    final health = snapshot.data;
                    if (snapshot.connectionState != ConnectionState.done) return const LinearProgressIndicator();
                    if (health == null) return const HintText('Could not read this from the star.');
                    final uptime = health.uptime;
                    return Column(
                      children: [
                        for (final (label, value) in [
                          ('Wi-Fi signal', '${health.wifiSignal}%'),
                          (
                            'Power draw',
                            health.powerLimitMilliamps > 0
                                ? '${health.powerMilliamps} of ${health.powerLimitMilliamps} mA'
                                : '${health.powerMilliamps} mA',
                          ),
                          (
                            'Running for',
                            uptime.inDays > 0
                                ? '${uptime.inDays} d ${uptime.inHours % 24} h'
                                : '${uptime.inHours} h ${uptime.inMinutes % 60} min',
                          ),
                          ('LEDs', '${geometry.ledCount}'),
                          ('WLED version', health.wledVersion),
                          ('Free memory', '${(health.freeMemory / 1024).toStringAsFixed(1)} KB'),
                        ])
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(label, style: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                                ),
                                Text(value, style: textTheme.bodyMedium),
                              ],
                            ),
                          ),
                        FutureBuilder(
                          future: _latestWledVersion,
                          builder: (context, latest) {
                            final latestVersion = latest.data;
                            if (latestVersion == null || !WledReleases.isNewer(latestVersion, health.wledVersion)) {
                              return const SizedBox.shrink();
                            }
                            return HintText('WLED $latestVersion is out. Update the star from its own page: Config, then Security & Updates.');
                          },
                        ),
                        const SizedBox(height: Spacing.md),
                        DropdownMenu<int>(
                          key: ValueKey('fade ${star.fadeTenths}'),
                          initialSelection: star.fadeTenths,
                          label: const Text('Fade between looks'),
                          expandedInsets: EdgeInsets.zero,
                          dropdownMenuEntries: [
                            for (final tenths in {0, 7, 20, 50, 100, star.fadeTenths}.toList()..sort())
                              DropdownMenuEntry(
                                value: tenths,
                                label: tenths == 0 ? 'Instant' : '${(tenths / 10).toStringAsFixed(tenths % 10 == 0 ? 0 : 1)} seconds',
                              ),
                          ],
                          onSelected: (tenths) {
                            if (tenths != null) star.setFadeTime(tenths);
                          },
                        ),
                        const SizedBox(height: Spacing.md),
                        DropdownMenu<int>(
                          key: ValueKey('power ${health.powerLimitMilliamps}'),
                          initialSelection: health.powerLimitMilliamps,
                          label: const Text('Power limit'),
                          expandedInsets: EdgeInsets.zero,
                          dropdownMenuEntries: [
                            for (final milliamps in {500, 1000, 1500, 2000, 3000, 5000, health.powerLimitMilliamps}.toList()..sort())
                              if (milliamps > 0) DropdownMenuEntry(value: milliamps, label: '$milliamps mA'),
                          ],
                          onSelected: (milliamps) async {
                            if (milliamps == null || milliamps == health.powerLimitMilliamps) return;
                            final isSaved = await star.setPowerLimit(milliamps);
                            if (!context.mounted) return;
                            showSnack(context, isSaved ? 'Power limit is now $milliamps mA' : 'Could not change the power limit');
                            setState(() => _health = star.loadHealth());
                          },
                        ),
                        const SizedBox(height: Spacing.xs),
                        const HintText('The star dims itself to stay under this. Never set it above what the power supply can give.'),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: _restartStar,
                            icon: const Icon(Icons.restart_alt),
                            label: const Text('Restart this star'),
                          ),
                        ),
                        const SizedBox(height: Spacing.sm),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
          const Divider(),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _resetStar,
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              icon: const Icon(Icons.cleaning_services_outlined),
              label: const Text('Reset this star'),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _disconnectStar,
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              icon: const Icon(Icons.link_off),
              label: const Text('Disconnect this star'),
            ),
          ),
        ],
      ),
    );
  }
}

typedef _ResetChoice = ({
  bool isResettingLook,
  bool isResettingShape,
  bool isResettingTimers,
  bool isResettingGradients,
  bool isResettingPresets,
});

/// Asks what to put back to plain on the star. Pops with the choice, or with
/// nothing when cancelled.
class _ResetStarDialog extends StatefulWidget {
  const _ResetStarDialog({required this.starName, required this.onBackupWanted});

  final String starName;
  final VoidCallback onBackupWanted;

  @override
  State<_ResetStarDialog> createState() => _ResetStarDialogState();
}

class _ResetStarDialogState extends State<_ResetStarDialog> {
  var _isResettingLook = true;
  var _isResettingShape = true;
  var _isResettingTimers = true;
  var _isResettingGradients = true;
  // off unless asked for: the star's button and its timers may be using presets
  var _isResettingPresets = false;

  Widget _buildChoice(String label, String hint, bool isTicked, ValueChanged<bool> onChanged) => CheckboxListTile(
    value: isTicked,
    onChanged: (isNowTicked) => setState(() => onChanged(isNowTicked ?? false)),
    title: Text(label),
    subtitle: Text(hint),
    dense: true,
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
  );

  @override
  Widget build(BuildContext context) {
    final isAnythingTicked =
        _isResettingLook || _isResettingShape || _isResettingTimers || _isResettingGradients || _isResettingPresets;
    return AlertDialog(
      icon: const Icon(Icons.cleaning_services_outlined),
      title: Text('Reset ${widget.starName}?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'The star stays connected and keeps its name, Wi-Fi and LED setup. What you reset cannot be brought back.',
            ),
            const SizedBox(height: Spacing.sm),
            _buildChoice('Look', 'One whole part in plain white, paint cleared', _isResettingLook, (isTicked) => _isResettingLook = isTicked),
            _buildChoice('Shape', 'Back to the plain five-point star and guessed corner LEDs', _isResettingShape, (isTicked) => _isResettingShape = isTicked),
            _buildChoice('Timers', 'Removes every timer', _isResettingTimers, (isTicked) => _isResettingTimers = isTicked),
            _buildChoice('Gradients', 'Deletes your own palettes', _isResettingGradients, (isTicked) => _isResettingGradients = isTicked),
            _buildChoice(
              'Presets and playlists',
              'Deletes them all, the startup preset too. A button on the star may be using one.',
              _isResettingPresets,
              (isTicked) => _isResettingPresets = isTicked,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: widget.onBackupWanted,
                icon: const Icon(Icons.ios_share),
                label: const Text('Save a backup first'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton.tonal(
          onPressed: isAnythingTicked
              ? () => Navigator.pop<_ResetChoice>(context, (
                  isResettingLook: _isResettingLook,
                  isResettingShape: _isResettingShape,
                  isResettingTimers: _isResettingTimers,
                  isResettingGradients: _isResettingGradients,
                  isResettingPresets: _isResettingPresets,
                ))
              : null,
          child: const Text('Reset'),
        ),
      ],
    );
  }
}

/// Presets for a star's first setup: pick one, set its points and depth, and watch
/// the star above change. Applying one replaces the current shape, hand edits included.
class _PresetSheet extends ConsumerStatefulWidget {
  const _PresetSheet();

  @override
  ConsumerState<_PresetSheet> createState() => _PresetSheetState();
}

class _PresetSheetState extends ConsumerState<_PresetSheet> {
  // What the controls show. Kept here, not read back from the drawing: a crossed
  // star or a hand-dragged one has no single point count or depth to read.
  String? _presetName;
  late int _pointCount;
  late double _innerRatio;

  @override
  void initState() {
    super.initState();
    final geometry = ref.read(starProvider).geometry;
    _pointCount = geometry.pointCount;
    _innerRatio = geometry.innerRatio;
  }

  void _applyPreset({String? presetName, int? pointCount, double? innerRatio}) {
    setState(() {
      _presetName = presetName ?? _presetName ?? 'Star';
      // the Christmas star is always eight rays
      _pointCount = _presetName == 'Bethlehem' ? 8 : pointCount ?? _pointCount;
      // long and short rays only alternate all the way round with an even number
      if (_presetName == 'Long and short' && _pointCount.isOdd) _pointCount++;
      _innerRatio = innerRatio ?? _innerRatio;
    });
    ref.read(starProvider).applyShape(shapePresets[_presetName]!(_pointCount, _innerRatio));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final isFixedCount = _presetName == 'Bethlehem';
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Start from a preset', style: textTheme.titleLarge),
            const SizedBox(height: Spacing.sm),
            const HintText('Picking one replaces the current shape. Fine-tune it afterwards by editing the corners.'),
            Wrap(
              spacing: Spacing.sm,
              children: [
                for (final presetName in shapePresets.keys)
                  ChoiceChip(
                    label: Text(presetName),
                    selected: presetName == _presetName,
                    onSelected: (_) => _applyPreset(presetName: presetName),
                  ),
              ],
            ),
            const SizedBox(height: Spacing.sm),
            Row(
              children: [
                Expanded(child: Text('Points', style: textTheme.bodyLarge)),
                IconButton.filledTonal(
                  onPressed: _pointCount > 3 && !isFixedCount ? () => _applyPreset(pointCount: _pointCount - 1) : null,
                  tooltip: 'One point fewer',
                  icon: const Icon(Icons.remove),
                ),
                SizedBox(
                  width: 56,
                  child: Text('$_pointCount', textAlign: TextAlign.center, style: textTheme.titleLarge),
                ),
                IconButton.filledTonal(
                  onPressed: _pointCount < 16 && !isFixedCount ? () => _applyPreset(pointCount: _pointCount + 1) : null,
                  tooltip: 'One point more',
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            const FieldLabel('How deep the inner corners sit'),
            Slider(
              value: _innerRatio.clamp(0.1, 0.9),
              min: 0.1,
              max: 0.9,
              onChanged: (innerRatio) => _applyPreset(innerRatio: innerRatio),
            ),
            FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
          ],
        ),
      ),
    );
  }
}
