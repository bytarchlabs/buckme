// The icon names extensions may use in manifest contributions.
//
// The Material bridge only registers a subset of `Icons`: referencing an
// unbridged member inside interpreted code crashes the extension. A
// manifest is data (not code), so the host has to resolve the name itself;
// this allowlist is the contract. Every name here is an icon already used
// by a working example extension or a host nav entry.
//
// The name table lives in `icon_names_data.dart` so plain-Dart tooling (the
// packaging CLI, which runs without the Flutter SDK) can validate manifests
// against the same allowlist.

import 'package:flutter/material.dart';

export 'package:buckme_savings/extensions/icon_names_data.dart'
    show isBridgedIconName, kBridgedIconNames;

const Map<String, IconData> kBridgedIcons = {
  'add': Icons.add,
  'add_rounded': Icons.add_rounded,
  'archive': Icons.archive,
  'assignment_outlined': Icons.assignment_outlined,
  'auto_awesome': Icons.auto_awesome,
  'campaign_rounded': Icons.campaign_rounded,
  'check': Icons.check,
  'check_circle': Icons.check_circle,
  'check_circle_outline': Icons.check_circle_outline,
  'compare_arrows': Icons.compare_arrows,
  'directions_car': Icons.directions_car,
  'directions_car_outlined': Icons.directions_car_outlined,
  'directions_run': Icons.directions_run,
  'emoji_events': Icons.emoji_events,
  'event_rounded': Icons.event_rounded,
  'event_outlined': Icons.event_outlined,
  'forum_outlined': Icons.forum_outlined,
  'group': Icons.group,
  'group_add': Icons.group_add,
  'group_outlined': Icons.group_outlined,
  'groups_outlined': Icons.groups_outlined,
  'inventory_2': Icons.inventory_2,
  'inventory_2_outlined': Icons.inventory_2_outlined,
  'lightbulb_outline': Icons.lightbulb_outline,
  'local_fire_department': Icons.local_fire_department,
  'location_on_outlined': Icons.location_on_outlined,
  'location_on_rounded': Icons.location_on_rounded,
  'payments': Icons.payments,
  'person_add': Icons.person_add,
  'replay': Icons.replay,
  'schedule_rounded': Icons.schedule_rounded,
  'search': Icons.search,
  'task_alt': Icons.task_alt,
  'undo': Icons.undo,
  'video_library_outlined': Icons.video_library_outlined,
  'visibility_off': Icons.visibility_off,
  'warning_amber_rounded': Icons.warning_amber_rounded,
};

/// The icon for a manifest icon name, or null when it is not bridged.
IconData? bridgedIconByName(String name) => kBridgedIcons[name.trim()];

/// Parses a `#RRGGBB` contribution color, falling back to [accent].
Color contributionColor(String hex, {Color accent = const Color(0xFFA855F7)}) {
  final clean = hex.trim();
  if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(clean)) return accent;
  return Color(int.parse('FF${clean.substring(1)}', radix: 16));
}
