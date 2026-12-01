import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../colors.dart';

void showSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Asks before something that cannot be undone or that interrupts the star.
/// Answers true only when it was confirmed.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  IconData? icon,
}) async {
  final isConfirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: icon == null ? null : Icon(icon),
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(cancelLabel)),
        FilledButton.tonal(onPressed: () => Navigator.pop(context, true), child: Text(confirmLabel)),
      ],
    ),
  );
  return isConfirmed == true;
}

/// Asks for a name. Answers it trimmed, or null when the dialog was cancelled.
Future<String?> askForName(
  BuildContext context, {
  required String title,
  required String label,
  String currentName = '',
  String? helperText,
  TextCapitalization capitalization = TextCapitalization.sentences,
}) {
  final nameController = TextEditingController(text: currentName);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: nameController,
        autofocus: true,
        maxLength: 32, // WLED keeps 32 characters of a name
        textCapitalization: capitalization,
        decoration: InputDecoration(labelText: label, helperText: helperText, helperMaxLines: 2, counterText: ''),
        onSubmitted: (typed) => Navigator.pop(context, typed.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, nameController.text.trim()), child: const Text('Save')),
      ],
    ),
  );
}

/// A titled group of controls. Sections are separated by space, not boxes: the
/// sheet they sit on is the only surface.
class Section extends StatelessWidget {
  const Section({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Spacing.xl),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: Spacing.md),
            child: Text(
              title!,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ...children,
      ],
    ),
  );
}

class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class HintText extends StatelessWidget {
  const HintText(this.text, {super.key, this.textAlign});

  final String text;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      textAlign: textAlign,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

/// A labelled Material switch that fills the card's width.
class SwitchRow extends StatelessWidget {
  const SwitchRow({super.key, required this.label, required this.value, required this.onChanged, this.hint});

  final String label;
  final String? hint;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    title: Text(label),
    subtitle: hint == null ? null : Text(hint!),
    value: value,
    onChanged: onChanged,
    contentPadding: EdgeInsets.zero,
  );
}

/// Equal-width buttons in a row with gaps.
class ButtonRow extends StatelessWidget {
  const ButtonRow({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (var index = 0; index < children.length; index++) ...[
        if (index > 0) const SizedBox(width: 8),
        Expanded(child: children[index]),
      ],
    ],
  );
}

/// A slider that reports only when released, so a drag sends the star one request,
/// with a percentage beside it.
class ReleaseSlider extends StatefulWidget {
  const ReleaseSlider({
    super.key,
    required this.value,
    required this.onReleased,
    this.min = 0,
    this.max = 255,
    this.leading,
  });

  final double value;
  final ValueChanged<double> onReleased;
  final double min;
  final double max;
  final Widget? leading;

  @override
  State<ReleaseSlider> createState() => _ReleaseSliderState();
}

class _ReleaseSliderState extends State<ReleaseSlider> {
  double? _draggedValue;

  @override
  Widget build(BuildContext context) {
    final value = (_draggedValue ?? widget.value).clamp(widget.min, widget.max);
    final percent = '${(value / widget.max * 100).round()}%';
    return Row(
      children: [
        ?widget.leading,
        Expanded(
          child: Slider(
            value: value,
            min: widget.min,
            max: widget.max,
            label: percent,
            onChanged: (dragged) => setState(() => _draggedValue = dragged),
            onChangeEnd: (released) {
              widget.onReleased(released);
              // keep showing the released value until the star's answer arrives
              Future<void>.delayed(const Duration(seconds: 1), () {
                if (mounted) setState(() => _draggedValue = null);
              });
            },
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            percent,
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// The app's colour picker: quick swatches, then hue, saturation and brightness
/// sliders with a preview. Material has no colour picker of its own, so this is
/// built from its sliders. Reports a colour when a swatch is tapped or a slider released.
class ColorPickerPanel extends StatefulWidget {
  const ColorPickerPanel({super.key, required this.hex, required this.onPicked});

  final String hex;
  final ValueChanged<String> onPicked;

  @override
  State<ColorPickerPanel> createState() => _ColorPickerPanelState();
}

class _ColorPickerPanelState extends State<ColorPickerPanel> {
  late HSVColor _color = HSVColor.fromColor(readHexColor(widget.hex));
  var _isFineTuning = false;

  @override
  void didUpdateWidget(ColorPickerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hex == oldWidget.hex || widget.hex == formatHexColor(_color.toColor())) return;
    final shown = HSVColor.fromColor(readHexColor(widget.hex));
    // grey and black have no hue: keep the last one
    _color = shown.saturation > 0 && shown.value > 0 ? shown : shown.withHue(_color.hue);
  }

  Widget _buildSlider(String label, double value, double max, List<Color> trackColors, HSVColor Function(double) withValue) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        Stack(
          alignment: Alignment.center,
          children: [
            Container(
              height: 16,
              margin: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: scheme.outlineVariant),
                gradient: LinearGradient(colors: trackColors),
              ),
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: Colors.transparent,
                inactiveTrackColor: Colors.transparent,
                thumbColor: scheme.onSurface,
                trackHeight: 16,
              ),
              child: Semantics(
                label: label,
                child: Slider(
                  value: value,
                  max: max,
                  onChanged: (dragged) => setState(() => _color = withValue(dragged)),
                  onChangeEnd: (_) => widget.onPicked(formatHexColor(_color.toColor())),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pureHue = HSVColor.fromAHSV(1, _color.hue, 1, 1).toColor();
    final shownHex = formatHexColor(_color.toColor());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            // the colour in use is ringed and ticked; one mixed by hand gets a swatch of its own
            for (final (colorName, hex) in [
              ...quickColors,
              if (quickColors.every((quickColor) => quickColor.$2 != shownHex)) ('Custom colour', shownHex),
            ])
              Tooltip(
                message: colorName,
                child: Semantics(
                  selected: hex == shownHex,
                  child: InkWell(
                    onTap: () {
                      final picked = HSVColor.fromColor(readHexColor(hex));
                      setState(() => _color = picked.saturation > 0 && picked.value > 0 ? picked : picked.withHue(_color.hue));
                      widget.onPicked(hex);
                    },
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: readHexColor(hex),
                        shape: BoxShape.circle,
                        border: hex == shownHex
                            ? Border.all(color: scheme.onSurface, width: 3)
                            : Border.all(color: scheme.outline),
                      ),
                      child: hex == shownHex
                          ? Icon(
                              Icons.check,
                              size: 22,
                              // dark tick on a light colour, light tick on a dark one
                              color: readHexColor(hex).computeLuminance() > 0.4 ? Colors.black : Colors.white,
                            )
                          : null,
                    ),
                  ),
                ),
              ),
          ],
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _isFineTuning = !_isFineTuning),
            icon: Icon(_isFineTuning ? Icons.expand_less : Icons.tune),
            label: Text(_isFineTuning ? 'Hide custom colour' : 'Custom colour'),
          ),
        ),
        if (_isFineTuning) ...[
        _buildSlider(
            'Hue',
            _color.hue,
            360,
            const [Color(0xFFFF0000), Color(0xFFFFFF00), Color(0xFF00FF00), Color(0xFF00FFFF), Color(0xFF0000FF), Color(0xFFFF00FF), Color(0xFFFF0000)],
            (dragged) => _color.withHue(dragged.clamp(0, 359.9)),
          ),
          _buildSlider('Saturation', _color.saturation, 1, [Colors.white, pureHue], _color.withSaturation),
          _buildSlider(
            'Brightness of this colour',
            _color.value,
            1,
            [Colors.black, HSVColor.fromAHSV(1, _color.hue, _color.saturation, 1).toColor()],
            _color.withValue,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Container(
                width: 56,
                height: 28,
                decoration: BoxDecoration(
                  color: _color.toColor(),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: scheme.outline),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '#${shownHex.toUpperCase()}',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
