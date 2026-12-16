import 'package:flutter/material.dart';

import 'api.dart';
import 'models.dart';
import 'theme.dart';

/// Clinician confirms the SOURCE material for each procedure, once.
/// After that, patient explanations whose statements all pass the AI checks are shown immediately.
Future<void> showSignoffDialog(BuildContext context) {
  return showDialog<void>(context: context, builder: (_) => const _SignoffDialog());
}

class _SignoffDialog extends StatefulWidget {
  const _SignoffDialog();

  @override
  State<_SignoffDialog> createState() => _SignoffDialogState();
}

class _SignoffDialogState extends State<_SignoffDialog> {
  List<ProcedureInfo> _procs = [];
  bool _loading = true;
  String? _error;
  final _name = TextEditingController();
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final p = await Api.proceduresFull();
      if (mounted) setState(() => _procs = p);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sign(ProcedureInfo p) async {
    final who = _name.text.trim();
    if (who.isEmpty) {
      setState(() => _error = 'Enter your name first. It is saved with the sign-off.');
      return;
    }
    setState(() {
      _busy = p.id;
      _error = null;
    });
    try {
      await Api.signoff(p.id, who);
      await _load();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Approve source material', style: uiStyle(size: 18, weight: FontWeight.w700)),
      content: SizedBox(
        width: 560,
        child: _loading
            ? const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()))
            : SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'The AI writes explanations from source pages, like a textbook. Here you confirm, once per surgery, '
                      'that this textbook is accurate and suitable for patients. After that, explanations that pass the AI '
                      'checks can reach patients without a clinician reading each one. '
                      'Before you approve, you can open the kb folder and read what the sources say. '
                      'If sources are added or changed later, the approval expires.',
                      style: uiStyle(size: 13.5, color: kMuted, height: 1.45),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _name,
                      decoration: const InputDecoration(
                          labelText: 'Your name (clinician)', isDense: true),
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(_error!, style: uiStyle(size: 13, color: kRed)),
                      ),
                    const SizedBox(height: 14),
                    for (final p in _procs) _row(p),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }

  Widget _row(ProcedureInfo p) {
    final ok = p.signoffState == 'current';
    final stale = p.signoffState == 'stale';
    final status = ok
        ? 'Approved by ${p.reviewer}'
        : stale
            ? 'Sources changed since ${p.reviewer} approved them'
            : 'Not approved yet';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: surfaceBox(color: ok ? kGreenBg : Colors.white, border: ok ? kGreenBg : kBorder),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.name, style: uiStyle(weight: FontWeight.w600)),
                Text(status,
                    style: uiStyle(size: 12.5, color: ok ? kGreen : (stale ? kAmber : kMuted))),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (!ok)
            FilledButton(
              onPressed: _busy != null ? null : () => _sign(p),
              child: Text(_busy == p.id ? 'Saving...' : 'Approve'),
            ),
        ],
      ),
    );
  }
}
