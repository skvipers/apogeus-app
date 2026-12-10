import 'ui_strings.dart';
import 'package:flutter/material.dart';

enum AppDestination {
  chat('Чат', Icons.chat_outlined),
  projects('Проекты', Icons.folder_special_outlined),
  notes('Заметки', Icons.note_alt_outlined),
  calendar('Календарь', Icons.calendar_month_outlined),
  proposals('Доработки', Icons.auto_fix_high_outlined),
  settings('Настройки', Icons.settings_outlined);

  const AppDestination(this._label, this.icon);

  final String _label;
  String get label => uiText(_label);
  final IconData icon;

  bool get canHide => this != AppDestination.settings;

  static List<AppDestination> parseList(Object? value) {
    if (value is! List) return [];
    final byName = {for (final item in values) item.name: item};
    return {
      for (final name in value)
        if (byName[name] case final item?) item,
    }.toList();
  }
}

class MobileDestinationBar extends StatelessWidget {
  const MobileDestinationBar({
    super.key,
    required this.destinations,
    required this.selected,
    required this.onSelected,
  });

  final List<AppDestination> destinations;
  final AppDestination selected;
  final ValueChanged<AppDestination> onSelected;

  @override
  Widget build(BuildContext context) {
    final visible = destinations.take(4).toList();
    final more = destinations.skip(4).toList();
    final index = visible.indexOf(selected);
    return NavigationBar(
      selectedIndex: index < 0 ? visible.length : index,
      onDestinationSelected: (index) async {
        if (index < visible.length) {
          onSelected(visible[index]);
          return;
        }
        final item = await showModalBottomSheet<AppDestination>(
          context: context,
          useSafeArea: true,
          builder: (context) => SafeArea(
            top: false,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final item in more)
                  ListTile(
                    leading: Icon(item.icon),
                    title: Text(item.label),
                    selected: item == selected,
                    trailing: item == selected ? const Icon(Icons.check) : null,
                    onTap: () => Navigator.pop(context, item),
                  ),
              ],
            ),
          ),
        );
        if (context.mounted && item != null) onSelected(item);
      },
      destinations: [
        for (final item in visible)
          NavigationDestination(icon: Icon(item.icon), label: item.label),
        if (more.isNotEmpty)
           NavigationDestination(
              icon: const Icon(Icons.more_horiz), label: uiText("Ещё")),
      ],
    );
  }
}
