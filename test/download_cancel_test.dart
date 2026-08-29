import 'package:flutter_test/flutter_test.dart';
import 'package:mehfil_app/models/track.dart';
import 'package:mehfil_app/state/player_controller.dart';

/// Cancel-all must stop the run AT ONCE for the UI: the in-flight song and every
/// queued one flip to cancelled immediately (the stream then aborts on its own),
/// so the sheet/ring no longer read "Downloading…" — the "Cancel all did
/// nothing" bug. Done songs are left alone (a cancel is not an undo).
void main() {
  DownloadManager mgrWith(Map<String, DlStatus> statuses) {
    final mgr = DownloadManager(
      statuses.keys.map((t) => Track(title: t)).toList(),
      video: false,
      forOffline: true,
    );
    var i = 0;
    for (final st in statuses.values) {
      mgr.items[i++].status = st;
    }
    return mgr;
  }

  test('cancelAll stops the in-flight and the queued, keeps the done', () {
    final mgr = mgrWith({
      'done': DlStatus.done,
      'live': DlStatus.downloading,
      'next': DlStatus.queued,
    });
    mgr.cancelAll();

    expect(mgr.cancelledAll, isTrue);
    expect(mgr.items[0].status, DlStatus.done); // untouched
    expect(mgr.items[1].status, DlStatus.cancelled); // was in flight
    expect(mgr.items[1].cancel, isTrue); // and the stream is told to abort
    expect(mgr.items[2].status, DlStatus.cancelled); // was waiting
    expect(mgr.active, isFalse); // nothing left running → ring/Cancel-all hide
  });
}
