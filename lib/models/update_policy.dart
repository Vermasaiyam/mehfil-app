/// WHEN MEHFIL ASKS TO BE UPDATED, AND WHEN IT STOPS ASKING NICELY.
///
/// The rule used to be three numbers written into [UpdateService]: a major
/// release gated on the first launch, a minor on the seventh, a patch on the
/// thirteenth. Changing any of them — or turning the nagging off for a week —
/// meant a new build, which is a strange thing to need when the thing being
/// tuned is how hard the app pushes new builds.
///
/// So it is a document now, `config/updates`, written by an admin and read by
/// every copy of the app. The defaults here are exactly the old numbers, so an
/// app that has never seen the document behaves as it always did.
///
/// A "wait" is one launch on which an update was available and not taken,
/// counted once per app session. The comparison is a `>`: an allowance of 6
/// means six launches pass and the SEVENTH is gated.
///
/// Pure — no Firebase, no widgets — so every rule here is testable. The twin
/// on the website is lib/updatePolicy.ts; change one, change the other.
library;

/// The largest allowance an admin can set. A year of daily launches is well
/// past "a nudge" and into "never", which [neverForce] says better.
const int kMaxUpdateWaits = 365;

/// An allowance meaning NEVER force: the banner can be dismissed for ever.
const int kNeverForce = -1;

class UpdatePolicy {
  const UpdatePolicy({
    this.enabled = true,
    this.majorWaits = 0,
    this.minorWaits = 6,
    this.patchWaits = 12,
  });

  /// Today's behaviour, and what every client falls back to.
  static const UpdatePolicy standard = UpdatePolicy();

  /// Master switch. Off means the app never mentions an update at all — no
  /// banner, no gate — however far behind it is. For a week when the merchant
  /// would rather nobody was interrupted.
  final bool enabled;

  /// Launches allowed before a major (1.x.x → 2.x.x) update is forced.
  final int majorWaits;

  /// Launches allowed before a minor (x.1.x → x.2.x) update is forced.
  final int minorWaits;

  /// Launches allowed before a patch (x.x.1 → x.x.2) update is forced.
  final int patchWaits;

  /// The allowance for a bump of this size: 3 = major, 2 = minor, anything
  /// else = patch. Mirrors UpdateService's own numbering.
  int waitsFor(int bump) => switch (bump) {
        3 => majorWaits,
        2 => minorWaits,
        _ => patchWaits,
      };

  /// Is an update of this [bump] size, passed over on [waits] launches, now
  /// forced? A negative allowance is [kNeverForce]: always a choice.
  bool forced(int bump, int waits) {
    final allowance = waitsFor(bump);
    if (allowance < 0) return false;
    return waits > allowance;
  }

  /// Read the document. Anything missing, malformed or out of range falls back
  /// to the standard value for that field rather than failing the whole
  /// policy: a half-written document must never leave the app unable to decide.
  factory UpdatePolicy.parse(Object? raw) {
    if (raw is! Map) return standard;
    int waits(Object? v, int fallback) {
      final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}');
      if (n == null) return fallback;
      if (n < 0) return kNeverForce;
      return n > kMaxUpdateWaits ? kMaxUpdateWaits : n;
    }

    return UpdatePolicy(
      enabled: raw['enabled'] != false,
      majorWaits: waits(raw['majorWaits'], standard.majorWaits),
      minorWaits: waits(raw['minorWaits'], standard.minorWaits),
      patchWaits: waits(raw['patchWaits'], standard.patchWaits),
    );
  }

  Map<String, Object?> toMap() => {
        'enabled': enabled,
        'majorWaits': majorWaits,
        'minorWaits': minorWaits,
        'patchWaits': patchWaits,
      };

  UpdatePolicy copyWith({
    bool? enabled,
    int? majorWaits,
    int? minorWaits,
    int? patchWaits,
  }) =>
      UpdatePolicy(
        enabled: enabled ?? this.enabled,
        majorWaits: majorWaits ?? this.majorWaits,
        minorWaits: minorWaits ?? this.minorWaits,
        patchWaits: patchWaits ?? this.patchWaits,
      );
}
