import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/colors.dart';
import '../../core/widgets/common.dart';
import '../../data/star.dart';

/// Builds a colour blend and stores it on the star as a WLED custom palette, so
/// any effect that uses a palette can run in those colours.
class GradientDesigner extends ConsumerStatefulWidget {
  const GradientDesigner({super.key});

  @override
  ConsumerState<GradientDesigner> createState() => _GradientDesignerState();
}

class _GradientDesignerState extends ConsumerState<GradientDesigner> {
  var _paletteIndex = 0;
  var _selectedStop = 0;
  List<GradientStop> _stops = [GradientStop(0, 'ffb464'), GradientStop(255, 'ff3c00')];
  var _isLoaded = false;
  var _isSaving = false;

  Future<void> _loadGradient(int paletteIndex) async {
    final stops = await ref.read(starProvider).loadGradient(paletteIndex);
    if (!mounted) return;
    setState(() {
      _paletteIndex = paletteIndex;
      _stops = stops;
      _selectedStop = 0;
      _isLoaded = true;
    });
  }

  void _addStop() {
    final leftIndex = _selectedStop < _stops.length - 1 ? _selectedStop : _stops.length - 2;
    final leftStop = _stops[leftIndex];
    final rightStop = _stops[leftIndex + 1];
    if (_stops.length >= 8 || rightStop.position - leftStop.position < 2) {
      showSnack(context, 'No room for another colour there');
      return;
    }
    setState(() {
      _stops.insert(
        leftIndex + 1,
        GradientStop(
          ((leftStop.position + rightStop.position) / 2).round(),
          mixHexColors(leftStop.hex, rightStop.hex, 0.5),
        ),
      );
      _selectedStop = leftIndex + 1;
    });
  }

  void _removeStop() {
    if (_stops.length <= 2) {
      showSnack(context, 'A gradient needs two colours');
      return;
    }
    setState(() {
      _stops.removeAt(_selectedStop);
      _stops.first.position = 0;
      _stops.last.position = 255;
      if (_selectedStop >= _stops.length) _selectedStop = _stops.length - 1;
    });
  }

  Future<void> _saveGradient({required bool isShownStill}) async {
    setState(() => _isSaving = true);
    final isSaved = await ref
        .read(starProvider)
        .saveGradient(_paletteIndex, _stops, isShownStill: isShownStill);
    if (!mounted) return;
    setState(() => _isSaving = false);
    showSnack(context, isSaved ? 'Saved as My gradient ${_paletteIndex + 1}' : 'Could not save the gradient');
  }

  @override
  Widget build(BuildContext context) {
    final star = ref.watch(starProvider);
    final scheme = Theme.of(context).colorScheme;
    final isEndStop = _selectedStop == 0 || _selectedStop == _stops.length - 1;
    return Material(
      type: MaterialType.transparency,
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text('Gradient designer', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
        subtitle: const Text('Blend your own colours into a palette'),
        shape: const Border(),
        childrenPadding: const EdgeInsets.only(bottom: Spacing.md),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        onExpansionChanged: (isOpen) {
          if (isOpen && !_isLoaded) _loadGradient(0);
        },
        children: [
          const HintText('Any effect that uses a palette can then run in these colours.'),
          DropdownMenu<int>(
            key: ValueKey('gradient $_paletteIndex ${star.customPaletteCount}'),
            initialSelection: _paletteIndex,
            label: const Text('Gradient'),
            expandedInsets: EdgeInsets.zero,
            dropdownMenuEntries: [
              for (var paletteIndex = 0; paletteIndex < star.customPaletteCount; paletteIndex++)
                DropdownMenuEntry(value: paletteIndex, label: 'My gradient ${paletteIndex + 1}'),
              if (star.customPaletteCount < star.customPaletteMax)
                DropdownMenuEntry(value: star.customPaletteCount, label: 'New gradient'),
            ],
            onSelected: (paletteIndex) {
              if (paletteIndex != null) _loadGradient(paletteIndex);
            },
          ),
          const SizedBox(height: Spacing.md),
          Semantics(
            label: 'Preview of the gradient',
            child: Container(
              height: 32,
              decoration: ShapeDecoration(
                shape: StadiumBorder(side: BorderSide(color: scheme.outlineVariant)),
                gradient: LinearGradient(
                  colors: [for (final stop in _stops) readHexColor(stop.hex)],
                  stops: [for (final stop in _stops) stop.position / 255],
                ),
              ),
            ),
          ),
          const SizedBox(height: Spacing.sm),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              for (var stopIndex = 0; stopIndex < _stops.length; stopIndex++)
                Semantics(
                  button: true,
                  selected: stopIndex == _selectedStop,
                  label: 'Colour ${stopIndex + 1}',
                  child: InkWell(
                    onTap: () => setState(() => _selectedStop = stopIndex),
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: readHexColor(_stops[stopIndex].hex),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: stopIndex == _selectedStop ? scheme.primary : scheme.outline,
                          width: stopIndex == _selectedStop ? 3 : 1,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: Spacing.sm),
          ButtonRow(
            children: [
              OutlinedButton.icon(onPressed: _addStop, icon: const Icon(Icons.add), label: const Text('Add colour')),
              OutlinedButton.icon(onPressed: _removeStop, icon: const Icon(Icons.remove), label: const Text('Remove')),
            ],
          ),
          FieldLabel(
            isEndStop
                ? 'Colour ${_selectedStop + 1} of ${_stops.length} sits at the ${_selectedStop == 0 ? 'start' : 'end'}'
                : 'Position of colour ${_selectedStop + 1} of ${_stops.length}',
          ),
          Slider(
            value: _stops[_selectedStop].position.toDouble(),
            max: 255,
            // the first and last colour stay at the two ends
            onChanged: isEndStop
                ? null
                : (dragged) => setState(() {
                    // a colour cannot cross its neighbours, so the order never changes
                    final lowest = _stops[_selectedStop - 1].position + 1;
                    final highest = _stops[_selectedStop + 1].position - 1;
                    _stops[_selectedStop].position = dragged.round().clamp(lowest, highest);
                  }),
          ),
          ColorPickerPanel(
            hex: _stops[_selectedStop].hex,
            onPicked: (pickedHex) => setState(() => _stops[_selectedStop].hex = pickedHex),
          ),
          const SizedBox(height: Spacing.md),
          ButtonRow(
            children: [
              FilledButton(
                onPressed: _isSaving ? null : () => _saveGradient(isShownStill: false),
                child: const Text('Use as palette'),
              ),
              FilledButton.tonal(
                onPressed: _isSaving ? null : () => _saveGradient(isShownStill: true),
                child: const Text('Show it still'),
              ),
            ],
          ),
          // WLED numbers gradients in order, so only the last can go without renumbering the rest
          if (star.customPaletteCount > 0 && _paletteIndex == star.customPaletteCount - 1)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  final isConfirmed = await confirmAction(
                    context,
                    title: 'Delete this gradient?',
                    message: 'Parts and presets that use it fall back to a default palette.',
                    confirmLabel: 'Delete',
                    cancelLabel: 'Keep',
                  );
                  if (!isConfirmed) return;
                  final isDeleted = await star.deleteLastGradient();
                  if (!context.mounted) return;
                  showSnack(context, isDeleted ? 'Gradient deleted' : 'Could not delete the gradient');
                  if (isDeleted) _loadGradient(star.customPaletteCount > 0 ? star.customPaletteCount - 1 : 0);
                },
                style: TextButton.styleFrom(foregroundColor: scheme.error),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete this gradient'),
              ),
            ),
        ],
      ),
    );
  }
}
