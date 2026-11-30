import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/colors.dart';
import '../../core/star_geometry.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/picker_field.dart';
import '../../data/star.dart';
import 'gradient_designer.dart';

const _flowHints = {
  StarFlow.around: 'Effects travel round the outline.',
  StarFlow.inward: 'Every point runs from its tip towards the centre.',
  StarFlow.outward: 'Every point runs from the centre out to its tip.',
  StarFlow.custom: 'The edges run in a mix of directions.',
};

/// Splits the star into parts and sets each part's colours and effect.
class StyleScreen extends ConsumerStatefulWidget {
  const StyleScreen({super.key});

  @override
  ConsumerState<StyleScreen> createState() => _StyleScreenState();
}

class _StyleScreenState extends ConsumerState<StyleScreen> {
  var _selectedColorSlot = 0;

  @override
  Widget build(BuildContext context) {
    final star = ref.watch(starProvider);
    final scheme = Theme.of(context).colorScheme;
    final shownSegment = star.shownSegment;
    final segmentColors = star.segmentColors;
    int? pickListed(List<NamedId> options, Object? id) =>
        options.any((option) => option.id == id) ? id as int : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        Section(
          title: 'Parts',
          children: [
            SegmentedButton<StarLayout>(
              segments: [
                const ButtonSegment(value: StarLayout.whole, label: Text('Whole')),
                // points need a tip with an edge on each side; a free path may have none
                if (star.geometry.hasPoints)
                  ButtonSegment(value: StarLayout.points, label: Text('${star.geometry.pointCount} points')),
                ButtonSegment(value: StarLayout.edges, label: Text('${star.geometry.edgeCount} edges')),
              ],
              // a star split some other way in WLED matches none of the three
              selected: {if (star.layout != StarLayout.custom) star.layout},
              emptySelectionAllowed: true,
              showSelectedIcon: false,
              onSelectionChanged: (picked) {
                if (picked.isEmpty) return;
                star.applyLayout(
                  picked.first,
                  picked.first == StarLayout.edges && star.flow != StarFlow.custom ? star.flow : StarFlow.around,
                );
              },
            ),
            const SizedBox(height: Spacing.md),
            HintText(
              star.selectedParts.isNotEmpty
                  ? 'Changing ${star.selectedParts.length} of ${star.parts.length} parts.'
                  : star.parts.length > 1
                  ? 'Changing the whole star. Pick parts to change only those.'
                  : 'Changing the whole star.',
            ),
            if (star.parts.length > 1)
              Wrap(
                spacing: Spacing.sm,
                children: [
                  for (var partIndex = 0; partIndex < star.parts.length; partIndex++)
                    FilterChip(
                      label: Text(star.parts[partIndex].name),
                      selected: star.selectedParts.contains(partIndex),
                      onSelected: (_) => star.togglePart(partIndex),
                    ),
                ],
              ),
            const FieldLabel('Effects run'),
            SegmentedButton<StarFlow>(
              segments: const [
                ButtonSegment(value: StarFlow.around, label: Text('Around')),
                ButtonSegment(value: StarFlow.inward, label: Text('Inward')),
                ButtonSegment(value: StarFlow.outward, label: Text('Outward')),
              ],
              selected: {if (star.flow != StarFlow.custom) star.flow},
              emptySelectionAllowed: true,
              showSelectedIcon: false,
              onSelectionChanged: (picked) {
                if (picked.isNotEmpty) star.changeFlow(picked.first);
              },
            ),
            const SizedBox(height: Spacing.sm),
            HintText(_flowHints[star.flow]!),
          ],
        ),
        Section(
          title: 'Colours',
          children: [
            Wrap(
              spacing: Spacing.sm,
              children: [
                for (var slot = 0; slot < 3; slot++)
                  ChoiceChip(
                    avatar: DecoratedBox(
                      decoration: BoxDecoration(
                        color: readHexColor(segmentColors[slot]),
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.outline),
                      ),
                      child: const SizedBox.square(dimension: 18),
                    ),
                    label: Text('Colour ${slot + 1}'),
                    selected: slot == _selectedColorSlot,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _selectedColorSlot = slot),
                  ),
              ],
            ),
            const SizedBox(height: Spacing.sm),
            ColorPickerPanel(
              hex: segmentColors[_selectedColorSlot],
              onPicked: (pickedHex) => star.changeTargetSegments({
                'col': [...segmentColors]..[_selectedColorSlot] = pickedHex,
              }),
            ),
          ],
        ),
        if (shownSegment != null)
          Section(
            title: 'Effect',
            children: [
              // about 200 effects: a list that opens without the keyboard, with a search box on top
              Row(
                children: [
                  Expanded(
                    child: PickerField(
                      label: 'Effect',
                      listName: 'effects',
                      options: star.effects,
                      selectedId: pickListed(star.effects, shownSegment['fx']),
                      onPicked: (effectId) => star.changeTargetSegments({'fx': effectId}),
                    ),
                  ),
                  const SizedBox(width: Spacing.sm),
                  // a random effect and palette for the parts being changed
                  IconButton.filledTonal(
                    onPressed: star.effects.isEmpty
                        ? null
                        : () async {
                            final picked = await star.showRandomEffect();
                            if (context.mounted) showSnack(context, picked);
                          },
                    tooltip: 'Show a random effect',
                    icon: const Icon(Icons.shuffle),
                  ),
                ],
              ),
              const SizedBox(height: Spacing.md),
              PickerField(
                label: 'Palette',
                listName: 'palettes',
                options: star.palettes,
                selectedId: pickListed(star.palettes, shownSegment['pal']),
                onPicked: (paletteId) => star.changeTargetSegments({'pal': paletteId}),
              ),
              // each effect has its own controls: WLED names them, and leaves out the unused ones
              for (final option in star.listEffectOptions((shownSegment['fx'] as num).toInt()))
                if (option.key.startsWith('o'))
                  SwitchRow(
                    label: option.label,
                    value: shownSegment[option.key] == true,
                    onChanged: (isOn) => star.changeTargetSegments({option.key: isOn}),
                  )
                else ...[
                  FieldLabel(option.label),
                  ReleaseSlider(
                    value: (shownSegment[option.key] as num? ?? 0).toDouble(),
                    max: option.key == 'c3' ? 31 : 255, // WLED keeps the third custom slider in five bits
                    onReleased: (value) => star.changeTargetSegments({option.key: value.round()}),
                  ),
                ],
              SwitchRow(
                label: 'Mirror',
                hint: 'The effect runs from both ends of each part and meets in the middle',
                value: shownSegment['mi'] == true,
                onChanged: (isMirrored) => star.changeTargetSegments({'mi': isMirrored}),
              ),
            ],
          ),
        const GradientDesigner(),
      ],
      ),
    );
  }
}
