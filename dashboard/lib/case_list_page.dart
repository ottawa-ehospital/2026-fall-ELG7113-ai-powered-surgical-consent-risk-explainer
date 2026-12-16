import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'models.dart';
import 'impact_page.dart';
import 'review_page.dart';
import 'shell.dart';
import 'signoff_dialog.dart';
import 'theme.dart';

class CaseListPage extends StatefulWidget {
  const CaseListPage({super.key});

  @override
  State<CaseListPage> createState() => _CaseListPageState();
}

class _CaseListPageState extends State<CaseListPage> {
  List<Explanation> _all = [];
  bool _loading = true;
  String? _error;
  String _filter = 'all';
  String _query = '';

  Timer? _timer;
  final Set<int> _sel = {};

  @override
  void initState() {
    super.initState();
    _load();
    // Keep the list fresh: new patient cases show up without pressing reload.
    _timer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted && !_loading) _load(silent: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final data = await Api.list();
      if (!mounted) return;
      setState(() {
        _all = data;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted && !silent) setState(() => _error = e.message);
    } catch (_) {
      if (mounted && !silent) {
        setState(() => _error =
            "Can't reach the backend. Start it with `python app.py` (port 5001), then try again.");
      }
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  Future<void> _deleteSelected() async {
    final ids = _sel.toList();
    final approved = _all.where((e) => ids.contains(e.id) && e.status == 'approved').length;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('Delete ${ids.length} case${ids.length == 1 ? '' : 's'}?',
            style: docStyle(size: 22, weight: FontWeight.w600)),
        content: Text(
          'This permanently removes ${ids.length == 1 ? 'it' : 'them'} and the audit history. '
          'Patients will no longer see ${ids.length == 1 ? 'it' : 'them'} on the patient page.'
          '${approved > 0 ? ' $approved of these ${approved == 1 ? 'is' : 'are'} already approved.' : ''}',
          style: uiStyle(color: kInkSoft, height: 1.5),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: kRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (go != true) return;
    try {
      final n = await Api.deleteMany(ids);
      if (!mounted) return;
      setState(() => _sel.clear());
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Deleted $n case${n == 1 ? '' : 's'}.')));
      _load(silent: true);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text("Couldn't delete. Is the backend running?")));
      }
    }
  }

  bool _isPending(Explanation e) => e.needsReview;

  /// Released to the patient after the AI checks and not waiting for a spot check.
  bool _isAiChecked(Explanation e) => e.status == 'auto_released' && !e.needsReview;

  List<Explanation> get _shown {
    var list = _all;
    if (_filter == 'pending') {
      list = list.where(_isPending).toList();
    } else if (_filter == 'ai') {
      list = list.where(_isAiChecked).toList();
    } else if (_filter != 'all') {
      list = list.where((e) => e.status == _filter).toList();
    }
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list
          .where((e) =>
              e.procedureName.toLowerCase().contains(q) ||
              e.profile.toLowerCase().contains(q) ||
              '#${e.id}'.contains(q))
          .toList();
    }
    return list;
  }

  Future<void> _newCase() async {
    List<Map<String, String>> procs;
    try {
      procs = await Api.procedures();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Can't reach the backend.")),
      );
      return;
    }
    if (!mounted) return;
    final created = await showDialog<Explanation>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _NewCaseDialog(procedures: procs),
    );
    if (created != null && mounted) {
      await _open(created); // go straight to the new draft
    }
  }

  Future<void> _open(Explanation e) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ReviewPage(id: e.id)),
    );
    if (mounted) _load(); // refresh the list when coming back
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, c) {
          final compact = c.maxWidth < 900;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Sidebar(compact: compact),
              Expanded(child: _content(compact)),
            ],
          );
        },
      ),
    );
  }

  Widget _content(bool compact) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: Padding(
          padding: EdgeInsets.fromLTRB(compact ? 20 : 36, 28, compact ? 20 : 36, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(),
              const SizedBox(height: 20),
              _statusBar(),
              const SizedBox(height: 22),
              _filters(),
              const SizedBox(height: 14),
              Expanded(child: _body(compact)),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- header
  Widget _header() {
    final pending = _all.where(_isPending).length;
    final approved = _all.where((e) => e.status == 'approved').length;
    final rejected = _all.where((e) => e.status == 'rejected').length;
    final aiChecked = _all.where(_isAiChecked).length;
    final summary = _loading
        ? 'Loading cases'
        : _all.isEmpty
            ? 'No cases yet'
            : '$pending awaiting review, $approved approved, $aiChecked AI-checked, $rejected rejected';
    return SizedBox(
      width: double.infinity,
      child: Wrap(
      spacing: 16,
      runSpacing: 14,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Cases',
                style: docStyle(size: 34, weight: FontWeight.w600, height: 1.1)),
            const SizedBox(height: 4),
            Text(summary, style: uiStyle(color: kMuted)),
          ],
        ),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 260,
              child: TextField(
                onChanged: (v) => setState(() => _query = v),
                style: uiStyle(),
                decoration: InputDecoration(
                  hintText: 'Search procedure or patient',
                  hintStyle: uiStyle(color: kMuted),
                  prefixIcon: const Icon(Icons.search, size: 20),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
            AppButton(
              label: 'Impact',
              icon: Icons.insights_outlined,
              kind: AppButtonKind.secondary,
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ImpactPage()),
              ),
            ),
            AppButton(
              label: 'Approve sources',
              icon: Icons.fact_check_outlined,
              kind: AppButtonKind.secondary,
              onPressed: () async {
                await showSignoffDialog(context);
              },
            ),
            AppButton(
              label: 'Patient page',
              icon: Icons.open_in_new,
              kind: AppButtonKind.secondary,
              onPressed: () => launchUrl(
                Uri.base.replace(queryParameters: {'view': 'patient', 'from': 'clinic'}),
                webOnlyWindowName: '_self',
              ),
            ),
            AppButton(
              label: 'New case',
              icon: Icons.add,
              onPressed: _newCase,
            ),
          ],
        ),
      ],
      ),
    );
  }

  /// One stacked bar instead of four separate number tiles.
  Widget _statusBar() {
    final pending = _all.where(_isPending).length;
    final approved = _all.where((e) => e.status == 'approved').length;
    final rejected = _all.where((e) => e.status == 'rejected').length;
    final aiChecked = _all.where(_isAiChecked).length;
    final total = pending + approved + rejected + aiChecked;

    Widget seg(int n, Color color) => n == 0
        ? const SizedBox.shrink()
        : Expanded(
            flex: n,
            child: Container(color: color),
          );

    Widget legend(String label, int n, Color color) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text('$label $n', style: uiStyle(size: 13, color: kMuted)),
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 8,
            child: total == 0
                ? Container(color: kBorder)
                : Row(children: [
                    seg(approved, kGreen),
                    seg(aiChecked, const Color(0xFF0F766E)),
                    seg(pending, const Color(0xFFF59E0B)),
                    seg(rejected, kRed),
                  ]),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 20,
          runSpacing: 6,
          children: [
            legend('Approved', approved, kGreen),
            legend('AI-checked', aiChecked, const Color(0xFF0F766E)),
            legend('Awaiting review', pending, const Color(0xFFF59E0B)),
            legend('Rejected', rejected, kRed),
          ],
        ),
      ],
    );
  }

  Widget _filters() {
    const options = {
      'all': 'All',
      'pending': 'Awaiting review',
      'approved': 'Approved',
      'ai': 'AI-checked',
      'rejected': 'Rejected',
    };
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: options.entries.map((o) {
        final selected = _filter == o.key;
        return InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => setState(() => _filter = o.key),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? kPrimary : Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: selected ? kPrimary : kBorder),
            ),
            child: Text(
              o.value,
              style: uiStyle(
                size: 13.5,
                weight: FontWeight.w600,
                color: selected ? Colors.white : kMuted,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  // ------------------------------------------------------------------ body
  Widget _body(bool compact) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.all(24),
          decoration: surfaceBox(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off, size: 36, color: kMuted),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center, style: uiStyle(height: 1.4)),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: _load, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    if (_all.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.note_add_outlined, size: 40, color: kMuted),
            const SizedBox(height: 12),
            Text('No cases yet', style: uiStyle(size: 18, weight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text('Generate a draft explanation for a procedure and a synthetic patient.',
                style: uiStyle(color: kMuted)),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _newCase,
              icon: const Icon(Icons.add),
              label: const Text('New case'),
            ),
          ],
        ),
      );
    }
    final shown = _shown;
    if (shown.isEmpty) {
      return Center(
        child: Text('No cases match this filter or search.',
            style: uiStyle(color: kMuted)),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_sel.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: kBlueBg,
                borderRadius: BorderRadius.circular(kRadius),
                border: Border.all(color: const Color(0xFFC7D7FE)),
              ),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('${_sel.length} selected',
                      style: uiStyle(weight: FontWeight.w700, color: kPrimary)),
                  AppButton(
                    label: 'Delete',
                    icon: Icons.delete_outline,
                    kind: AppButtonKind.secondary,
                    compact: true,
                    onPressed: _deleteSelected,
                  ),
                  AppButton(
                    label: 'Clear selection',
                    kind: AppButtonKind.quiet,
                    compact: true,
                    onPressed: () => setState(() => _sel.clear()),
                  ),
                ],
              ),
            ),
          Container(
            decoration: surfaceBox(),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                _tableHeader(compact, shown),
                for (var i = 0; i < shown.length; i++) ...[
                  const Divider(height: 1, color: kBorder),
                  _CaseRow(
                    e: shown[i],
                    compact: compact,
                    selected: _sel.contains(shown[i].id),
                    onToggle: () => setState(() {
                      _sel.contains(shown[i].id)
                          ? _sel.remove(shown[i].id)
                          : _sel.add(shown[i].id);
                    }),
                    onTap: () => _open(shown[i]),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tableHeader(bool compact, List<Explanation> shown) {
    final allOn = shown.isNotEmpty && shown.every((e) => _sel.contains(e.id));
    final style = uiStyle(size: 12.5, weight: FontWeight.w600, color: kMuted);
    return Container(
      color: const Color(0xFFF8FAFC),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: 36,
            child: Checkbox(
              value: allOn,
              onChanged: (v) => setState(() {
                if (allOn) {
                  _sel.removeAll(shown.map((e) => e.id));
                } else {
                  _sel.addAll(shown.map((e) => e.id));
                }
              }),
            ),
          ),
          const SizedBox(width: 44),
          Expanded(child: Text('Procedure and patient', style: style)),
          SizedBox(width: 150, child: Text('Status', style: style)),
          if (!compact) SizedBox(width: 110, child: Text('Created', style: style)),
          const SizedBox(width: 24),
        ],
      ),
    );
  }
}

class _CaseRow extends StatelessWidget {
  final Explanation e;
  final bool compact;
  final VoidCallback onTap;
  final bool selected;
  final VoidCallback onToggle;
  const _CaseRow({
    required this.e,
    required this.compact,
    required this.onTap,
    required this.selected,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        color: selected ? const Color(0xFFF3F6FF) : null,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Row(
          children: [
            SizedBox(
              width: 36,
              child: Checkbox(value: selected, onChanged: (_) => onToggle()),
            ),
            SizedBox(
              width: 44,
              child: Text('#${e.id}',
                  style: uiStyle(size: 13, weight: FontWeight.w600, color: kMuted)),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e.procedureName,
                      style: uiStyle(size: 15, weight: FontWeight.w600)),
                  const SizedBox(height: 3),
                  Text('Patient: ${e.profile}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: uiStyle(size: 13, color: kMuted)),
                ],
              ),
            ),
            SizedBox(
              width: 150,
              child: Align(alignment: Alignment.centerLeft, child: StatusChip(e.status)),
            ),
            if (!compact)
              SizedBox(
                width: 110,
                child: Text(relativeDate(e.createdAt),
                    style: uiStyle(size: 13, color: kMuted)),
              ),
            const Icon(Icons.chevron_right, color: kMuted),
          ],
        ),
      ),
    );
  }
}

class _NewCaseDialog extends StatefulWidget {
  final List<Map<String, String>> procedures;
  const _NewCaseDialog({required this.procedures});

  @override
  State<_NewCaseDialog> createState() => _NewCaseDialogState();
}

class _NewCaseDialogState extends State<_NewCaseDialog> {
  static const _examples = [
    '55-year-old man who smokes',
    '68-year-old man with type 2 diabetes',
    '45-year-old woman with obesity',
    '70-year-old man with lung disease',
  ];

  String? _procedure;
  final _profile = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _profile.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final profile = _profile.text.trim();
    if (_procedure == null || profile.isEmpty) {
      setState(() => _error = 'Choose a procedure and describe the patient.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await Api.generate(_procedure!, profile);
      if (mounted) Navigator.pop(context, created);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not reach the backend, or it took too long.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius)),
      title: Text('New case', style: uiStyle(size: 20, weight: FontWeight.w700)),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Procedure', style: uiStyle(weight: FontWeight.w600)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _procedure,
                hint: const Text('Choose a procedure'),
                items: widget.procedures
                    .map((p) => DropdownMenuItem(value: p['id'], child: Text(p['name']!)))
                    .toList(),
                onChanged: _busy ? null : (v) => setState(() => _procedure = v),
              ),
              const SizedBox(height: 18),
              Text('Patient profile (synthetic)', style: uiStyle(weight: FontWeight.w600)),
              const SizedBox(height: 8),
              TextField(
                controller: _profile,
                enabled: !_busy,
                maxLength: 300,
                maxLines: 2,
                decoration: const InputDecoration(
                  hintText: 'e.g. 55-year-old man who smokes',
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: _examples
                    .map((s) => ActionChip(
                          label: Text(s, style: uiStyle(size: 12.5)),
                          onPressed: _busy ? null : () => setState(() => _profile.text = s),
                        ))
                    .toList(),
              ),
              if (_busy) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Text('Writing the draft and attaching sources. This takes 10 to 20 seconds.',
                    style: uiStyle(size: 13, color: kMuted)),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: uiStyle(color: kRed)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _generate,
          child: const Text('Generate draft'),
        ),
      ],
    );
  }
}
