import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../nav.dart';
import '../services/auth_service.dart';
import '../screens/account_sheet.dart';
import '../theme.dart';

/// The identity entry point, Spotify-style: a round avatar top-left of every
/// primary tab. Google photo when there is one, a letter monogram when signed
/// in without one, a generic person circle for a guest. Tapping opens the
/// "You" sheet — the same `AccountSheet` the old person-icon opened.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, this.size = 32});
  final double size;

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthService>().user;
    final photo = user?.photo;
    final letter = (user?.name.isNotEmpty ?? false)
        ? user!.name.characters.first.toUpperCase()
        : null;

    Widget inner;
    if (photo != null && photo.isNotEmpty) {
      inner = CachedNetworkImage(
        imageUrl: photo,
        fit: BoxFit.cover,
        memCacheWidth: 96,
        fadeInDuration: Duration.zero,
        placeholder: (_, __) => Container(color: AppInk.c600),
        errorWidget: (_, __, ___) => _monogram(letter),
      );
    } else if (letter != null) {
      inner = _monogram(letter);
    } else {
      // A guest: a quiet grey disc with a muted glyph, like Spotify's. No bright
      // ring or cream icon — that read as a harsh white badge on the dark header.
      inner = Container(
        color: AppInk.c600,
        child: const Icon(Icons.person_rounded, color: Cream.c400, size: 18),
      );
    }

    return Semantics(
      button: true,
      label: 'You',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => openOnce('AccountSheet', () => showModalBottomSheet(
              context: context,
              backgroundColor: Colors.transparent,
              isScrollControlled: true,
              builder: (_) => const SafeArea(top: false, child: AccountSheet()),
            )),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            // A hairline, not a bright ring — barely there on ink.
            border: Border.all(color: Colors.white.withValues(alpha: 0.10), width: 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: inner,
        ),
      ),
    );
  }

  Widget _monogram(String? letter) => Container(
        color: Gold.c400.withValues(alpha: 0.18),
        alignment: Alignment.center,
        child: Text(letter ?? '',
            style: const TextStyle(
                color: Gold.c400, fontSize: 14, fontWeight: FontWeight.w700)),
      );
}
