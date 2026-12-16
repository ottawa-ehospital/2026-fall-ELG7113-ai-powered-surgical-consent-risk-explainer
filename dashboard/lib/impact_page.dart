import 'package:flutter/material.dart';

import 'api.dart';
import 'theme.dart';

/// Shows how much review work the AI checks take off the clinician (patient requests only).
class ImpactPage extends StatefulWidget {
  const ImpactPage({super.key});

  @override
  State<ImpactPage> createState() => _ImpactPageState();
}

class _ImpactPageState extends State<ImpactPage> {
  Map<String, dynamic>? _d;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await Api.impact();
      if (mounted) setState(() => _d = d);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = "Can't reach the backend. Is python app.py running?");
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  int _n(Map<String, dynamic> m, String k) => (m[k] as num?)?.toInt() ?? 0;
  int _pct(int a, int b) => b == 0 ? 0 : (a * 100 / b).round();

  static const _reasonText = {
    'verifier': 'The checking AI found the statement unsupported or only partly supported',
    'weak': 'Few of its words appear in the cited source',
    'nocite': 'No citation',
    'missing': 'Cited a source that does not exist',
    'sex': 'Wording that does not fit the patient’s sex',
    'section': 'Held with the rest of a safety section (risks or warning signs)',
    'unverified': 'The checking AI could not judge it',
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: Column(
        children: [
          Container(
            height: 68,
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: kBorder)),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Row(
                    children: [
                      AppButton(
                        label: 'Cases',
                        icon: Icons.arrow_back_rounded,
                        kind: AppButtonKind.secondary,
                        compact: true,
                        onPressed: () => Navigator.pop(context),
                      ),
                      const SizedBox(width: 16),
                      Text('Impact', style: uiStyle(size: 17, weight: FontWeight.w700)),
                      const Spacer(),
                      AppButton(
                        label: 'Refresh',
                        icon: Icons.refresh,
                        kind: AppButtonKind.quiet,
                        compact: true,
                        onPressed: _load,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading && _d == null) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: Text(_error!, style: uiStyle(color: kRed)));
    }
    final d = _d!;
    final cases = d['cases'] as Map<String, dynamic>;
    final st = d['statements'] as Map<String, dynamic>;
    final reasons = (d['hold_reasons'] as Map<String, dynamic>);
    final byProc = (d['by_procedure'] as List).cast<Map<String, dynamic>>();
    final total = _n(cases, 'total');
    final auto = _n(cases, 'released_auto');
    final sent = _n(cases, 'sent_to_clinician');
    final grade = (d['reading_grade_avg'] as num?)?.toDouble();

    if (total == 0) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.insights_outlined, size: 40, color: kMuted),
            const SizedBox(height: 12),
            Text('No patient requests yet', style: uiStyle(size: 18, weight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text('Make a request on the patient page and the numbers appear here.',
                style: uiStyle(color: kMuted)),
          ],
        ),
      );
    }

    final stTotal = _n(st, 'total');
    final stPassed = _n(st, 'passed');
    final stHeld = _n(st, 'held');

    return SingleChildScrollView(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 36, 24, 56),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('How much review work the AI checks take off the clinician',
                    style: docStyle(size: 36, weight: FontWeight.w600, height: 1.15)),
                const SizedBox(height: 10),
                Text('Counts patient requests only. Cases you create in the dashboard are not included.',
                    style: uiStyle(size: 15, color: kMuted)),
                const SizedBox(height: 28),
                _hero(total, auto, sent, _n(cases, 'waiting_now')),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: [
                    _StatCard(
                      icon: Icons.fact_check_outlined,
                      color: kTeal,
                      bg: kTealBg,
                      value: '$stTotal',
                      label: 'statements checked automatically',
                      sub: '$stPassed passed (${_pct(stPassed, stTotal)}%), $stHeld held back',
                    ),
                    _StatCard(
                      icon: Icons.thumb_up_alt_outlined,
                      color: kGreen,
                      bg: kGreenBg,
                      value: '${_n(cases, 'approved')}',
                      label: 'cases approved by a clinician',
                      sub: '${_n(cases, 'rejected')} rejected',
                    ),
                    _StatCard(
                      icon: Icons.menu_book_outlined,
                      color: kPrimary,
                      bg: kBlueBg,
                      value: grade == null ? '-' : grade.toStringAsFixed(1),
                      label: 'average reading grade',
                      sub: 'Patient materials should be about grade 8 or lower',
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                _card(
                  title: 'Why statements were held back',
                  subtitle: 'Each held statement waits for a clinician instead of reaching the patient.',
                  child: reasons.isEmpty
                      ? Text('Nothing has been held yet.', style: uiStyle(color: kMuted))
                      : Column(children: [
                          for (final e in (reasons.entries.toList()
                                ..sort((a, b) => (b.value as num).compareTo(a.value as num))))
                            _BarRow(
                              label: _reasonText[e.key] ?? e.key,
                              value: (e.value as num).toInt(),
                              max: stHeld == 0 ? 1 : stHeld,
                              color: const Color(0xFFF59E0B),
                            ),
                        ]),
                ),
                const SizedBox(height: 20),
                _card(
                  title: 'By surgery',
                  subtitle: 'Surgeries with thin sources are held more often. That is the system being careful.',
                  child: Column(children: [
                    for (final p in byProc)
                      _BarRow(
                        label: '${p['name']}  (${p['cases']} case${p['cases'] == 1 ? '' : 's'})',
                        value: _n(p, 'released'),
                        max: _n(p, 'cases') == 0 ? 1 : _n(p, 'cases'),
                        color: kTeal,
                        trailing: '${_pct(_n(p, 'released'), _n(p, 'cases'))}% released',
                      ),
                  ]),
                ),
                const SizedBox(height: 20),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF2F7),
                    borderRadius: BorderRadius.circular(kRadius),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.info_outline, size: 18, color: kMuted),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'What this shows: how many cases skipped the clinician queue and how many statements the AI passed. '
                          'It does not measure minutes saved, because that depends on how long a clinician spends per case. '
                          'It also does not prove the passed statements are correct. The accuracy of the checking AI is measured separately against hand grades.',
                          style: uiStyle(size: 13, color: kInkSoft, height: 1.55),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _hero(int total, int auto, int sent, int waiting) {
    final pct = _pct(auto, total);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: surfaceBox(radius: 18),
      child: Wrap(
        spacing: 40,
        runSpacing: 24,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$pct%',
                  style: docStyle(size: 76, weight: FontWeight.w600, height: 1.0, color: kTeal)),
              const SizedBox(height: 6),
              Text('of patient cases were released\nwithout waiting for a clinician',
                  style: uiStyle(size: 15, color: kInkSoft, height: 1.4)),
            ],
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 280, maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    height: 14,
                    child: Row(children: [
                      if (auto > 0) Expanded(flex: auto, child: Container(color: kTeal)),
                      if (sent > 0) Expanded(flex: sent, child: Container(color: const Color(0xFFF59E0B))),
                    ]),
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 22,
                  runSpacing: 8,
                  children: [
                    _legend(kTeal, 'Released by AI checks', auto),
                    _legend(const Color(0xFFF59E0B), 'Sent to a clinician', sent),
                  ],
                ),
                const SizedBox(height: 10),
                Text('$waiting waiting for a clinician right now',
                    style: uiStyle(size: 13.5, color: kMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _legend(Color c, String label, int n) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Text('$label  $n', style: uiStyle(size: 13.5, color: kInkSoft, weight: FontWeight.w600)),
        ],
      );

  Widget _card({required String title, required String subtitle, required Widget child}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: surfaceBox(radius: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: docStyle(size: 21, weight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(subtitle, style: uiStyle(size: 13.5, color: kMuted)),
            const SizedBox(height: 18),
            child,
          ],
        ),
      );
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color bg;
  final String value;
  final String label;
  final String sub;
  const _StatCard({
    required this.icon,
    required this.color,
    required this.bg,
    required this.value,
    required this.label,
    required this.sub,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 346,
      padding: const EdgeInsets.all(22),
      decoration: surfaceBox(radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, size: 21, color: color),
          ),
          const SizedBox(height: 16),
          Text(value, style: docStyle(size: 42, weight: FontWeight.w600, height: 1.0)),
          const SizedBox(height: 6),
          Text(label, style: uiStyle(size: 14.5, weight: FontWeight.w600, height: 1.3)),
          const SizedBox(height: 4),
          Text(sub, style: uiStyle(size: 13, color: kMuted, height: 1.4)),
        ],
      ),
    );
  }
}

class _BarRow extends StatelessWidget {
  final String label;
  final int value;
  final int max;
  final Color color;
  final String? trailing;
  const _BarRow({
    required this.label,
    required this.value,
    required this.max,
    required this.color,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final frac = max == 0 ? 0.0 : (value / max).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: uiStyle(size: 14, color: kInkSoft, height: 1.35))),
              const SizedBox(width: 12),
              Text(trailing ?? '$value',
                  style: uiStyle(size: 14, weight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: Stack(
              children: [
                Container(height: 9, color: const Color(0xFFEEF2F7)),
                FractionallySizedBox(
                  widthFactor: frac,
                  child: Container(height: 9, color: color),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
