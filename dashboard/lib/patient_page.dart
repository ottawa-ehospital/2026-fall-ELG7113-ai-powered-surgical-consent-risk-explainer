import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'models.dart';
import 'theme.dart';

/// The patient-facing page: pick a procedure, say a little about yourself, read a cited explanation.
/// Open it with  http://localhost:<port>/?view=patient
class PatientPage extends StatefulWidget {
  const PatientPage({super.key});

  @override
  State<PatientPage> createState() => _PatientPageState();
}

class _PatientPageState extends State<PatientPage> {
  List<ProcedureInfo> _procedures = [];
  String? _procedure;
  final _age = TextEditingController();
  final _other = TextEditingController();
  String _sex = 'person';
  final Set<String> _conditions = {};
  bool _loadingProcs = true;
  bool _working = false;
  String? _error;
  PatientView? _view;
  Timer? _poll;
  final Map<String, GlobalKey> _secKeys = {};

  // label shown to the patient -> wording that the backend's profile check recognises
  static const _conditionChoices = {
    'Type 2 diabetes': 'type 2 diabetes',
    'High blood pressure': 'high blood pressure',
    'Heart disease': 'heart disease',
    'Overweight or obesity': 'obesity',
    'Asthma or other lung disease': 'lung disease',
    'I smoke': 'who smokes',
    'I take blood thinners': 'taking blood thinners',
    'Earlier abdominal surgery': 'previous abdominal surgery',
  };

  @override
  void initState() {
    super.initState();
    _loadProcedures();
    // While a clinician is still checking, look for their decision every 10 seconds.
    _poll = Timer.periodic(const Duration(seconds: 10), (_) async {
      final v = _view;
      if (!mounted || v == null) return;
      if (v.state != 'waiting' && v.state != 'partly_held') return;
      try {
        final fresh = await Api.patientGet(v.token);
        if (mounted && _view != null) setState(() => _view = fresh);
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _age.dispose();
    _other.dispose();
    super.dispose();
  }

  Future<void> _loadProcedures() async {
    try {
      final p = await Api.proceduresFull();
      if (!mounted) return;
      setState(() {
        _procedures = p;
        if (p.isNotEmpty) _procedure = p.first.id;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            "We can't reach the service right now. Please try again in a moment.");
      }
    } finally {
      if (mounted) setState(() => _loadingProcs = false);
    }
  }

  /// Turns the form into the short sentence the AI works from.
  String _profileText() {
    final age = int.tryParse(_age.text.trim());
    final who = _sex == 'man' ? 'man' : _sex == 'woman' ? 'woman' : 'person';
    final parts = <String>[age != null ? '$age-year-old $who' : who];
    final smoker = _conditions.contains('I smoke');
    final others = _conditions
        .where((c) => c != 'I smoke')
        .map((c) => _conditionChoices[c]!)
        .toList();
    if (smoker) parts.add('who smokes');
    if (others.isNotEmpty) parts.add('with ${others.join(', ')}');
    final extra = _other.text.trim();
    if (extra.isNotEmpty) parts.add(extra);
    return parts.join(' ');
  }

  Future<void> _submit() async {
    if (_procedure == null) return;
    final profile = _profileText();
    if (profile.length > 300) {
      setState(() => _error = 'That is a little long. Please shorten the extra details.');
      return;
    }
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final v = await Api.patientExplain(_procedure!, profile);
      if (mounted) setState(() => _view = v);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'This took too long or the service is unavailable. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _startOver() => setState(() {
        _view = null;
        _error = null;
        _secKeys.clear();
      });

  // ================================================================ build
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: Column(
        children: [
          _topBar(),
          Expanded(
            child: LayoutBuilder(builder: (context, c) {
              final wide = c.maxWidth >= 980;
              return _view == null ? _formView(wide) : _resultView(_view!, wide);
            }),
          ),
        ],
      ),
    );
  }

  /// True when a clinician opened this page from the dashboard (patients never see the link).
  bool get _fromClinic => Uri.base.queryParameters['from'] == 'clinic';

  void _backToClinic() =>
      launchUrl(Uri.parse('${Uri.base.origin}/'), webOnlyWindowName: '_self');

  Widget _topBar() => Container(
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
                  if (_fromClinic) ...[
                    AppButton(
                      label: 'Clinician view',
                      icon: Icons.arrow_back_rounded,
                      kind: AppButtonKind.secondary,
                      compact: true,
                      onPressed: _backToClinic,
                    ),
                    const SizedBox(width: 16),
                  ],
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                        color: kPrimary, borderRadius: BorderRadius.circular(11)),
                    child: const Icon(Icons.health_and_safety, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Understand your surgery',
                          style: uiStyle(size: 16, weight: FontWeight.w700, height: 1.2)),
                      Text('Plain-language explanations, checked against their sources',
                          style: uiStyle(size: 12.5, color: kMuted, height: 1.2)),
                    ],
                  ),
                  const Spacer(),
                  if (_view != null)
                    AppButton(
                      label: 'New explanation',
                      icon: Icons.add,
                      kind: AppButtonKind.secondary,
                      compact: true,
                      onPressed: _startOver,
                    ),
                ],
              ),
            ),
          ),
        ),
      );

  // ============================================================ form view
  Widget _formView(bool wide) {
    if (_loadingProcs) return const Center(child: CircularProgressIndicator());
    final intro = _intro();
    final card = _formCard();
    return SingleChildScrollView(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Padding(
            padding: EdgeInsets.fromLTRB(wide ? 32 : 20, wide ? 56 : 28, wide ? 32 : 20, 56),
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: intro),
                      const SizedBox(width: 56),
                      Expanded(flex: 6, child: card),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [intro, const SizedBox(height: 28), card],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _intro() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Know what to expect before you talk to your surgeon.',
              style: docStyle(size: 40, weight: FontWeight.w600, height: 1.12)),
          const SizedBox(height: 18),
          Text(
            'Choose your surgery and tell us a little about yourself. You get a short explanation in plain words, with the source behind every statement.',
            style: uiStyle(size: 16.5, color: kInkSoft, height: 1.55),
          ),
          const SizedBox(height: 36),
          Text('How every explanation is made',
              style: uiStyle(size: 15, weight: FontWeight.w700)),
          const SizedBox(height: 14),
          const _TrailStep(
              state: TrailState.done,
              title: 'Written from trusted sources',
              sub: 'Only public patient-education pages are used. Nothing is made up.'),
          const _TrailStep(
              state: TrailState.done,
              title: 'Checked by a second AI',
              sub: 'Each statement is compared with the passage it cites.'),
          const _TrailStep(
              state: TrailState.todo,
              title: 'Doubtful statements go to a clinician',
              sub: 'They are held back until a clinician has looked at them.',
              last: true),
        ],
      );

  Widget _formCard() => Container(
        padding: const EdgeInsets.all(28),
        decoration: surfaceBox(radius: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Tell us about you',
                style: docStyle(size: 24, weight: FontWeight.w600, height: 1.2)),
            const SizedBox(height: 4),
            Text('Used only to point out risks that fit your situation. We do not ask for your name.',
                style: uiStyle(size: 13.5, color: kMuted, height: 1.4)),
            const SizedBox(height: 24),
            _label('Which surgery?'),
            LayoutBuilder(
              builder: (context, c) => DropdownMenu<String>(
                width: c.maxWidth,
                menuHeight: 320,
                initialSelection: _procedure,
                enableFilter: true,
                requestFocusOnTap: true,
                enabled: !_working,
                hintText: 'Search or choose a surgery',
                leadingIcon: const Icon(Icons.search, size: 20),
                textStyle: uiStyle(size: 15),
                onSelected: (v) {
                  if (v != null) setState(() => _procedure = v);
                },
                dropdownMenuEntries: [
                  for (final p in _procedures)
                    DropdownMenuEntry<String>(value: p.id, label: p.name),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 24,
              runSpacing: 18,
              children: [
                SizedBox(
                  width: 120,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _label('Age'),
                      TextField(
                        controller: _age,
                        keyboardType: TextInputType.number,
                        enabled: !_working,
                        style: uiStyle(size: 15),
                        decoration: const InputDecoration(hintText: 'e.g. 55'),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label('Sex'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final o in const {
                          'man': 'Male',
                          'woman': 'Female',
                          'person': 'Prefer not to say',
                        }.entries)
                          _Pill(
                            label: o.value,
                            selected: _sex == o.key,
                            onTap: _working ? null : () => setState(() => _sex = o.key),
                          ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 22),
            _label('Does any of this apply to you? (optional)'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in _conditionChoices.keys)
                  _Pill(
                    label: c,
                    selected: _conditions.contains(c),
                    onTap: _working
                        ? null
                        : () => setState(() {
                              _conditions.contains(c)
                                  ? _conditions.remove(c)
                                  : _conditions.add(c);
                            }),
                  ),
              ],
            ),
            const SizedBox(height: 22),
            _label('Anything else we should know? (optional)'),
            TextField(
              controller: _other,
              maxLength: 100,
              enabled: !_working,
              style: uiStyle(size: 15),
              decoration: const InputDecoration(
                  hintText: 'Short, in your own words', counterText: ''),
            ),
            const SizedBox(height: 22),
            if (_error != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: kRedBg,
                  borderRadius: BorderRadius.circular(kRadius),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.error_outline, size: 18, color: kRed),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_error!, style: uiStyle(size: 14, color: kRed, height: 1.4))),
                  ],
                ),
              ),
            Row(
              children: [
                AppButton(
                  label: _working ? 'Writing and checking' : 'Explain my surgery',
                  arrow: true,
                  busy: _working,
                  onPressed: _procedure == null ? null : _submit,
                ),
              ],
            ),
            if (_working)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text(
                  'This takes about 30 seconds. We write the explanation, then a second AI checks every statement against its source.',
                  style: uiStyle(size: 13.5, color: kMuted, height: 1.45),
                ),
              ),
            const SizedBox(height: 22),
            const Divider(color: kBorder, height: 1),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline, size: 16, color: kMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'General education, not medical advice. In an emergency, call your local emergency number.',
                    style: uiStyle(size: 12.5, color: kMuted, height: 1.45),
                  ),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text, style: uiStyle(size: 13.5, weight: FontWeight.w600, color: kInkSoft)),
      );

  // ========================================================== result view
  Widget _resultView(PatientView v, bool wide) {
    final doc = _document(v, wide);
    if (!wide) {
      return SingleChildScrollView(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 48),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _trailCard(v),
                  const SizedBox(height: 20),
                  doc,
                ],
              ),
            ),
          ),
        ),
      );
    }
    // Wide: a left rail and the document scroll on their own, so the rail stays in view.
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 300,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 32, 12, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _trailCard(v),
                    const SizedBox(height: 20),
                    _navCard(v),
                    const SizedBox(height: 20),
                    ..._actions(v, stacked: true),
                  ],
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 32, 32, 56),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 780), child: doc),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The review trail: where this explanation is in the checking process.
  Widget _trailCard(PatientView v) {
    final held = v.sections.fold<int>(0, (a, s) => a + s.held);
    final checkedByAi = v.state != 'waiting' && v.state != 'withdrawn';
    TrailState third;
    String thirdTitle, thirdSub;
    switch (v.state) {
      case 'clinician_approved':
        third = TrailState.done;
        thirdTitle = 'Approved by a clinician';
        thirdSub = 'A clinician checked this explanation.';
        break;
      case 'ai_checked':
        third = TrailState.todo;
        thirdTitle = 'Clinician review';
        thirdSub = 'Not read by a clinician yet. Go over it with your surgeon.';
        break;
      case 'withdrawn':
        third = TrailState.blocked;
        thirdTitle = 'Withdrawn by a clinician';
        thirdSub = 'Please talk to your care team.';
        break;
      default:
        third = TrailState.current;
        thirdTitle = 'Clinician review in progress';
        thirdSub = held > 0
            ? '$held statement${held == 1 ? '' : 's'} waiting for a clinician.'
            : 'A clinician needs to check this first.';
    }
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: surfaceBox(radius: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('How this was checked', style: uiStyle(size: 15, weight: FontWeight.w700)),
          const SizedBox(height: 14),
          _TrailStep(
            state: TrailState.done,
            title: 'Written from sources',
            sub: v.sources.isEmpty
                ? 'Public patient-education pages.'
                : '${v.sources.length} source passage${v.sources.length == 1 ? '' : 's'} used.',
          ),
          _TrailStep(
            state: checkedByAi ? TrailState.done : TrailState.todo,
            title: checkedByAi ? 'Checked by AI' : 'AI check incomplete',
            sub: checkedByAi
                ? 'Each statement compared with its source.'
                : 'Some statements could not be confirmed.',
          ),
          _TrailStep(state: third, title: thirdTitle, sub: thirdSub, last: true),
          if (v.sourceReviewState == 'current') ...[
            const SizedBox(height: 14),
            const Divider(color: kBorder, height: 1),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.verified_outlined, size: 16, color: kGreen),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Source material signed off by ${v.sourceReviewer}.',
                      style: uiStyle(size: 12.5, color: kMuted, height: 1.4)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _navCard(PatientView v) {
    if (v.sections.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
      decoration: surfaceBox(radius: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 12, bottom: 6),
            child: Text('In this explanation', style: uiStyle(size: 15, weight: FontWeight.w700)),
          ),
          for (final s in v.sections)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                final ctx = _secKeys[s.title]?.currentContext;
                if (ctx != null) {
                  Scrollable.ensureVisible(ctx,
                      duration: const Duration(milliseconds: 300), alignment: 0.02);
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(
                  children: [
                    Icon(sectionStyle(s.title).icon, size: 18, color: sectionStyle(s.title).color),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(s.title, style: uiStyle(size: 14, color: kInkSoft, height: 1.3)),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _actions(PatientView v, {required bool stacked}) {
    final children = <Widget>[
      if (v.canDownload)
        AppButton(
          label: 'Download as PDF',
          icon: Icons.picture_as_pdf_outlined,
          onPressed: () => launchUrl(Uri.parse(Api.patientHandoutUrl(v.token))),
        ),
      AppButton(
        label: 'Start over',
        icon: Icons.refresh,
        kind: AppButtonKind.secondary,
        onPressed: _startOver,
      ),
    ];
    if (!stacked) return children;
    return [
      for (final c in children) Padding(padding: const EdgeInsets.only(bottom: 10), child: c),
    ];
  }

  Widget _document(PatientView v, bool wide) {
    Color accent, tint;
    IconData icon;
    switch (v.state) {
      case 'clinician_approved':
        accent = kGreen;
        tint = kGreenBg;
        icon = Icons.verified_outlined;
        break;
      case 'ai_checked':
        accent = kTeal;
        tint = kTealBg;
        icon = Icons.fact_check_outlined;
        break;
      case 'withdrawn':
        accent = kRed;
        tint = kRedBg;
        icon = Icons.block;
        break;
      default:
        accent = const Color(0xFF92400E);
        tint = kAmberBg;
        icon = Icons.hourglass_top;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(v.procedureName, style: docStyle(size: 38, weight: FontWeight.w600, height: 1.12)),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _MetaChip(icon: Icons.person_outline, text: v.profile),
            if (v.label != null)
              _MetaChip(icon: icon, text: v.label!, fg: accent, bg: tint),
          ],
        ),
        const SizedBox(height: 20),
        ClipRRect(
          borderRadius: BorderRadius.circular(kRadius),
          child: Container(
            width: double.infinity,
            color: tint,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(width: 4, color: accent),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 18, 16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(icon, size: 20, color: accent),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(v.message,
                                style: uiStyle(
                                    size: 14.5,
                                    color: accent,
                                    weight: FontWeight.w500,
                                    height: 1.5)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 22),
        if (v.sections.isNotEmpty)
          Container(
            decoration: surfaceBox(radius: 18),
            child: Column(
              children: [
                for (var i = 0; i < v.sections.length; i++) ...[
                  _section(v, v.sections[i]),
                  if (i != v.sections.length - 1)
                    const Divider(color: kBorder, height: 1, indent: 28, endIndent: 28),
                ],
              ],
            ),
          ),
        if (v.sources.isNotEmpty) ...[
          const SizedBox(height: 22),
          _sourcesBox(v),
        ],
        if (!wide) ...[
          const SizedBox(height: 22),
          Wrap(spacing: 10, runSpacing: 10, children: _actions(v, stacked: false)),
        ],
        const SizedBox(height: 22),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.info_outline, size: 16, color: kMuted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(v.notice, style: uiStyle(size: 12.5, color: kMuted, height: 1.5)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _section(PatientView v, PatientSection s) {
    final st = sectionStyle(s.title);
    final numbered = s.title.toLowerCase().startsWith('questions');
    final warning = s.title.toLowerCase().contains('warning');
    final key = _secKeys.putIfAbsent(s.title, () => GlobalKey());

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (s.items.isEmpty && s.held > 0)
          Text(
            'A clinician is checking this section before it can be shown. Please ask your surgeon about it.',
            style: docStyle(size: 16.5, color: kMuted, style: FontStyle.italic),
          ),
        for (var i = 0; i < s.items.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == s.items.length - 1 ? 0 : 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 30,
                  child: numbered
                      ? Container(
                          margin: const EdgeInsets.only(top: 3),
                          width: 22,
                          height: 22,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: st.bg, shape: BoxShape.circle),
                          child: Text('${i + 1}',
                              style: uiStyle(size: 12, weight: FontWeight.w700, color: st.color)),
                        )
                      : Container(
                          margin: const EdgeInsets.only(top: 11, left: 8),
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(color: st.color, shape: BoxShape.circle),
                        ),
                ),
                Expanded(child: _itemText(v, s.items[i])),
              ],
            ),
          ),
        if (s.items.isNotEmpty && s.held > 0)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Row(
              children: [
                const Icon(Icons.hourglass_top, size: 15, color: kAmber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${s.held} more statement${s.held == 1 ? ' is' : 's are'} waiting for a clinician.',
                    style: uiStyle(size: 13, color: kAmber, weight: FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
      ],
    );

    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(28, 26, 28, 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: st.bg, borderRadius: BorderRadius.circular(12)),
                child: Icon(st.icon, size: 22, color: st.color),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.title, style: docStyle(size: 21, weight: FontWeight.w600, height: 1.2)),
                    const SizedBox(height: 2),
                    Text(sectionSubtitle(s.title),
                        style: uiStyle(size: 13.5, color: kMuted, height: 1.3)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (warning)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(kRadius),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: body,
            )
          else
            body,
        ],
      ),
    );
  }

  /// The statement with its source numbers sitting right after the last word.
  Widget _itemText(PatientView v, Item item) {
    return Text.rich(
      TextSpan(
        style: docStyle(size: 17, height: 1.55),
        children: [
          TextSpan(text: item.text),
          for (final c in item.cites)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(left: 5),
                child: _CiteChip(number: c, onTap: () => _showSource(v, c)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _sourcesBox(PatientView v) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(28, 22, 28, 12),
        decoration: surfaceBox(radius: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Sources', style: docStyle(size: 21, weight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text('Tap a source to read the exact text a statement came from.',
                style: uiStyle(size: 13.5, color: kMuted)),
            const SizedBox(height: 12),
            for (final g in _groupSources(v))
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _showSource(v, g.value.first),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final id in g.value)
                            _CiteChip(number: id, onTap: () => _showSource(v, id)),
                        ],
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(g.key,
                            style: uiStyle(size: 14, color: kInkSoft, height: 1.4)),
                      ),
                      const Icon(Icons.chevron_right, size: 18, color: kMuted),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );

  /// One row per source page, with every passage number taken from it.
  List<MapEntry<String, List<int>>> _groupSources(PatientView v) {
    final m = <String, List<int>>{};
    for (final s in v.sources) {
      m.putIfAbsent(s.source, () => []).add(s.id);
    }
    return m.entries.toList();
  }

  void _showSource(PatientView v, int id) {
    final matches = v.sources.where((s) => s.id == id);
    if (matches.isEmpty) return;
    final s = matches.first;
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620, maxHeight: 560),
          child: Padding(
            padding: const EdgeInsets.all(26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _CiteChip(number: s.id, onTap: () {}),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('Source passage',
                          style: docStyle(size: 21, weight: FontWeight.w600)),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(s.source, style: uiStyle(size: 13, color: kMuted, height: 1.4)),
                const SizedBox(height: 16),
                Flexible(
                  child: SingleChildScrollView(
                    child: Text(s.text, style: docStyle(size: 16, height: 1.6)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ================================================================ pieces
enum TrailState { done, current, todo, blocked }

/// One step of the review trail, with a connector line down to the next step.
class _TrailStep extends StatelessWidget {
  final TrailState state;
  final String title;
  final String sub;
  final bool last;
  const _TrailStep({required this.state, required this.title, required this.sub, this.last = false});

  @override
  Widget build(BuildContext context) {
    Color fg, bg;
    IconData icon;
    switch (state) {
      case TrailState.done:
        fg = kGreen;
        bg = kGreenBg;
        icon = Icons.check;
        break;
      case TrailState.current:
        fg = const Color(0xFF92400E);
        bg = kAmberBg;
        icon = Icons.more_horiz;
        break;
      case TrailState.blocked:
        fg = kRed;
        bg = kRedBg;
        icon = Icons.close;
        break;
      case TrailState.todo:
        fg = kMuted;
        bg = const Color(0xFFF1F5F9);
        icon = Icons.circle_outlined;
        break;
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 26,
            child: Column(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                  child: Icon(icon, size: 15, color: fg),
                ),
                if (!last)
                  Expanded(
                    child: Container(width: 2, margin: const EdgeInsets.symmetric(vertical: 4), color: kBorder),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: last ? 0 : 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: uiStyle(size: 14.5, weight: FontWeight.w600, height: 1.3)),
                  const SizedBox(height: 2),
                  Text(sub, style: uiStyle(size: 13, color: kMuted, height: 1.4)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Selectable pill used for sex and for health conditions.
class _Pill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  const _Pill({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      decoration: BoxDecoration(
        color: selected ? kBlueBg : Colors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: selected ? kPrimary : kLine, width: selected ? 1.5 : 1),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  const Icon(Icons.check, size: 16, color: kPrimary),
                  const SizedBox(width: 6),
                ],
                Text(label,
                    style: uiStyle(
                        size: 14,
                        weight: FontWeight.w600,
                        color: selected ? kPrimary : kInkSoft)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color fg;
  final Color bg;
  const _MetaChip({
    required this.icon,
    required this.text,
    this.fg = kInkSoft,
    this.bg = const Color(0xFFEEF2F7),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 7),
          Flexible(
            child: Text(text, style: uiStyle(size: 13.5, weight: FontWeight.w600, color: fg)),
          ),
        ],
      ),
    );
  }
}

/// The small numbered tag after a statement. Tap it to read the source passage.
class _CiteChip extends StatelessWidget {
  final int number;
  final VoidCallback onTap;
  const _CiteChip({required this.number, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Read source $number',
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: kBlueBg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: const Color(0xFFC7D7FE)),
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text('$number',
                style: uiStyle(size: 12, weight: FontWeight.w700, color: kPrimary, height: 1.1)),
          ),
        ),
      ),
    );
  }
}
