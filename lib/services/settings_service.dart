import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App-wide display caps and the listener's own text-size preference.
///
/// Mirrors the website's Normal / Large / Larger control and ecommerce_app's
/// clamped text scaling: every size in the app is scaled by
/// `deviceScale × userScale`, both bounded, so neither a huge OS font size nor
/// a large "display size" setting can break the layout.
class SettingsService extends ChangeNotifier {
  static const _textKey = 'mehfil.textScale.v1';
  static const _tourKey = 'mehfil.tourSeen.v1';

  bool _tourSeen = true; // assume seen until load says otherwise (no flash)
  bool get tourSeen => _tourSeen;

  /// The hard ceiling on the OS text-scale we honour. Past this, buttons and
  /// rows stop fitting; the app grows text up to here and no further.
  static const double maxDeviceTextScale = 1.3;

  /// The listener's in-app steps, on top of the (capped) device scale.
  static const Map<String, double> steps = {
    'Normal': 1.0,
    'Large': 1.15,
    'Larger': 1.3,
  };

  /// The absolute ceiling on the combined scale, so even Larger on a big OS
  /// setting stays within what the layout can take.
  static const double maxCombinedScale = 1.55;

  /// Every text runs a touch larger than the device default, everywhere — the
  /// base type was reading small. Normal mode is this; Large/Larger stack on top.
  static const double baseScale = 1.09;

  double _userScale = 1.0;
  double get userScale => _userScale;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _userScale = prefs.getDouble(_textKey) ?? 1.0;
    _tourSeen = prefs.getBool(_tourKey) ?? false;
    notifyListeners();
  }

  Future<void> markTourSeen() async {
    _tourSeen = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_tourKey, true);
  }

  Future<void> setUserScale(double scale) async {
    _userScale = scale;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_textKey, scale);
  }

  /// The final text scale to apply, given the device's requested scale.
  /// `min(device, cap) × user`, bounded by the combined ceiling.
  double effectiveScale(double deviceScale) {
    final capped = deviceScale.clamp(0.0, maxDeviceTextScale);
    return (baseScale * capped * _userScale).clamp(0.0, maxCombinedScale);
  }
}
