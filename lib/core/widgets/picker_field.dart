import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../data/star.dart' show NamedId;

/// A field that opens a list to pick from. The list has a search box, and the
/// keyboard only comes up when that box is tapped. The list stays open while
/// choices are tried, and leaves the star above it in view. Starred choices and
/// the last few picked are listed first; this phone remembers them.
class PickerField extends StatelessWidget {
  const PickerField({
    super.key,
    required this.label,
    required this.listName,
    required this.options,
    required this.selectedId,
    required this.onPicked,
  });

  final String label;

  /// Names the saved favourites and recents: "effects" or "palettes".
  final String listName;
  final List<NamedId> options;
  final int? selectedId;
  final ValueChanged<int> onPicked;

  @override
  Widget build(BuildContext context) {
    final selectedIndex = options.indexWhere((option) => option.id == selectedId);
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () async {
        final preferences = await SharedPreferences.getInstance();
        if (!context.mounted) return;
        showModalBottomSheet<void>(
          context: context,
          useRootNavigator: true,
          isScrollControlled: true,
          showDragHandle: true,
          barrierColor: Colors.transparent, // the star stays lit while effects are tried
          builder: (context) => _PickerSheet(
            label: label,
            listName: listName,
            preferences: preferences,
            options: options,
            selectedId: selectedId,
            onPicked: onPicked,
          ),
        );
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          suffixIcon: const Icon(Icons.arrow_drop_down),
        ),
        child: Text(selectedIndex < 0 ? '' : options[selectedIndex].name),
      ),
    );
  }
}

class _PickerSheet extends StatefulWidget {
  const _PickerSheet({
    required this.label,
    required this.listName,
    required this.preferences,
    required this.options,
    required this.selectedId,
    required this.onPicked,
  });

  final String label;
  final String listName;
  final SharedPreferences preferences;
  final List<NamedId> options;
  final int? selectedId;
  final ValueChanged<int> onPicked;

  @override
  State<_PickerSheet> createState() => _PickerSheetState();
}

class _PickerSheetState extends State<_PickerSheet> {
  static const _rowHeight = 56.0;
  static const _recentCount = 5;

  final _searchController = TextEditingController();
  late final ScrollController _scroll;
  late final Set<int> _favoriteIds = _readIds('favorite').toSet();
  late final List<int> _recentIds = _readIds('recent');

  /// The rows as they were when the list opened: a title (no option) or a choice.
  /// Starring a row does not move it until the list is opened again, so rows stay
  /// put under the finger.
  late final List<({String? title, NamedId? option})> _rows;
  late int? _selectedId = widget.selectedId;
  var _query = '';

  List<int> _readIds(String kind) => [
    for (final id in widget.preferences.getStringList('${kind}_${widget.listName}') ?? const <String>[])
      ?int.tryParse(id),
  ];

  void _writeIds(String kind, Iterable<int> ids) =>
      widget.preferences.setStringList('${kind}_${widget.listName}', [for (final id in ids) '$id']);

  @override
  void initState() {
    super.initState();
    final favorites = [
      for (final option in widget.options)
        if (_favoriteIds.contains(option.id)) option,
    ];
    final recents = [
      for (final id in _recentIds)
        for (final option in widget.options)
          if (option.id == id && !_favoriteIds.contains(id)) option,
    ];
    _rows = [
      if (favorites.isNotEmpty) (title: 'Favourites', option: null),
      for (final option in favorites) (title: null, option: option),
      if (recents.isNotEmpty) (title: 'Recent', option: null),
      for (final option in recents) (title: null, option: option),
      if (favorites.isNotEmpty || recents.isNotEmpty) (title: 'All ${widget.label.toLowerCase()}s', option: null),
      for (final option in widget.options) (title: null, option: option),
    ];
    // opens with the current choice near the top, unless it is already in view among the favourites
    final selectedRow = _rows.indexWhere((row) => row.option?.id == widget.selectedId);
    _scroll = ScrollController(initialScrollOffset: selectedRow > 5 ? (selectedRow - 1) * _rowHeight : 0);
  }

  void _changeQuery(String typed) {
    setState(() => _query = typed.trim().toLowerCase());
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _pickOption(NamedId option) {
    setState(() => _selectedId = option.id);
    _recentIds
      ..remove(option.id)
      ..insert(0, option.id);
    _writeIds('recent', _recentIds.take(_recentCount));
    widget.onPicked(option.id);
  }

  void _toggleFavorite(NamedId option) {
    setState(() {
      if (!_favoriteIds.remove(option.id)) _favoriteIds.add(option.id);
    });
    _writeIds('favorite', _favoriteIds);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final keyboardHeight = MediaQuery.viewInsetsOf(context).bottom;
    final screenHeight = MediaQuery.sizeOf(context).height;
    // a search looks through every choice once, without the sections
    final shownRows = _query.isEmpty
        ? _rows
        : [
            for (final option in widget.options)
              if (option.name.toLowerCase().contains(_query)) (title: null, option: option),
          ];
    return Padding(
      padding: EdgeInsets.only(bottom: keyboardHeight),
      child: SizedBox(
        // half the screen, so the star shows above; less when the keyboard needs the room
        height: (screenHeight * 0.5).clamp(0, screenHeight - keyboardHeight - 120).toDouble(),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  labelText: 'Search ${widget.label.toLowerCase()}s',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _searchController.clear();
                            _changeQuery('');
                          },
                        ),
                ),
                onChanged: _changeQuery,
              ),
            ),
            const SizedBox(height: Spacing.sm),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                itemExtent: _rowHeight,
                itemCount: shownRows.length,
                itemBuilder: (context, index) {
                  final option = shownRows[index].option;
                  if (option == null) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, 0),
                      child: Text(
                        shownRows[index].title!,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    );
                  }
                  final isFavorite = _favoriteIds.contains(option.id);
                  return ListTile(
                    contentPadding: const EdgeInsets.only(left: Spacing.lg, right: Spacing.sm),
                    title: Text(option.name),
                    selected: option.id == _selectedId,
                    leading: option.id == _selectedId ? const Icon(Icons.check) : null,
                    trailing: IconButton(
                      tooltip: isFavorite ? 'Remove ${option.name} from favourites' : 'Add ${option.name} to favourites',
                      icon: Icon(isFavorite ? Icons.star : Icons.star_border),
                      color: isFavorite ? scheme.primary : scheme.onSurfaceVariant,
                      onPressed: () => _toggleFavorite(option),
                    ),
                    // stays open: swipe down or tap outside when the right one is found
                    onTap: () => _pickOption(option),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
