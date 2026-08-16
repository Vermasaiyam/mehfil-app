import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/settings_service.dart';
import '../theme.dart';

/// The listener's own controls — currently text size, matching the website's
/// Normal / Large / Larger. Kept behind a sheet so the main screen stays quiet.
class SettingsSheet extends StatelessWidget {
  const SettingsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final set = context.watch<SettingsService>();

    return Container(
      decoration: const BoxDecoration(
        color: AppInk.c800,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 20),
          Text('Text size',
              style: TextStyle(
                  color: Cream.c50, fontSize: 18, fontFamily: 'Georgia')),
          const SizedBox(height: 4),
          Text('Larger text, across the whole app.',
              style: TextStyle(color: Cream.c400, fontSize: 13)),
          const SizedBox(height: 14),
          Row(
            children: [
              for (final entry in SettingsService.steps.entries)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _Choice(
                      label: entry.key,
                      selected: (set.userScale - entry.value).abs() < 0.01,
                      onTap: () => set.setUserScale(entry.value),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? Cream.c50 : AppInk.c700,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppInk.c900 : Cream.c200,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}
