import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'evidence.dart';
import 'models.dart';
import 'theme.dart';

/// Remembered between cases so the clinician types their name once.
String gReviewer = '';

/// The clinician's screen. Read the draft, click a statement to see the passage
/// it came from, tick each section when it has been checked, then approve or reject.
class ReviewPage extends StatefulWidget {
  final int id;
  const ReviewPage({super.key, required this.id});

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  Explanation? _e;
  List<Section> _sections = []; // working copy that the clinician edits
  bool _loading = true;
  bool _editing = false;
  bool _busy = false;
  String? _error;

  final Set<String> _checked = {}; // sections the clinician has checked
  Item? _selItem; // statement currently selected
  int? _viewSource; // source number shown in the evidence panel
  final Map<String, GlobalKey> _secKeys = {};
  bool _wide = true;

  List<Flag> _flagsFor(String title, int i) {
    if (_editing || _e == null) return const [];
    return _e!.flags.where((f) => f.section == title && f.index == i).toList();
  }

  int _flagCount(String title) =>
      _editing || _e == null ? 0 : _e!.flags.where((f) => f.section == title).length;

  bool get _locked =>
      _e != null && (_e!.status == 'approved' || _e!.status == 'rejected');
  int get _total => _sections.length;
  int get _done => _sections.where((s) => _checked.contains(s.title)).length;
  bool get _allChecked => _total > 0 && _done == _total;

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<Section> _copy(List<Section> src) => src
      .map((s) => Section(
            title: s.title,
            items: s.items
                .map((i) => Item(text: i.text, cites: List<int>.from(i.cites)))
                .toList(),
          ))
      .toList();

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final e = await Api.get(widget.id);
      if (!mounted) return;
      setState(() {
        _e = e;
        _sections = _copy(e.sections);
        _checked.clear();
        if (e.status == 'approved') {
          _checked.addAll(_sections.map((s) => s.title));
        }
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = "Can't reach the backend.");
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // ------------------------------------------------------------ selection
  void _pick(Item item, {int? cite}) {
    final n = cite ?? (item.cites.isNotEmpty ? item.cites.first : null);
    if (_wide) {
      setState(() {
        _selItem = item;
        _viewSource = n;
      });
    } else {
      setState(() => _selItem = item);
      if (n != null) _openSheet(item, n);
    }
  }

  void _openSheet(Item item, int n) {
    final matches = _e!.sources.where((s) => s.id == n);
    if (matches.isEmpty) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: kBg,
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: EvidenceCard(source: matches.first, item: item),
        ),
      ),
    );
  }

  void _scrollTo(String title) {
    final ctx = _secKeys[title]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
          alignment: 0.05);
    }
  }

  String _preview(int n) {
    final s = _e!.sources.where((x) => x.id == n);
    if (s.isEmpty) return '';
    final text = s.first.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final short = text.length > 140 ? '${text.substring(0, 140)}...' : text;
    return '${s.first.source}\n$short';
  }

  // -------------------------------------------------------------- actions
  Future<void> _save() async {
    final cleaned = _sections
        .map((s) => Section(
              title: s.title,
              items: s.items
                  .where((i) => i.text.trim().isNotEmpty)
                  .map((i) => Item(text: i.text.trim(), cites: i.cites))
                  .toList(),
            ))
        .toList();
    setState(() => _busy = true);
    try {
      final e = await Api.saveEdits(widget.id, cleaned);
      if (!mounted) return;
      setState(() {
        _e = e;
        _sections = _copy(e.sections);
        _editing = false;
        _checked.clear(); // the text changed, so it has to be checked again
        _selItem = null;
        _viewSource = null;
      });
      _snack('Edits saved. The original AI draft is kept for the record. Check the sections again.');
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (_) {
      _snack("Can't reach the backend.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _cancelEdit() {
    setState(() {
      _sections = _copy(_e!.sections);
      _editing = false;
    });
  }

  Future<void> _decide({required bool reject}) async {
    final r = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _ReviewDialog(reject: reject, initialName: gReviewer),
    );
    if (r == null) return;
    setState(() => _busy = true);
    try {
      final e = reject
          ? await Api.reject(widget.id, r['name']!, r['note']!)
          : await Api.approve(widget.id, r['name']!, note: r['note']!);
      gReviewer = r['name']!;
      if (!mounted) return;
      setState(() => _e = e);
      _snack(reject ? 'Explanation rejected.' : 'Explanation approved.');
    } on ApiException catch (e) {
      _snack(e.message);
    } catch (_) {
      _snack("Can't reach the backend.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    final e = _e;
    return Scaffold(
      body: Column(
        children: [
          _topBar(e),
          if (e != null) _strip(e),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? _errorView()
                    : _body(e!),
          ),
          if (e != null && !_loading && _error == null) _actionBar(),
        ],
      ),
    );
  }

  Widget _errorView() => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: uiStyle()),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: const Text('Try again')),
          ],
        ),
      );

  Widget _topBar(Explanation? e) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: kBorder)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 24, 10),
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
          Expanded(
            child: e == null
                ? const SizedBox.shrink()
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.procedureName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: uiStyle(size: 17, weight: FontWeight.w700)),
                      Text('Case #${e.id}, ${e.profile}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: uiStyle(size: 13, color: kMuted)),
                    ],
                  ),
          ),
          if (e != null && e.readingGrade != null) ...[
            Tooltip(
              message:
                  'Flesch-Kincaid reading grade of the whole explanation. Patient materials should be around grade 8 or lower.',
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: e.readingGrade! <= 8 ? kGreenBg : kAmberBg,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text('Reading grade ${e.readingGrade!.toStringAsFixed(1)}',
                    style: uiStyle(
                        size: 12.5,
                        weight: FontWeight.w600,
                        color: e.readingGrade! <= 8 ? kGreen : const Color(0xFF92400E))),
              ),
            ),
            const SizedBox(width: 10),
          ],
          if (e != null) StatusChip(e.status),
        ],
      ),
    );
  }

  /// Quiet strip under the top bar: what state is this draft in?
  Widget _strip(Explanation e) {
    Color bg, fg;
    IconData icon;
    String text;
    if (e.status == 'approved') {
      bg = kGreenBg;
      fg = kGreen;
      icon = Icons.verified_outlined;
      final note = (e.reviewerNote ?? '').isNotEmpty ? ' Note: ${e.reviewerNote}' : '';
      text = 'Approved by ${e.reviewer} on ${fmtDate(e.reviewedAt)}.$note';
    } else if (e.status == 'rejected') {
      bg = kRedBg;
      fg = kRed;
      icon = Icons.block;
      text = 'Rejected by ${e.reviewer} on ${fmtDate(e.reviewedAt)}. Reason: ${e.reviewerNote}';
    } else if (e.status == 'auto_released') {
      bg = const Color(0xFFCCFBF1);
      fg = const Color(0xFF0F766E);
      icon = Icons.fact_check_outlined;
      text = e.spotCheck
          ? 'Shown to the patient after the AI checks. Picked for a spot check: please verify it. Approve confirms it, Reject withdraws it from the patient.'
          : 'Shown to the patient after the AI checks. You can still approve it, edit it, or reject it to withdraw it.';
    } else if (e.source == 'patient') {
      bg = kAmberBg;
      fg = const Color(0xFF92400E);
      icon = Icons.info_outline;
      text = e.heldCount > 0
          ? '${e.heldCount} statement(s) were held back from the patient. The flagged ones need your check. Approving releases the whole explanation to the patient.'
          : 'Waiting for you. The patient cannot see this yet (for example, the source material for this procedure has not been signed off).';
    } else {
      bg = kAmberBg;
      fg = const Color(0xFF92400E);
      icon = Icons.info_outline;
      text =
          'AI draft. Do not use it with a patient until a clinician has checked every statement against its source and approved it.';
    }
    return Container(
      width: double.infinity,
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: uiStyle(size: 13.5, color: fg))),
        ],
      ),
    );
  }

  Widget _body(Explanation e) {
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 860;
      final rail = c.maxWidth >= 1180;
      _wide = wide; // handlers read this
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rail) _rail(),
          Expanded(child: _document(e)),
          if (wide) _evidencePanel(e),
        ],
      );
    });
  }

  // ----------------------------------------------------------------- rail
  Widget _rail() {
    final status = _e!.status;
    final subtitle = status == 'approved'
        ? 'Approved'
        : status == 'rejected'
            ? 'Closed'
            : '$_done of $_total sections checked';
    return Container(
      width: 248,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(right: BorderSide(color: kBorder)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 24, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Review checklist', style: uiStyle(size: 15, weight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(subtitle, style: uiStyle(size: 13, color: kMuted)),
          if (!_editing && _e!.flags.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '${_e!.flags.length} statement${_e!.flags.length == 1 ? '' : 's'} to look at closely',
              style: uiStyle(size: 13, color: const Color(0xFF92400E), weight: FontWeight.w600),
            ),
          ],
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: _total == 0 ? 0 : _done / _total,
              minHeight: 6,
              backgroundColor: kBorder,
              color: kGreen,
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: ListView(
              children: [for (final s in _sections) _railItem(s)],
            ),
          ),
        ],
      ),
    );
  }

  Widget _railItem(Section s) {
    final checked = _checked.contains(s.title);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _scrollTo(s.title),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        child: Row(
          children: [
            Icon(
              checked ? Icons.check_circle : Icons.radio_button_unchecked,
              size: 18,
              color: checked ? kGreen : kMuted,
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(s.title, style: uiStyle(size: 13.5))),
            if (_flagCount(s.title) > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(
                    color: kAmberBg, borderRadius: BorderRadius.circular(10)),
                child: Text('${_flagCount(s.title)}',
                    style: uiStyle(
                        size: 12, weight: FontWeight.w700, color: const Color(0xFF92400E))),
              ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------- document
  Widget _document(Explanation e) {
    final validIds = e.sources.map((s) => s.id).toSet();
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(horizontal: _wide ? 32 : 14, vertical: 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Container(
            width: double.infinity,
            padding: EdgeInsets.symmetric(horizontal: _wide ? 44 : 20, vertical: 36),
            decoration: surfaceBox(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _preparedFor(e),
                for (final s in _sections) _sectionBlock(s, validIds),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _preparedFor(Explanation e) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(e.procedureName,
              style: docStyle(size: 28, weight: FontWeight.w600, height: 1.2)),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.person_outline, size: 18, color: kPrimary),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Prepared for: ${e.profile}',
                    style: uiStyle(size: 14.5, weight: FontWeight.w500)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Draft written by ${e.model ?? 'the model'} from ${e.sources.length} source passages on ${fmtDate(e.createdAt)}.',
            style: uiStyle(size: 12.5, color: kMuted),
          ),
          const SizedBox(height: 20),
          const Divider(height: 1, color: kBorder),
        ],
      ),
    );
  }

  Widget _sectionBlock(Section s, Set<int> validIds) {
    final st = sectionStyle(s.title);
    final checked = _checked.contains(s.title);
    final key = _secKeys.putIfAbsent(s.title, () => GlobalKey());
    final numbered = s.title.toLowerCase().startsWith('questions');
    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration:
                    BoxDecoration(color: st.bg, borderRadius: BorderRadius.circular(12)),
                child: Icon(st.icon, size: 21, color: st.color),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.title, style: docStyle(size: 20, weight: FontWeight.w600, height: 1.2)),
                    Text(sectionSubtitle(s.title),
                        style: uiStyle(size: 13, color: kMuted, height: 1.3)),
                  ],
                ),
              ),
              if (!_locked || checked)
                _CheckPill(
                  checked: checked,
                  enabled: !_locked && !_editing,
                  onTap: () => setState(() {
                    if (checked) {
                      _checked.remove(s.title);
                    } else {
                      _checked.add(s.title);
                    }
                  }),
                ),
            ],
          ),
          const SizedBox(height: 8),
          const Divider(height: 1, color: kBorder),
          const SizedBox(height: 6),
          if (s.items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('Nothing in this section.', style: uiStyle(color: kMuted)),
            ),
          for (var i = 0; i < s.items.length; i++)
            _editing
                ? _editRow(s, s.items[i], validIds)
                : _readRow(s.title, i, s.items[i], validIds, st.color,
                    number: numbered ? i + 1 : null),
          if (_editing)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => s.items.add(Item(text: '', cites: []))),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add bullet'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _readRow(String title, int index, Item item, Set<int> validIds, Color accent,
      {int? number}) {
    final selected = identical(_selItem, item);
    final notice = isNotice(item.text);
    final flags = _flagsFor(title, index);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _pick(item),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
            decoration: BoxDecoration(
              color: selected ? kBlueBg : Colors.transparent,
              border: Border(
                left: BorderSide(color: selected ? accent : kBorder, width: 3),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (number != null)
                  SizedBox(
                    width: 28,
                    child: Text('$number.', style: docStyle(size: 16.5, color: kMuted)),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.text,
                        style: notice
                            ? docStyle(size: 16, color: kMuted, style: FontStyle.italic)
                            : docStyle(size: 16.5),
                      ),
                      for (final f in flags)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                f.kind == 'sex' || f.kind == 'missing'
                                    ? Icons.error_outline
                                    : Icons.flag_outlined,
                                size: 15,
                                color: f.kind == 'sex' || f.kind == 'missing'
                                    ? kRed
                                    : const Color(0xFFB45309),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(f.note,
                                    style: uiStyle(
                                        size: 12.5,
                                        weight: FontWeight.w500,
                                        color: f.kind == 'sex' || f.kind == 'missing'
                                            ? kRed
                                            : const Color(0xFF92400E))),
                              ),
                            ],
                          ),
                        ),
                      if (item.cites.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: _citeChips(item, validIds),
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

  Widget _editRow(Section s, Item item, Set<int> validIds) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  key: ObjectKey(item),
                  initialValue: item.text,
                  maxLines: null,
                  style: docStyle(size: 16),
                  onChanged: (v) => item.text = v,
                ),
                if (item.cites.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  _citeChips(item, validIds),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: 'Delete bullet',
            onPressed: () => setState(() => s.items.remove(item)),
            icon: const Icon(Icons.delete_outline, color: kMuted),
          ),
        ],
      ),
    );
  }

  Widget _citeChips(Item item, Set<int> validIds) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: item.cites.map((n) {
        final ok = validIds.contains(n);
        final selected = identical(_selItem, item) && _viewSource == n;
        final fg = !ok ? kRed : (selected ? Colors.white : kPrimary);
        final chip = Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(
            color: !ok ? kRedBg : (selected ? kPrimary : kBlueBg),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            ok ? 'Source $n' : 'Source $n is missing',
            style: uiStyle(size: 12, weight: FontWeight.w600, color: fg),
          ),
        );
        if (!ok) return chip;
        return Tooltip(
          message: _preview(n),
          waitDuration: const Duration(milliseconds: 400),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => _pick(item, cite: n),
            child: chip,
          ),
        );
      }).toList(),
    );
  }

  // ------------------------------------------------------------- evidence
  Widget _evidencePanel(Explanation e) {
    final item = _selItem;
    final byId = {for (final s in e.sources) s.id: s};
    final viewing = _viewSource != null ? byId[_viewSource] : null;
    return Container(
      width: 400,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(left: BorderSide(color: kBorder)),
      ),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('Evidence', style: uiStyle(size: 16, weight: FontWeight.w700)),
          const SizedBox(height: 6),
          if (item == null && viewing == null)
            Text(
              'Click a statement in the explanation to see the passage it comes from.',
              style: uiStyle(color: kMuted, height: 1.4),
            ),
          if (item != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: const BoxDecoration(
                color: kBg,
                border: Border(left: BorderSide(color: kPrimary, width: 3)),
              ),
              child: Text(item.text, style: docStyle(size: 14.5, style: FontStyle.italic)),
            ),
            if (item.cites.length > 1) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: item.cites.map((n) {
                  final sel = _viewSource == n;
                  return InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => setState(() => _viewSource = n),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: sel ? kPrimary : kBlueBg,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text('Source $n',
                          style: uiStyle(
                              size: 12.5,
                              weight: FontWeight.w600,
                              color: sel ? Colors.white : kPrimary)),
                    ),
                  );
                }).toList(),
              ),
            ],
            if (item.cites.isEmpty && !isNotice(item.text)) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: kRedBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('This statement has no citation. Check it by hand.',
                    style: uiStyle(size: 13, color: kRed)),
              ),
            ],
          ],
          if (viewing != null) ...[
            const SizedBox(height: 14),
            EvidenceCard(source: viewing, item: item),
          ],
          const SizedBox(height: 28),
          Text('All source passages (${e.sources.length})',
              style: uiStyle(size: 14, weight: FontWeight.w700)),
          const SizedBox(height: 10),
          for (final s in e.sources) _compactSource(s),
        ],
      ),
    );
  }

  Widget _compactSource(Source s) {
    final selected = _viewSource == s.id;
    final text = s.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => _viewSource = s.id),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: selected ? kBlueBg : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? kPrimary : kBorder),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(
                  color: selected ? kPrimary : kMuted,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text('${s.id}',
                    style: uiStyle(size: 11.5, weight: FontWeight.w700, color: Colors.white)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.source, style: uiStyle(size: 13, weight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: uiStyle(size: 12, color: kMuted, height: 1.35)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ----------------------------------------------------------- action bar
  Widget _actionBar() {
    Widget content;
    if (_locked) {
      content = Row(children: [
        const Icon(Icons.lock_outline, size: 18, color: kMuted),
        const SizedBox(width: 8),
        Expanded(
          child: Text('This case is closed and can no longer be edited.',
              style: uiStyle(color: kMuted)),
        ),
        if (_e!.status == 'approved')
          FilledButton.icon(
            onPressed: () => launchUrl(
              Uri.parse('${Api.base}/explanations/${_e!.id}/handout.pdf'),
              webOnlyWindowName: '_blank',
            ),
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
            label: const Text('Patient handout (PDF)'),
          ),
      ]);
    } else if (_editing) {
      content = Row(children: [
        Expanded(
          child: Text('Editing. Save or cancel before approving.',
              style: uiStyle(color: kMuted)),
        ),
        OutlinedButton(
            onPressed: _busy ? null : _cancelEdit, child: const Text('Cancel')),
        const SizedBox(width: 12),
        FilledButton(
            onPressed: _busy ? null : _save, child: const Text('Save changes')),
      ]);
    } else {
      content = Row(children: [
        OutlinedButton.icon(
          onPressed: _busy ? null : () => setState(() => _editing = true),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Edit text'),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Text(
            _allChecked
                ? 'All sections checked. You can approve now.'
                : 'Check each section against its sources to unlock approval ($_done of $_total).',
            style: uiStyle(size: 13.5, color: _allChecked ? kGreen : kMuted),
          ),
        ),
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _decide(reject: true),
          style: OutlinedButton.styleFrom(
            foregroundColor: kRed,
            side: const BorderSide(color: kRed),
          ),
          icon: const Icon(Icons.close, size: 18),
          label: const Text('Reject'),
        ),
        const SizedBox(width: 12),
        FilledButton.icon(
          onPressed: (_busy || !_allChecked) ? null : () => _decide(reject: false),
          style: FilledButton.styleFrom(backgroundColor: kGreen),
          icon: const Icon(Icons.check, size: 18),
          label: const Text('Approve'),
        ),
      ]);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: kBorder)),
      ),
      child: content,
    );
  }
}

class _CheckPill extends StatelessWidget {
  final bool checked;
  final bool enabled;
  final VoidCallback onTap;
  const _CheckPill({required this.checked, required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: enabled ? onTap : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: checked ? kGreenBg : Colors.white,
          border: Border.all(color: checked ? kGreen : kBorder),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              checked ? Icons.check_circle : Icons.radio_button_unchecked,
              size: 16,
              color: checked ? kGreen : kMuted,
            ),
            const SizedBox(width: 6),
            Text(
              checked ? 'Checked' : 'Mark as checked',
              style: uiStyle(
                size: 12.5,
                weight: FontWeight.w600,
                color: checked ? kGreen : kMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks the clinician for their name (and a reason when rejecting).
class _ReviewDialog extends StatefulWidget {
  final bool reject;
  final String initialName;
  const _ReviewDialog({required this.reject, required this.initialName});

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.initialName);
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    final note = _note.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Please enter your name.');
      return;
    }
    if (widget.reject && note.isEmpty) {
      setState(() => _error = 'Please explain why you are rejecting this draft.');
      return;
    }
    Navigator.pop(context, {'name': name, 'note': note});
  }

  @override
  Widget build(BuildContext context) {
    final reject = widget.reject;
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius)),
      title: Text(reject ? 'Reject this explanation' : 'Approve this explanation',
          style: uiStyle(size: 20, weight: FontWeight.w700)),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              reject
                  ? 'The draft will be closed and your reason recorded.'
                  : 'By approving, you confirm that you checked each statement against its cited source.',
              style: uiStyle(size: 13.5, color: kMuted, height: 1.4),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Your name (for example Dr. Lee)'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: reject ? 'Reason (required)' : 'Note (optional)',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: uiStyle(color: kRed)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _submit,
          style: FilledButton.styleFrom(backgroundColor: reject ? kRed : kGreen),
          child: Text(reject ? 'Reject' : 'Approve'),
        ),
      ],
    );
  }
}
