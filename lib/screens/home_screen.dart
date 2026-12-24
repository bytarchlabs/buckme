import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/extensions/icon_names.dart';
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/screens/atm_screen.dart';
import 'package:buckme_savings/screens/bucks_screen.dart';
import 'package:buckme_savings/screens/extensions_screen.dart';
import 'package:buckme_savings/screens/extension_screen.dart';
import 'package:buckme_savings/screens/feed_screen.dart';
import 'package:buckme_savings/screens/friends_screen.dart';
import 'package:buckme_savings/screens/profile_screen.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/user_avatar.dart';

/// App shell: an Instagram-style tab host with the home feed first, then the
/// map hub, the Bucks money hub in the center, friends and the profile.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const int _feedTab = 0;
  static const int _mapTab = 1;
  static const int _bucksTab = 2;
  static const int _extensionsTab = 3;
  static const int _friendsTab = 4;
  static const int _profileTab = 5;

  int _index = _feedTab;
  final Map<int, Widget> _pages = {};
  final List<StreamSubscription<dynamic>> _subs = [];
  int _friendsBadge = 0;

  /// Extension ids contributing a nav item, in install order. The base six
  /// tabs keep their indexes; contributions are appended after them.
  List<String> _navExtensionIds = [];

  static const int _baseTabCount = 6;

  @override
  void initState() {
    super.initState();
    final svc = FriendService.instance;
    // New social activity leaves a dot on the Friends tab until it's opened.
    _subs.add(svc.incomingStories.listen((_) => _bumpFriendsBadge()));
    _subs.add(svc.incomingMessages.listen((_) => _bumpFriendsBadge()));
    _subs.add(svc.nudges.listen((_) => _bumpFriendsBadge()));
    _subs.add(svc.cheerUpdates.listen((_) => _bumpFriendsBadge()));
    ExtensionManager.instance.revision
        .addListener(_syncNavContributions);
    ExtensionManager.instance.reload().then((_) => _syncNavContributions());
  }

  /// Mirrors the installed extensions' nav contributions into the tab list.
  void _syncNavContributions() {
    if (!mounted) return;
    final ids = [
      for (final e in ExtensionManager.instance.navContributors)
        e.manifest.id
    ];
    if (ids.join('|') == _navExtensionIds.join('|')) return;
    setState(() {
      _navExtensionIds = ids;
      if (_index >= _baseTabCount + ids.length) _index = _feedTab;
      _pages.removeWhere((key, _) => key >= _baseTabCount + ids.length);
    });
  }

  @override
  void dispose() {
    ExtensionManager.instance.revision
        .removeListener(_syncNavContributions);
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  void _bumpFriendsBadge() {
    if (!mounted) return;
    if (_index == _friendsTab) return;
    setState(() => _friendsBadge++);
  }

  void _select(int index) {
    if (index == _index) return;
    setState(() {
      _index = index;
      if (index == _friendsTab) _friendsBadge = 0;
    });
  }

  Widget _pageFor(int index) {
    if (index >= _baseTabCount) {
      final extIndex = index - _baseTabCount;
      final id = extIndex < _navExtensionIds.length
          ? _navExtensionIds[extIndex]
          : '';
      return ExtensionScreen(extensionId: id);
    }
    return _pages.putIfAbsent(index, () {
      switch (index) {
        case _mapTab:
          return const AtmScreen(embedded: true);
        case _bucksTab:
          return const BucksScreen();
        case _friendsTab:
          return const FriendsScreen(embedded: true);
        case _extensionsTab:
          return const ExtensionsScreen(embedded: true);
        case _profileTab:
          return ProfileScreen(
            onOpenBucks: () => _select(_bucksTab),
            onOpenFriends: () => _select(_friendsTab),
          );
        case _feedTab:
        default:
          return FeedScreen(
            onOpenFriends: () => _select(_friendsTab),
            onOpenBucks: () => _select(_bucksTab),
          );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: IndexedStack(
        index: _index,
        children: List.generate(_baseTabCount + _navExtensionIds.length, (i) {
          if (i != _index &&
              i < _baseTabCount &&
              !_pages.containsKey(i)) {
            return const SizedBox.shrink();
          }
          return _pageFor(i);
        }),
      ),
      bottomNavigationBar: _bottomNav(data),
    );
  }

  Widget _bottomNav(AppData data) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF050208),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.07)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 60,
          child: Row(
            children: [
              _navItem(
                tab: _feedTab,
                tooltip: 'Home',
                icon: _index == _feedTab
                    ? Icons.home_rounded
                    : Icons.home_outlined,
              ),
              _navItem(
                tab: _mapTab,
                tooltip: 'Map',
                icon: _index == _mapTab ? Icons.map_rounded : Icons.map_outlined,
              ),
              Expanded(
                child: Center(
                  child: Tooltip(
                    message: 'Bucks',
                    child: GestureDetector(
                      onTap: () => _select(_bucksTab),
                      behavior: HitTestBehavior.opaque,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            colors: _index == _bucksTab
                                ? const [Color(0xFFA855F7), Color(0xFF7E22CE)]
                                : const [Color(0xFF9333EA), Color(0xFF6B21A8)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.primary.withValues(
                                  alpha: _index == _bucksTab ? 0.55 : 0.3),
                              blurRadius: 12,
                              offset: const Offset(0, 3),
                            ),
                          ],
                          border: borderFor(_index == _bucksTab),
                        ),
                        child: const Icon(Icons.savings_rounded,
                            color: Colors.white, size: 22),
                      ),
                    ),
                  ),
                ),
              ),
              _navItem(
                tab: _friendsTab,
                tooltip: 'Friends',
                icon: _index == _friendsTab
                    ? Icons.group_rounded
                    : Icons.group_outlined,
                dot: _friendsBadge > 0,
              ),
              _navItem(
                tab: _extensionsTab,
                tooltip: 'Extensions',
                icon: _index == _extensionsTab
                    ? Icons.extension_rounded
                    : Icons.extension_outlined,
              ),
              _navItem(
                tab: _profileTab,
                tooltip: 'Profile',
                icon: Icons.person_outline_rounded,
                custom: UserAvatar(
                  name: data.userName,
                  size: 26,
                  ring: _index == _profileTab,
                ),
              ),
              for (var i = 0; i < _navExtensionIds.length; i++)
                _navItem(
                  tab: _baseTabCount + i,
                  tooltip: _navLabel(_navExtensionIds[i]),
                  icon: _navIcon(_navExtensionIds[i]),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Border? borderFor(bool active) => active
      ? Border.all(color: Colors.white.withValues(alpha: 0.75), width: 1.5)
      : null;

  /// The nav-item contribution of [extensionId]: its label and bridged icon.
  ExtensionContribution? _navContribution(String extensionId) =>
      ExtensionManager.instance
          .byId(extensionId)
          ?.manifest
          .contributions
          .firstInSlot('nav.item');

  String _navLabel(String extensionId) =>
      _navContribution(extensionId)?.label ?? 'Extension';

  IconData _navIcon(String extensionId) {
    final name = _navContribution(extensionId)?.iconName ?? '';
    return bridgedIconByName(name) ?? Icons.extension_outlined;
  }

  Widget _navItem({
    required int tab,
    required String tooltip,
    required IconData icon,
    bool dot = false,
    Widget? custom,
  }) {
    final selected = _index == tab;
    final child = custom ??
        Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(
              icon,
              size: 27,
              color: selected ? AppTheme.textDark : AppTheme.textMuted,
            ),
            if (dot)
              Positioned(
                right: -3,
                top: -2,
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF3040),
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0xFF050208), width: 1.5),
                  ),
                ),
              ),
          ],
        );
    return Expanded(
      child: Tooltip(
        message: tooltip,
        child: GestureDetector(
          onTap: () => _select(tab),
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            height: 60,
            child: Center(
              child: Opacity(
                opacity: selected || custom != null || dot ? 1 : 0.72,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
