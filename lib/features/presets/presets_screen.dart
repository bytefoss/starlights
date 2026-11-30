import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/widgets/common.dart';
import '../../data/star.dart';

const _playlistDurations = [
  (10, '10 seconds'),
  (30, '30 seconds'),
  (60, '1 minute'),
  (300, '5 minutes'),
  (900, '15 minutes'),
  (3600, '1 hour'),
];

/// The presets stored on the star: apply, save, delete, choose the startup one,
/// and string several into a playlist.
class PresetsScreen extends ConsumerStatefulWidget {
  const PresetsScreen({super.key});

  @override
  ConsumerState<PresetsScreen> createState() => _PresetsScreenState();
}

class _PresetsScreenState extends ConsumerState<PresetsScreen> {
  @override
  void initState() {
    super.initState();
    Future.microtask(ref.read(starProvider).loadPresets);
  }

  Future<void> _savePreset() async {
    final presetName = await askForName(context, title: 'Save this look', label: 'Preset name');
    if (presetName == null || presetName.isEmpty) return;
    await ref.read(starProvider).savePreset(presetName);
    if (mounted) showSnack(context, 'Saved "$presetName"');
  }

  Future<void> _renamePreset(int presetId, String currentName) async {
    final newName = await askForName(context, title: 'Rename preset', label: 'Preset name', currentName: currentName);
    if (newName == null || newName.isEmpty || newName == currentName) return;
    await ref.read(starProvider).renamePreset(presetId, newName);
    if (mounted) showSnack(context, 'Renamed to "$newName"');
  }

  /// Makes a playlist, or with [editing] changes that one.
  Future<void> _editPlaylist({({int id, Map<String, dynamic> preset})? editing}) async {
    final star = ref.read(starProvider);
    // a playlist steps through plain presets: not other playlists, the schedule's
    // off switch, or painted ones
    final candidates = [
      for (final entry in star.visiblePresets)
        if (entry.preset['playlist'] == null &&
            entry.preset['n'] != scheduleOffPresetName &&
            !StarController.isPaintedPreset(entry.preset))
          (id: entry.id, name: '${entry.preset['n']}'.trim()),
    ];
    final playlist = await showModalBottomSheet<_NewPlaylist>(
      context: context,
      useRootNavigator: true, // over the whole screen, not just this tab's area
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _PlaylistSheet(candidates: candidates, editing: editing?.preset),
    );
    if (playlist == null) return;
    await star.savePlaylist(
      playlist.name,
      playlist.presetIds,
      playlist.stepSeconds,
      isShuffled: playlist.isShuffled,
      replacingPresetId: editing?.id,
    );
    if (mounted) showSnack(context, 'Saved playlist "${playlist.name}"');
  }

  Future<void> _deletePreset(int presetId, String presetName) async {
    final star = ref.read(starProvider);
    final isConfirmed = await confirmAction(
      context,
      icon: Icons.delete_outline,
      title: 'Delete preset?',
      message: '"$presetName" will be removed from the star. This cannot be undone.',
      confirmLabel: 'Delete',
      cancelLabel: 'Keep',
    );
    if (!isConfirmed) return;
    final isPlayingNow = presetId == star.currentPlaylistId;
    await star.deletePreset(presetId);
    if (mounted) showSnack(context, isPlayingNow ? 'Deleted. Tap a preset to stop it playing' : 'Preset deleted');
  }

  Future<void> _setBootPreset(int presetId, Map<String, dynamic> preset) async {
    final isSet = await ref.read(starProvider).setBootPreset(presetId);
    if (!mounted) return;
    showSnack(
      context,
      !isSet
          ? 'Could not change the startup preset'
          : StarController.isPaintedPreset(preset)
          ? 'Set, but painted presets can start blank'
          : '"${'${preset['n']}'.trim()}" will show at startup',
    );
  }

  @override
  Widget build(BuildContext context) {
    final star = ref.watch(starProvider);
    final scheme = Theme.of(context).colorScheme;
    final namedPresets = star.visiblePresets;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ButtonRow(
            children: [
              FilledButton.icon(
                onPressed: _savePreset,
                icon: const Icon(Icons.add),
                label: const Text('Save this look'),
              ),
              FilledButton.tonalIcon(
                onPressed: _editPlaylist,
                icon: const Icon(Icons.playlist_add),
                label: const Text('New playlist'),
              ),
            ],
          ),
          const SizedBox(height: Spacing.md),
          if (namedPresets.isEmpty) const HintText('No presets on the star yet.'),
          for (final entry in namedPresets)
            Builder(
              builder: (context) {
                final presetName = '${entry.preset['n']}'.trim();
                final isPaintedLook = star.isPaintedLook(entry.preset);
                final isPlaylist = entry.preset['playlist'] != null && !isPaintedLook;
                final isPlaying = isPlaylist && entry.id == star.currentPlaylistId;
                final isShowing = entry.id == star.currentPresetId;
                final isBootPreset = entry.id == star.bootPresetId;
                final tags = [
                  if (isPlaying) 'Playing' else if (isPlaylist) 'Playlist',
                  if (isPaintedLook) 'Painted',
                  if (isShowing) 'Showing',
                  if (isBootPreset) 'Startup',
                ];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    isPlaylist
                        ? Icons.playlist_play
                        : isPaintedLook
                        ? Icons.brush_outlined
                        : Icons.bookmark_outline,
                  ),
                  title: Text(presetName),
                  subtitle: tags.isEmpty ? null : Text(tags.join(' · ')),
                  selected: isShowing || isPlaying,
                  onTap: () => star.applyPreset(entry.id),
                  trailing: PopupMenuButton<String>(
                    tooltip: 'More for $presetName',
                    onSelected: (choice) => switch (choice) {
                      'startup' => _setBootPreset(entry.id, entry.preset),
                      'rename' => _renamePreset(entry.id, presetName),
                      'edit' => _editPlaylist(editing: entry),
                      _ => _deletePreset(entry.id, presetName),
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'startup',
                        enabled: !isBootPreset,
                        child: Text(isBootPreset ? 'Shown at startup' : 'Show at startup'),
                      ),
                      // a painted look's name is shared with its hidden parts, so it is not renamed
                      if (!isPaintedLook) const PopupMenuItem(value: 'rename', child: Text('Rename')),
                      if (isPlaylist) const PopupMenuItem(value: 'edit', child: Text('Edit playlist')),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete', style: TextStyle(color: scheme.error)),
                      ),
                    ],
                  ),
                );
              },
            ),
          const SizedBox(height: Spacing.sm),
          const HintText('Tap a preset to show it. To stop a playlist, tap any preset.'),
        ],
      ),
    );
  }
}

typedef _NewPlaylist = ({String name, List<int> presetIds, int stepSeconds, bool isShuffled});

/// The form for a new playlist, in its own sheet so the preset list stays clean.
class _PlaylistSheet extends StatefulWidget {
  const _PlaylistSheet({required this.candidates, this.editing});

  final List<({int id, String name})> candidates;

  /// The playlist being changed, or null for a new one.
  final Map<String, dynamic>? editing;

  @override
  State<_PlaylistSheet> createState() => _PlaylistSheetState();
}

class _PlaylistSheetState extends State<_PlaylistSheet> {
  final _nameController = TextEditingController();
  final List<int> _presetIds = []; // in play order
  var _stepSeconds = 60;
  var _isShuffled = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    final editing = widget.editing;
    if (editing == null) return;
    final playlist = editing['playlist'] as Map;
    _nameController.text = '${editing['n']}'.trim();
    _presetIds.addAll([
      for (final presetId in (playlist['ps'] as List).cast<int>())
        if (widget.candidates.any((candidate) => candidate.id == presetId)) presetId,
    ]);
    // WLED counts in tenths of a second; steps of different lengths show the first
    final firstStep = ((playlist['dur'] as List?)?.firstOrNull as num?)?.toInt() ?? 600;
    _stepSeconds = _playlistDurations.any((duration) => duration.$1 * 10 == firstStep) ? firstStep ~/ 10 : 60;
    _isShuffled = playlist['r'] == true || playlist['r'] == 1;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _savePlaylist() {
    final playlistName = _nameController.text.trim();
    if (_presetIds.length < 2) {
      setState(() => _problem = 'Pick at least two presets.');
    } else if (playlistName.isEmpty) {
      setState(() => _problem = 'Give the playlist a name.');
    } else {
      Navigator.pop<_NewPlaylist>(context, (
        name: playlistName,
        presetIds: _presetIds,
        stepSeconds: _stepSeconds,
        isShuffled: _isShuffled,
      ));
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    // keep the form above the keyboard
    padding: EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, MediaQuery.viewInsetsOf(context).bottom + Spacing.lg),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.editing == null ? 'New playlist' : 'Edit playlist', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: Spacing.sm),
          const HintText('Tap presets in the order you want them. The star moves through them and starts again.'),
          Wrap(
            spacing: Spacing.sm,
            children: [
              for (final candidate in widget.candidates)
                FilterChip(
                  label: Text(
                    _presetIds.contains(candidate.id)
                        ? '${_presetIds.indexOf(candidate.id) + 1}. ${candidate.name}'
                        : candidate.name,
                  ),
                  selected: _presetIds.contains(candidate.id),
                  onSelected: (_) => setState(() {
                    if (!_presetIds.remove(candidate.id)) _presetIds.add(candidate.id);
                  }),
                ),
            ],
          ),
          const SizedBox(height: Spacing.md),
          DropdownMenu<int>(
            initialSelection: _stepSeconds,
            label: const Text('Show each one for'),
            expandedInsets: EdgeInsets.zero,
            dropdownMenuEntries: [
              for (final (seconds, label) in _playlistDurations)
                DropdownMenuEntry(value: seconds, label: label),
            ],
            onSelected: (seconds) => _stepSeconds = seconds ?? _stepSeconds,
          ),
          SwitchRow(
            label: 'Shuffle the order',
            value: _isShuffled,
            onChanged: (isShuffled) => setState(() => _isShuffled = isShuffled),
          ),
          TextField(
            controller: _nameController,
            maxLength: 32,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: 'Playlist name', counterText: '', errorText: _problem),
            onSubmitted: (_) => _savePlaylist(),
          ),
          const SizedBox(height: Spacing.md),
          FilledButton(onPressed: _savePlaylist, child: const Text('Save playlist')),
        ],
      ),
    ),
  );
}
