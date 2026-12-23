import '../widgets/look/app_icon.dart';

/// Named identifiers for bottom navigation tabs.
enum AppTab { home, events, tree, community, profile }

/// Configuration for one bottom navigation destination.
class AppTabConfig {
  final AppTab tab;
  final String labelEn;
  final String labelNe;
  final AppGlyph glyph;
  final bool visible;

  const AppTabConfig({
    required this.tab,
    required this.labelEn,
    required this.labelNe,
    required this.glyph,
    this.visible = true,
  });
}

/// Ordered bottom navigation tabs. Reorder, hide, or rename any tab here.
const List<AppTabConfig> appTabs = [
  AppTabConfig(
    tab: AppTab.home,
    labelEn: 'Home',
    labelNe: 'गृह',
    glyph: AppGlyph.home,
  ),
  AppTabConfig(
    tab: AppTab.events,
    labelEn: 'Events',
    labelNe: 'कार्यक्रम',
    glyph: AppGlyph.event,
  ),
  AppTabConfig(
    tab: AppTab.tree,
    labelEn: 'Tree',
    labelNe: 'वंशवृक्ष',
    glyph: AppGlyph.tree,
  ),
  AppTabConfig(
    tab: AppTab.community,
    labelEn: 'Community',
    labelNe: 'समुदाय',
    glyph: AppGlyph.people,
  ),
  AppTabConfig(
    tab: AppTab.profile,
    labelEn: 'Profile',
    labelNe: 'प्रोफाइल',
    glyph: AppGlyph.user,
  ),
];

/// Visible tabs in configured order.
List<AppTabConfig> get visibleAppTabs =>
    appTabs.where((entry) => entry.visible).toList(growable: false);

/// Named identifiers for Home screen sections.
enum HomeSection {
  greeting,
  nextInFamily,
  myFamily,
  search,
  notices,
  culture,
}

/// Configuration for one Home screen section.
class HomeSectionConfig {
  final HomeSection section;
  final bool visible;

  const HomeSectionConfig(this.section, {this.visible = true});
}

/// Ordered Home sections. Reorder or hide any section here.
const List<HomeSectionConfig> homeSections = [
  HomeSectionConfig(HomeSection.greeting),
  HomeSectionConfig(HomeSection.nextInFamily),
  HomeSectionConfig(HomeSection.myFamily),
  HomeSectionConfig(HomeSection.search),
  HomeSectionConfig(HomeSection.notices),
  HomeSectionConfig(HomeSection.culture),
];
