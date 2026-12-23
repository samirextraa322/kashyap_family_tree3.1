import 'package:flutter/material.dart';

/// Named identifiers for bottom navigation tabs.
enum AppTab { home, events, tree, community, profile }

/// Configuration for one bottom navigation destination.
class AppTabConfig {
  final AppTab tab;
  final String labelEn;
  final String labelNe;
  final IconData icon;
  final IconData selectedIcon;
  final bool visible;

  const AppTabConfig({
    required this.tab,
    required this.labelEn,
    required this.labelNe,
    required this.icon,
    required this.selectedIcon,
    this.visible = true,
  });
}

/// Ordered bottom navigation tabs. Reorder, hide, or rename any tab here.
const List<AppTabConfig> appTabs = [
  AppTabConfig(
    tab: AppTab.home,
    labelEn: 'Home',
    labelNe: 'गृह',
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
  ),
  AppTabConfig(
    tab: AppTab.events,
    labelEn: 'Events',
    labelNe: 'कार्यक्रम',
    icon: Icons.event_outlined,
    selectedIcon: Icons.event,
  ),
  AppTabConfig(
    tab: AppTab.tree,
    labelEn: 'Tree',
    labelNe: 'वंशवृक्ष',
    icon: Icons.account_tree_outlined,
    selectedIcon: Icons.account_tree,
  ),
  AppTabConfig(
    tab: AppTab.community,
    labelEn: 'Community',
    labelNe: 'समुदाय',
    icon: Icons.groups_outlined,
    selectedIcon: Icons.groups,
  ),
  AppTabConfig(
    tab: AppTab.profile,
    labelEn: 'Profile',
    labelNe: 'प्रोफाइल',
    icon: Icons.person_outline,
    selectedIcon: Icons.person,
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
