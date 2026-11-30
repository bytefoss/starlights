import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../app/theme.dart';
import '../../core/widgets/common.dart';
import '../../data/star.dart';

const _dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _weekdays = 31; // Monday to Friday
const _weekend = 96; // Saturday and Sunday

String _describeMoment(BuildContext context, StarTimer timer) {
  if (timer.moment == TimerMoment.time) {
    return TimeOfDay(hour: timer.hour, minute: timer.minute).format(context);
  }
  final sunEvent = timer.moment == TimerMoment.sunrise ? 'sunrise' : 'sunset';
  if (timer.minute == 0) return 'At $sunEvent';
  return '${timer.minute.abs()} min ${timer.minute < 0 ? 'before' : 'after'} $sunEvent';
}

String _describeDays(int days) {
  if (days == StarTimer.everyDay) return 'Every day';
  if (days == _weekdays) return 'Weekdays';
  if (days == _weekend) return 'Weekends';
  if (days == 0) return 'No days';
  return [
    for (var day = 0; day < 7; day++)
      if (days & (1 << day) != 0) _dayNames[day],
  ].join(' ');
}

/// The star's timers (each shows a preset or switches off, at a time or at sunrise
/// or sunset, on chosen days) and a sleep timer.
class ScheduleScreen extends ConsumerStatefulWidget {
  const ScheduleScreen({super.key});

  @override
  ConsumerState<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends ConsumerState<ScheduleScreen> {
  StarSchedule? _schedule;
  var _hasFailed = false;
  var _isFindingLocation = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadSchedule);
  }

  Future<void> _loadSchedule() async {
    try {
      final schedule = await ref.read(starProvider).loadSchedule();
      if (!mounted) return;
      setState(() {
        _schedule = schedule;
        _hasFailed = false;
      });
    } catch (error) {
      debugPrint('loadSchedule: $error');
      if (mounted) setState(() => _hasFailed = true);
    }
  }

  // Every change goes to the star at once: the list on screen is the star's.
  Future<void> _saveSchedule(String doneMessage) async {
    final isSaved = await ref.read(starProvider).saveSchedule(_schedule!);
    if (!mounted) return;
    showSnack(context, isSaved ? doneMessage : 'Could not save the schedule');
    await _loadSchedule();
  }

  /// Opens the editor for [editing], or for a new timer.
  Future<void> _editTimer({StarTimer? editing}) async {
    final schedule = _schedule!;
    final star = ref.read(starProvider);
    final presets = [
      for (final entry in star.visiblePresets)
        if (entry.preset['n'] != scheduleOffPresetName) (id: entry.id, name: '${entry.preset['n']}'.trim()),
    ];
    final otherTimers = [
      for (final timer in schedule.timers)
        if (timer != editing) timer,
    ];
    final change = await showModalBottomSheet<({StarTimer? timer})>(
      context: context,
      useRootNavigator: true, // over the whole screen, not just this tab's area
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _TimerSheet(
        editing: editing,
        presets: presets,
        // the star has one sunrise and one sunset timer, and eight timed ones
        isSunriseTaken: otherTimers.any((timer) => timer.moment == TimerMoment.sunrise),
        isSunsetTaken: otherTimers.any((timer) => timer.moment == TimerMoment.sunset),
        isTimedFull: otherTimers.where((timer) => timer.moment == TimerMoment.time).length >= maxTimedTimers,
      ),
    );
    if (change == null) return;
    setState(() {
      if (editing != null) schedule.timers.remove(editing);
      if (change.timer != null) schedule.timers.add(change.timer!);
    });
    await _saveSchedule(change.timer == null ? 'Timer deleted' : 'Timer saved');
  }

  // Sunrise and sunset depend on where the star is. This phone is next to it, so
  // its rough location will do; it goes to the star and nowhere else.
  Future<void> _sendLocation() async {
    setState(() => _isFindingLocation = true);
    String? problem;
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        problem = 'Location access was not allowed';
      } else {
        // the sun moves by minutes over hundreds of kilometres, so an old position is as good as a new one
        final position =
            await Geolocator.getLastKnownPosition() ??
            await Geolocator.getCurrentPosition(
              locationSettings: const LocationSettings(accuracy: LocationAccuracy.low, timeLimit: Duration(seconds: 20)),
            );
        final isSaved = await ref.read(starProvider).setLocation(position.latitude, position.longitude);
        if (isSaved) {
          _schedule?.hasLocation = true;
        } else {
          problem = 'Could not send the location to the star';
        }
      }
    } catch (error) {
      debugPrint('sendLocation: $error');
      problem = 'Could not find this phone\'s location';
    }
    if (!mounted) return;
    setState(() => _isFindingLocation = false);
    showSnack(context, problem ?? 'The star now knows where it is');
  }

  @override
  Widget build(BuildContext context) {
    final star = ref.watch(starProvider);
    final scheme = Theme.of(context).colorScheme;
    final schedule = _schedule;
    final sleepSecondsLeft = star.sleepSecondsLeft;
    String namePreset(int presetId) {
      for (final entry in star.namedPresets) {
        if (entry.id == presetId) return '${entry.preset['n']}'.trim();
      }
      return 'A preset that is gone';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Section(
            title: 'Timers',
            children: [
              if (_hasFailed)
                const HintText('Could not read the schedule from the star.')
              else if (schedule == null)
                const LinearProgressIndicator()
              else ...[
                HintText(
                  schedule.starClock.isEmpty
                      ? 'The star\'s clock is not set yet. Saving a timer sets it.'
                      : 'The star runs these itself. Its clock reads ${schedule.starClock}.',
                ),
                for (final timer in schedule.timers)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      timer.isOff
                          ? Icons.bedtime_outlined
                          : timer.moment == TimerMoment.time
                          ? Icons.schedule
                          : Icons.wb_twilight,
                      color: scheme.onSurfaceVariant,
                    ),
                    title: Text(
                      '${_describeMoment(context, timer)} · ${timer.isOff ? 'Switch off' : namePreset(timer.presetId)}',
                    ),
                    subtitle: Text([
                      _describeDays(timer.days),
                      if (!timer.isAllYear)
                        '${timer.startDay} ${_monthNames[timer.startMonth - 1]} to ${timer.endDay} ${_monthNames[timer.endMonth - 1]}',
                    ].join(' · ')),
                    onTap: () => _editTimer(editing: timer),
                    trailing: Semantics(
                      label: 'Timer on',
                      child: Switch(
                        value: timer.isEnabled,
                        onChanged: (isEnabled) {
                          setState(() => timer.isEnabled = isEnabled);
                          _saveSchedule(isEnabled ? 'Timer on' : 'Timer off');
                        },
                      ),
                    ),
                  ),
                if (schedule.timers.isEmpty) const HintText('No timers yet.'),
                if (!schedule.hasLocation && schedule.timers.any((timer) => timer.moment != TimerMoment.time)) ...[
                  const HintText('To work out sunrise and sunset the star needs to know roughly where it is.'),
                  FilledButton.tonalIcon(
                    onPressed: _isFindingLocation ? null : _sendLocation,
                    icon: const Icon(Icons.my_location),
                    label: Text(_isFindingLocation ? 'Finding this phone…' : 'Use this phone\'s location'),
                  ),
                  const SizedBox(height: Spacing.sm),
                ],
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: _editTimer,
                    icon: const Icon(Icons.add),
                    label: const Text('Add a timer'),
                  ),
                ),
              ],
            ],
          ),
          Section(
            title: 'Sleep timer',
            children: [
              HintText(
                sleepSecondsLeft > 0
                    ? 'Fading out. Switches off in about ${(sleepSecondsLeft / 60).ceil()} min.'
                    : 'Fades the star out slowly, then switches it off.',
              ),
              Wrap(
                spacing: Spacing.sm,
                children: [
                  for (final minutes in const [15, 30, 60])
                    ActionChip(
                      avatar: const Icon(Icons.timer_outlined),
                      label: Text('$minutes min'),
                      onPressed: () {
                        star.startSleepTimer(minutes);
                        showSnack(context, 'Switching off in $minutes minutes');
                      },
                    ),
                ],
              ),
              if (sleepSecondsLeft > 0)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(onPressed: star.cancelSleepTimer, child: const Text('Cancel sleep timer')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Makes or changes one timer. Pops with the timer to keep, or with none to delete it.
class _TimerSheet extends StatefulWidget {
  const _TimerSheet({
    required this.editing,
    required this.presets,
    required this.isSunriseTaken,
    required this.isSunsetTaken,
    required this.isTimedFull,
  });

  final StarTimer? editing;
  final List<NamedId> presets;
  final bool isSunriseTaken;
  final bool isSunsetTaken;
  final bool isTimedFull;

  @override
  State<_TimerSheet> createState() => _TimerSheetState();
}

class _TimerSheetState extends State<_TimerSheet> {
  late final StarTimer _timer =
      widget.editing?.copyTimer() ??
      StarTimer(
        moment: widget.isTimedFull ? TimerMoment.sunset : TimerMoment.time,
        presetId: widget.presets.isEmpty ? 0 : widget.presets.first.id,
        isOff: widget.presets.isEmpty,
      );
  String? _problem;

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _timer.hour, minute: _timer.minute),
    );
    if (picked == null) return;
    setState(() {
      _timer.hour = picked.hour;
      _timer.minute = picked.minute;
    });
  }

  // Only the day and month count: the timer runs between them every year.
  Future<void> _pickDate({required bool isStart}) async {
    final thisYear = DateTime.now().year;
    final picked = await showDatePicker(
      context: context,
      helpText: isStart ? 'First day' : 'Last day',
      initialDate: DateTime(
        thisYear,
        isStart ? _timer.startMonth : _timer.endMonth,
        isStart ? _timer.startDay : _timer.endDay,
      ),
      firstDate: DateTime(thisYear),
      lastDate: DateTime(thisYear, 12, 31),
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _timer.startMonth = picked.month;
        _timer.startDay = picked.day;
      } else {
        _timer.endMonth = picked.month;
        _timer.endDay = picked.day;
      }
    });
  }

  void _saveTimer() {
    if (!_timer.isOff && widget.presets.every((preset) => preset.id != _timer.presetId)) {
      setState(() => _problem = 'Pick a preset to show.');
    } else if (_timer.days == 0) {
      setState(() => _problem = 'Pick at least one day.');
    } else {
      Navigator.pop(context, (timer: _timer));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isTimed = _timer.moment == TimerMoment.time;
    // WLED allows up to 59 minutes either side of sunrise and sunset
    final offsets = {-45, -30, -15, 0, 15, 30, 45, if (!isTimed) _timer.minute}.toList()..sort();
    final sunEvent = _timer.moment == TimerMoment.sunrise ? 'sunrise' : 'sunset';
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        Spacing.lg,
        0,
        Spacing.lg,
        Spacing.lg + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.editing == null ? 'New timer' : 'Edit timer', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: Spacing.md),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Show a preset')),
              ButtonSegment(value: true, label: Text('Switch off')),
            ],
            selected: {_timer.isOff},
            showSelectedIcon: false,
            onSelectionChanged: (picked) => setState(() => _timer.isOff = picked.first),
          ),
          if (!_timer.isOff) ...[
            const SizedBox(height: Spacing.md),
            DropdownMenu<int>(
              initialSelection: widget.presets.any((preset) => preset.id == _timer.presetId) ? _timer.presetId : null,
              label: const Text('Preset'),
              expandedInsets: EdgeInsets.zero,
              dropdownMenuEntries: [
                for (final preset in widget.presets) DropdownMenuEntry(value: preset.id, label: preset.name),
              ],
              onSelected: (presetId) => _timer.presetId = presetId ?? _timer.presetId,
            ),
          ],
          const FieldLabel('When'),
          SegmentedButton<TimerMoment>(
            segments: [
              ButtonSegment(
                value: TimerMoment.time,
                label: const Text('Time'),
                enabled: !widget.isTimedFull || isTimed,
              ),
              ButtonSegment(value: TimerMoment.sunrise, label: const Text('Sunrise'), enabled: !widget.isSunriseTaken),
              ButtonSegment(value: TimerMoment.sunset, label: const Text('Sunset'), enabled: !widget.isSunsetTaken),
            ],
            selected: {_timer.moment},
            showSelectedIcon: false,
            onSelectionChanged: (picked) => setState(() {
              _timer.moment = picked.first;
              // the same number means a minute of the hour for a time, minutes away for the sun
              _timer.minute = 0;
            }),
          ),
          if (widget.isSunriseTaken || widget.isSunsetTaken)
            const HintText('The star has one sunrise timer and one sunset timer.'),
          const SizedBox(height: Spacing.sm),
          if (isTimed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule),
              title: Text(TimeOfDay(hour: _timer.hour, minute: _timer.minute).format(context)),
              trailing: const Icon(Icons.edit_outlined),
              onTap: _pickTime,
            )
          else
            DropdownMenu<int>(
              key: ValueKey('offset ${_timer.moment}'),
              initialSelection: _timer.minute,
              label: const Text('Exactly when'),
              expandedInsets: EdgeInsets.zero,
              dropdownMenuEntries: [
                for (final minutes in offsets)
                  DropdownMenuEntry(
                    value: minutes,
                    label: minutes == 0
                        ? 'At $sunEvent'
                        : '${minutes.abs()} minutes ${minutes < 0 ? 'before' : 'after'} $sunEvent',
                  ),
              ],
              onSelected: (minutes) => _timer.minute = minutes ?? _timer.minute,
            ),
          const FieldLabel('Days'),
          Wrap(
            spacing: Spacing.xs,
            children: [
              for (var day = 0; day < 7; day++)
                FilterChip(
                  label: Semantics(label: _dayNames[day], child: ExcludeSemantics(child: Text(_dayLetters[day]))),
                  showCheckmark: false,
                  selected: _timer.days & (1 << day) != 0,
                  onSelected: (_) => setState(() => _timer.days ^= 1 << day),
                ),
            ],
          ),
          // WLED keeps a part of the year for timed timers only
          if (isTimed) ...[
            SwitchRow(
              label: 'Only part of the year',
              hint: 'Such as December only',
              value: !_timer.isAllYear,
              onChanged: (isPartOfYear) => setState(() {
                final now = DateTime.now();
                _timer.startMonth = isPartOfYear ? now.month : 1;
                _timer.startDay = isPartOfYear ? now.day : 1;
                _timer.endMonth = 12;
                // one day short of the whole year, so it still counts as a part when it starts on 1 January
                _timer.endDay = isPartOfYear && now.month == 1 && now.day == 1 ? 30 : 31;
              }),
            ),
            if (!_timer.isAllYear)
              ButtonRow(
                children: [
                  OutlinedButton(
                    onPressed: () => _pickDate(isStart: true),
                    child: Text('From ${_timer.startDay} ${_monthNames[_timer.startMonth - 1]}'),
                  ),
                  OutlinedButton(
                    onPressed: () => _pickDate(isStart: false),
                    child: Text('Until ${_timer.endDay} ${_monthNames[_timer.endMonth - 1]}'),
                  ),
                ],
              ),
          ],
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: Text(_problem!, style: TextStyle(color: scheme.error)),
            ),
          const SizedBox(height: Spacing.lg),
          FilledButton(onPressed: _saveTimer, child: const Text('Save timer')),
          if (widget.editing != null)
            TextButton.icon(
              onPressed: () => Navigator.pop(context, (timer: null)),
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete timer'),
            ),
        ],
      ),
    );
  }
}
