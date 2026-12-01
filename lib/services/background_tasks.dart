import 'dart:io';

import 'package:workmanager/workmanager.dart';

import 'reminder_service.dart';
import 'update_service.dart';

/// Background work that runs EVEN WHEN THE APP IS CLOSED, via WorkManager.
///
/// Why this exists: the "update available" notification used to fire only from
/// [UpdateService.check], which runs while the app is open — so a build shipped
/// while the app was closed was never announced until the next launch (by which
/// point the person is already in the app). There is no push server (no FCM), so
/// the only way to notice a new build with the app closed is to check on a
/// schedule in the background. WorkManager does exactly that.

const _updateCheckTask = 'mehfil.updateCheck';

/// The headless entry-point WorkManager runs in its own BACKGROUND isolate.
/// Must be a top-level function marked vm:entry-point so it survives
/// tree-shaking. Keep it tiny and self-contained: check the releases manifest
/// and, if a newer build exists, post the update notification (deduped per
/// version inside [ReminderService.notifyUpdateAvailable]). Any failure just
/// means no nudge this cycle.
@pragma('vm:entry-point')
void backgroundCallbackDispatcher() {
  Workmanager().executeTask((task, _) async {
    try {
      final upd = await UpdateService.backgroundCheck();
      if (upd != null) {
        await ReminderService()
            .notifyUpdateAvailable(versionCode: upd.code, versionName: upd.name);
      }
    } catch (_) {/* best-effort — the next cycle tries again */}
    return true;
  });
}

/// Register the periodic background update check (idempotent — the same unique
/// name with keep policy won't stack duplicates). Every 3 hours, only when a
/// network is available. Android only; a no-op elsewhere and fail-soft.
Future<void> registerBackgroundUpdateCheck() async {
  if (!Platform.isAndroid) return;
  try {
    await Workmanager().initialize(backgroundCallbackDispatcher);
    await Workmanager().registerPeriodicTask(
      _updateCheckTask,
      _updateCheckTask,
      frequency: const Duration(hours: 3),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingWorkPolicy.keep,
    );
  } catch (_) {/* background work is a bonus, never a blocker */}
}
