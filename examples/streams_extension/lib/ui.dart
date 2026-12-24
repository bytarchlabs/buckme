// CloudStream's look, rebuilt in Flutter.
//
// The colors are CloudStream's dark theme (app/src/main/res/values/colors.xml)
// and the pieces mirror its layouts: the hero preview on Home
// (home_scroll_view.xml), the poster rails and cards
// (homepage_parent.xml, home_result_grid.xml), the search bar
// (fragment_search.xml), the title page (fragment_result.xml) and the player
// chrome (fragment_player.xml).
//
// The interpreter builds widgets but network images come from the host
// bridge (hostPoster), so posters are passed in as ready-made widgets.

import 'package:flutter/material.dart';

import 'ext_api.dart';

// ---- colors (CloudStream dark theme) ----

const Color csPrimary = Color(0xFF3D50FA);
const Color csAccent = Color(0xFF3B65F5);
const Color csGrayBackground = Color(0xFF2B2C30);
const Color csBlackBackground = Color(0xFF111111);
const Color csIconGray = Color(0xFF1C1C20);
const Color csBoxItem = Color(0xFF161616);
const Color csText = Color(0xFFE9EAEE);
const Color csGrayText = Color(0xFF9BA0A4);
const Color csWhite = Color(0xFFFFFFFF);
const Color csBlack = Color(0xFF000000);
const Color csDubBg = Color(0xFF3B65F5);
const Color csSubBg = Color(0xFFF53B66);
const Color csOngoing = Color(0xFFF53B66);
const Color csDarkBar = Color(0xCC121212);

// ---- measurements ----

const double csRadius = 10; // rounded_image_radius
const double csPadding = 15; // result_padding
const double csPosterWidth = 114; // home_result_grid.xml
const double csPosterHeight = 180;

// ---- text styles ----

const TextStyle csHeader = TextStyle(
    color: csText, fontSize: 18, fontWeight: FontWeight.bold, height: 1.2);
const TextStyle csBody = TextStyle(color: csText, fontSize: 15, height: 1.35);
const TextStyle csMuted =
    TextStyle(color: csGrayText, fontSize: 15, height: 1.35);
const TextStyle csSmall =
    TextStyle(color: csGrayText, fontSize: 12.5, height: 1.4);
const TextStyle csTitle = TextStyle(
    color: csText, fontSize: 20, fontWeight: FontWeight.bold, height: 1.2);

// ---- surfaces ----

/// The dark grey background every CloudStream page sits on.
class CsPage extends StatelessWidget {
  const CsPage({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(color: csGrayBackground, child: child);
  }
}

/// The black gradient CloudStream lays over the bottom of posters and hero
/// images (background_shadow.xml).
class CsBottomShadow extends StatelessWidget {
  const CsBottomShadow({super.key, required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        height: height,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x00000000), csBlackBackground],
          ),
        ),
      ),
    );
  }
}

/// A small rounded label, like CloudStream's SearchBox-based badges.
class CsBadge extends StatelessWidget {
  const CsBadge({super.key, required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 1, right: 1, bottom: 1),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration:
          BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)),
      child: Text(text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
              color: csWhite, fontSize: 9.5, fontWeight: FontWeight.bold)),
    );
  }
}

/// The rounded poster card (home_result_grid.xml): an image with a shadow at
/// the bottom, the badges on the right edge and the title underneath.
class CsPoster extends StatelessWidget {
  const CsPoster({
    super.key,
    required this.image,
    required this.title,
    this.episode,
    this.rating,
    this.isDub = false,
    this.isSub = false,
    this.quality,
    this.onTap,
    this.width = csPosterWidth,
    this.height = csPosterHeight,
  });

  final Widget image;
  final String title;
  final String? episode;
  final String? rating;
  final bool isDub;
  final bool isSub;
  final String? quality;
  final VoidCallback? onTap;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: width,
        height: height,
        margin: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: csGrayBackground,
          borderRadius: BorderRadius.circular(csRadius),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            image,
            const CsBottomShadow(height: 60),
            Positioned(
              top: 2,
              right: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (quality != null && quality!.isNotEmpty)
                    CsBadge(text: quality!, color: csPrimary),
                  if (isDub) const CsBadge(text: 'DUB', color: csDubBg),
                  if (isSub) const CsBadge(text: 'SUB', color: csSubBg),
                  if (rating != null && rating!.isNotEmpty)
                    CsBadge(text: rating!, color: csBlack),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (episode != null && episode!.isNotEmpty)
                      CsBadge(text: episode!, color: csPrimary),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: csText,
                            fontSize: 12,
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A rail header with the forward arrow ("Continue Watching", "Trending").
class CsRailHeader extends StatelessWidget {
  const CsRailHeader({super.key, required this.title, this.onMore});

  final String title;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onMore,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
        child: Row(
          children: [
            Expanded(
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: csHeader),
            ),
            if (onMore != null) const Icon(Icons.arrow_forward, color: csWhite),
          ],
        ),
      ),
    );
  }
}

/// The hero preview at the top of Home (home_scroll_view.xml): a big image,
/// two shadows and the title + tags centered near the bottom.
class CsHero extends StatelessWidget {
  const CsHero({
    super.key,
    required this.image,
    required this.title,
    this.tags = '',
    this.height = 480,
    this.onTap,
  });

  final Widget image;
  final String title;
  final String tags;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            image,
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SizedBox(
                height: 150,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [csBlackBackground, Color(0x00000000)],
                    ),
                  ),
                ),
              ),
            ),
            const CsBottomShadow(height: 300),
            Positioned(
              left: 0,
              right: 0,
              bottom: 100,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 30),
                    child: Text(title,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: csWhite,
                            fontSize: 17,
                            fontWeight: FontWeight.bold)),
                  ),
                  if (tags.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(30, 4, 30, 0),
                      child: Text(tags,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              const TextStyle(color: csWhite, fontSize: 14)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The rounded search field with the filter icon (fragment_search.xml).
class CsSearchBar extends StatelessWidget {
  const CsSearchBar({
    super.key,
    required this.controller,
    required this.onSubmit,
    this.onFilter,
    this.hint = 'Search',
  });

  final TextEditingController controller;
  final void Function(String) onSubmit;
  final VoidCallback? onFilter;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      margin: const EdgeInsets.all(10),
      decoration: BoxDecoration(
          color: csBlackBackground, borderRadius: BorderRadius.circular(20)),
      child: Row(
        children: [
          const SizedBox(width: 12),
          const Icon(Icons.search, color: csGrayText, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              onSubmitted: onSubmit,
              textInputAction: TextInputAction.search,
              style: const TextStyle(color: csText, fontSize: 14),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: const TextStyle(color: csGrayText, fontSize: 14),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.tune, color: csText, size: 22),
            onPressed: onFilter,
          ),
        ],
      ),
    );
  }
}

/// A selectable chip row (CloudStream's MultiSelectButton filter row).
class CsChipRow extends StatelessWidget {
  const CsChipRow({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelect,
  });

  final List<String> labels;
  final int selected;
  final void Function(int) onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        children: [
          for (var i = 0; i < labels.length; i++)
            GestureDetector(
              onTap: () => onSelect(i),
              child: Container(
                margin: const EdgeInsets.only(right: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: i == selected ? csText : csIconGray,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(labels[i],
                    style: TextStyle(
                        color: i == selected ? csIconGray : csText,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
              ),
            ),
        ],
      ),
    );
  }
}

/// A white primary button (CloudStream's WhiteButton).
class CsPrimaryButton extends StatelessWidget {
  const CsPrimaryButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon ?? Icons.play_arrow, color: csIconGray, size: 20),
        label: Text(label,
            style: const TextStyle(
                color: csIconGray,
                fontSize: 14,
                fontWeight: FontWeight.bold)),
        style: ElevatedButton.styleFrom(
          backgroundColor: csText,
          foregroundColor: csIconGray,
          elevation: 0,
          padding: const EdgeInsets.symmetric(vertical: 12),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        ),
      ),
    );
  }
}

/// A dark secondary button (CloudStream's BlackButton).
class CsSecondaryButton extends StatelessWidget {
  const CsSecondaryButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.selected = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon ?? Icons.add, color: csText, size: 18),
      label: Text(label, style: const TextStyle(color: csText, fontSize: 13)),
      style: OutlinedButton.styleFrom(
        backgroundColor: selected ? csPrimary : csIconGray,
        side: const BorderSide(color: csGrayText, width: 0.5),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
    );
  }
}

/// The meta row on the title page: the provider as a small button, then
/// type, year, rating and status as text (fragment_result.xml).
class CsMetaRow extends StatelessWidget {
  const CsMetaRow({super.key, required this.items, this.site});

  final List<String> items;
  final String? site;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (site != null && site!.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
                color: csIconGray, borderRadius: BorderRadius.circular(4)),
            child: Text(site!,
                style: const TextStyle(
                    color: csText,
                    fontSize: 12,
                    fontWeight: FontWeight.bold)),
          ),
        for (final item in items)
          if (item.isNotEmpty)
            Text(item, style: const TextStyle(color: csWhite, fontSize: 15)),
      ],
    );
  }
}

/// One episode row (result_episode.xml): a play marker with the watched
/// progress, the title, and the size on the right.
class CsEpisodeRow extends StatelessWidget {
  const CsEpisodeRow({
    super.key,
    required this.name,
    this.subtitle,
    this.watched = 0,
    this.onTap,
  });

  final String name;
  final String? subtitle;
  final double watched; // 0-1
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 50,
        margin: const EdgeInsets.only(bottom: 5),
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(csRadius),
            border: Border.all(color: csGrayText, width: 0.5)),
        child: Row(
          children: [
            const SizedBox(width: 8),
            SizedBox(
              width: 30,
              height: 30,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  const Icon(Icons.play_arrow, color: csText, size: 26),
                  if (watched > 0)
                    SizedBox(
                      width: 30,
                      height: 30,
                      child: CircularProgressIndicator(
                        value: watched.clamp(0, 1),
                        strokeWidth: 2,
                        color: csWhite,
                        backgroundColor: const Color(0x4D121212),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: csText, fontSize: 14)),
            ),
            if (subtitle != null && subtitle!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Text(subtitle!,
                    style: const TextStyle(color: csGrayText, fontSize: 12)),
              ),
          ],
        ),
      ),
    );
  }
}

/// The loading shimmer CloudStream shows while a page loads: grey blocks.
class CsLoading extends StatelessWidget {
  const CsLoading({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(csPadding),
      children: [
        Container(
          height: 160,
          decoration: BoxDecoration(
              color: csBoxItem, borderRadius: BorderRadius.circular(csRadius)),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < 5; i++)
          Container(
            height: 16,
            margin: const EdgeInsets.only(bottom: 10),
            width: i.isEven ? double.infinity : 180,
            decoration: BoxDecoration(
                color: csBoxItem, borderRadius: BorderRadius.circular(3)),
          ),
        const SizedBox(height: 12),
        for (var i = 0; i < 3; i++)
          Container(
            height: 50,
            margin: const EdgeInsets.only(bottom: 6),
            decoration: BoxDecoration(
                color: csBoxItem, borderRadius: BorderRadius.circular(csRadius)),
          ),
      ],
    );
  }
}

/// The error state with the reload and open-in-browser buttons
/// (fragment_result.xml).
class CsError extends StatelessWidget {
  const CsError({
    super.key,
    required this.message,
    this.onReload,
    this.onOpenInBrowser,
  });

  final String message;
  final VoidCallback? onReload;
  final VoidCallback? onOpenInBrowser;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onReload != null)
              CsPrimaryButton(
                  label: 'Reload', icon: Icons.autorenew, onPressed: onReload),
            const SizedBox(height: 8),
            if (onOpenInBrowser != null)
              CsSecondaryButton(
                  label: 'Open in browser',
                  icon: Icons.public,
                  onPressed: onOpenInBrowser),
            const SizedBox(height: 12),
            Text(message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: csText, fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

/// Formats seconds as CloudStream does: "12m" or "1h 12m".
String csDuration(double seconds) {
  final s = seconds.isFinite && seconds > 0 ? seconds.toInt() : 0;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  if (h > 0) return '${h}h ${m}m';
  return '${m}m';
}

/// Formats a position as a video time: 01:23 or 1:01:23.
String csTime(double seconds) {
  final s = seconds.isFinite && seconds > 0 ? seconds.toInt() : 0;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
}
