// The icon names extensions may use in manifest contributions.
//
// Keys-only allowlist, shared by the Flutter host (which maps the names
// to IconData in icon_names.dart) and plain-Dart tooling (the packaging
// CLI), which validates manifests without the Flutter SDK.

const Set<String> kBridgedIconNames = {
  'add',
  'add_rounded',
  'archive',
  'assignment_outlined',
  'auto_awesome',
  'campaign_rounded',
  'check',
  'check_circle',
  'check_circle_outline',
  'compare_arrows',
  'directions_car',
  'directions_car_outlined',
  'directions_run',
  'emoji_events',
  'event_rounded',
  'event_outlined',
  'forum_outlined',
  'group',
  'group_add',
  'group_outlined',
  'groups_outlined',
  'inventory_2',
  'inventory_2_outlined',
  'lightbulb_outline',
  'local_fire_department',
  'location_on_outlined',
  'location_on_rounded',
  'payments',
  'person_add',
  'replay',
  'schedule_rounded',
  'search',
  'task_alt',
  'undo',
  'video_library_outlined',
  'visibility_off',
  'warning_amber_rounded',
};

/// Whether [name] is one of the icons extensions may reference.
bool isBridgedIconName(String name) =>
    kBridgedIconNames.contains(name.trim());
