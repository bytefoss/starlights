import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme.dart';
import '../../core/widgets/common.dart';
import '../../data/star.dart';

/// Opens the list of saved stars: switch to one, add another, or act on all of them.
Future<void> showStarSwitcher(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) => const _StarSwitcher(),
);

class _StarSwitcher extends ConsumerWidget {
  const _StarSwitcher();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final star = ref.watch(starProvider);
    final scheme = Theme.of(context).colorScheme;
    final hasSeveralStars = star.savedStars.length > 1;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Your stars', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: Spacing.sm),
            for (final saved in star.savedStars)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(saved.host == star.host ? Icons.star : Icons.star_outline),
                title: Text(saved.name),
                subtitle: Text(saved.host),
                selected: saved.host == star.host,
                // the filled star already marks the one on screen, so the end of the row is free for this
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Remove ${saved.name}',
                  color: scheme.onSurfaceVariant,
                  onPressed: () async {
                    final isCurrent = saved.host == star.host;
                    final isLast = star.savedStars.length == 1;
                    final isConfirmed = await confirmAction(
                      context,
                      icon: Icons.delete_outline,
                      title: 'Remove ${saved.name}?',
                      message:
                          'The app will forget the star at ${saved.host}'
                          '${isLast
                              ? ', clear your favourites and go back to the first setup'
                              : isCurrent
                              ? ' and move to your next star'
                              : ''}. '
                          'The star keeps its presets, schedule and setup, and can be added again.',
                      confirmLabel: 'Remove',
                      cancelLabel: 'Keep',
                    );
                    if (!isConfirmed || !context.mounted) return;
                    if (!isCurrent) return unawaited(star.disconnectStar(saved.host));
                    // leave the star showing its own effect, not the corner markers
                    if (star.calibrationCorner != null) await star.endCalibration();
                    final isOnAnotherStar = await star.disconnectStar();
                    if (!context.mounted) return;
                    Navigator.pop(context);
                    context.go(isOnAnotherStar ? AppRoutes.style : AppRoutes.welcome);
                  },
                ),
                onTap: () {
                  Navigator.pop(context);
                  if (saved.host != star.host) star.changeHost(saved.host);
                },
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.add),
              title: const Text('Add a star'),
              onTap: () {
                Navigator.pop(context);
                context.go('${AppRoutes.welcome}?only=find');
              },
            ),
            if (hasSeveralStars) ...[
              const Divider(),
              const FieldLabel('All stars'),
              ButtonRow(
                children: [
                  FilledButton.tonal(
                    onPressed: () => star.switchAllStars(isOn: true),
                    child: const Text('All on'),
                  ),
                  OutlinedButton(
                    onPressed: () => star.switchAllStars(isOn: false),
                    child: const Text('All off'),
                  ),
                ],
              ),
              const FieldLabel('Brightness for all'),
              ReleaseSlider(
                value: star.brightness.toDouble(),
                min: 1,
                onReleased: (brightness) => star.dimAllStars(brightness.round()),
              ),
              SwitchRow(
                label: 'Others copy this star',
                hint: 'Effect, colours and brightness',
                value: star.isLeadingOthers,
                onChanged: (isLeading) => star.leadOtherStars(isLeading: isLeading),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
