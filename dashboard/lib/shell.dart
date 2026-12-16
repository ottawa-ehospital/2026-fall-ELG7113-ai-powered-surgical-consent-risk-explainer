import 'package:flutter/material.dart';

import 'theme.dart';

/// Left navigation. Collapses to icons on narrow screens.
class Sidebar extends StatelessWidget {
  final bool compact;
  const Sidebar({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final logo = Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: kPrimary, borderRadius: BorderRadius.circular(10)),
      child: const Icon(Icons.health_and_safety, color: Colors.white),
    );
    return Container(
      width: compact ? 76 : 248,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(right: BorderSide(color: kBorder)),
      ),
      padding: EdgeInsets.all(compact ? 14 : 20),
      child: Column(
        crossAxisAlignment: compact ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          if (compact)
            logo
          else
            Row(
              children: [
                logo,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Consent Explainer',
                          style: uiStyle(size: 15, weight: FontWeight.w700)),
                      Text('Clinician review',
                          style: uiStyle(size: 12.5, color: kMuted)),
                    ],
                  ),
                ),
              ],
            ),
          const SizedBox(height: 32),
          _NavItem(
            icon: Icons.folder_copy_outlined,
            label: 'Cases',
            sub: 'Review queue and history',
            selected: true,
            compact: compact,
          ),
          const Spacer(),
          if (compact)
            const Tooltip(
              message: 'AI-written and AI-checked. Doubtful statements wait for a clinician.',
              child: Icon(Icons.info_outline, color: kAmber),
            )
          else
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: kAmberBg,
                borderRadius: BorderRadius.circular(kRadius),
              ),
              child: Text(
                'AI-written and AI-checked. Statements that pass go to patients; anything doubtful waits here for a clinician.',
                style: uiStyle(size: 12.5, color: const Color(0xFF92400E), height: 1.4),
              ),
            ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final String sub;
  final bool selected;
  final bool compact;
  const _NavItem({
    required this.icon,
    required this.label,
    required this.sub,
    required this.selected,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? kPrimary : kMuted;
    return Tooltip(
      message: compact ? label : '',
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 12, vertical: 12),
        width: compact ? 48 : double.infinity,
        decoration: BoxDecoration(
          color: selected ? kBlueBg : Colors.transparent,
          borderRadius: BorderRadius.circular(kRadius),
        ),
        child: Row(
          mainAxisAlignment: compact ? MainAxisAlignment.center : MainAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 20),
            if (!compact) ...[
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: uiStyle(weight: FontWeight.w600, color: color)),
                    Text(sub, style: uiStyle(size: 12, color: kMuted, height: 1.3)),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
