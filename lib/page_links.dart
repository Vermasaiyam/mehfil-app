import 'package:flutter/material.dart';

import 'main.dart' show navigatorKey;
import 'nav.dart';
import 'screens/about_screen.dart';
import 'screens/insights_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/recap_screen.dart';
import 'screens/settings_sheet.dart';
import 'screens/widgets_screen.dart';

/// One link per screen, the same path on the website and in the app, so a
/// notification can carry it. [where]: `both`, `app` (the website has no such
/// page) or `web` (the app opens it in the browser).
class PageLink {
  const PageLink(this.path, this.label, [this.where = 'both']);
  final String path, label, where;
}

const List<PageLink> pageLinks = [
  PageLink('/', 'Home'),
  PageLink('/search', 'Search'),
  PageLink('/library', 'Library'),
  PageLink('/spotlight', 'Spotlight'),
  PageLink('/recap', 'Recap'),
  PageLink('/insights', 'Insights'),
  PageLink('/about', 'About'),
  PageLink('/privacy', 'Privacy'),
  PageLink('/terms', 'Terms'),
  PageLink('/settings', 'Settings', 'app'),
  PageLink('/notifications', 'Notifications', 'app'),
  PageLink('/widgets', 'Home-screen widgets', 'app'),
  PageLink('/faq', 'FAQ', 'web'),
  PageLink('/how-it-works', 'How it works', 'web'),
  PageLink('/download', 'Download the app', 'web'),
  PageLink('/spotify-playlist', 'Play a Spotify playlist', 'web'),
];

/// Show the screen that [path] names. False when the app has no such screen
/// (the caller then carries on as before).
bool openPagePath(String path) {
  final p = path.length > 1 ? path.replaceAll(RegExp(r'/+$'), '') : path;
  final tab = const {'/': 0, '/search': 1, '/library': 2, '/spotlight': 3}[p];
  if (tab != null) {
    navigatorKey.currentState?.popUntil((r) => r.isFirst);
    tabRequest.value = tab;
    return true;
  }
  final Route<void>? route = switch (p) {
    '/recap' => MaterialPageRoute(
        settings: const RouteSettings(name: 'recap'), builder: (_) => const RecapScreen()),
    '/insights' => MaterialPageRoute(
        settings: const RouteSettings(name: 'insights'), builder: (_) => const InsightsScreen()),
    '/settings' => SettingsScreen.route(),
    '/notifications' => NotificationsScreen.route(),
    '/widgets' => WidgetsScreen.route(),
    '/about' => AboutScreen.route(),
    _ => null,
  };
  if (route == null) return false;
  navigatorKey.currentState?.popUntil((r) => r.isFirst);
  navigatorKey.currentState?.push(route);
  return true;
}
