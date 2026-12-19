/// One bullet of the explanation plus the source numbers it cites.
class Item {
  String text;
  List<int> cites;
  Item({required this.text, required this.cites});

  factory Item.fromJson(Map<String, dynamic> j) => Item(
        text: j['text'] as String,
        cites: ((j['cites'] ?? []) as List).map((e) => e as int).toList(),
      );

  Map<String, dynamic> toJson() => {'text': text, 'cites': cites};
}

class Section {
  String title;
  List<Item> items;
  Section({required this.title, required this.items});

  factory Section.fromJson(Map<String, dynamic> j) => Section(
        title: j['title'] as String,
        items: ((j['items'] ?? []) as List)
            .map((e) => Item.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() =>
      {'title': title, 'items': items.map((i) => i.toJson()).toList()};
}

class Source {
  final int id;
  final String source;
  final String text;
  Source({required this.id, required this.source, required this.text});

  factory Source.fromJson(Map<String, dynamic> j) => Source(
        id: j['id'] as int,
        source: j['source'] as String,
        text: j['text'] as String,
      );
}

/// A check result from the backend: this statement deserves a closer look.
class Flag {
  final String section;
  final int index;
  final String kind; // weak | nocite | missing | sex | verifier | section | unverified
  final String note;
  Flag({required this.section, required this.index, required this.kind, required this.note});

  factory Flag.fromJson(Map<String, dynamic> j) => Flag(
        section: j['section'] as String,
        index: j['index'] as int,
        kind: j['kind'] as String,
        note: j['note'] as String,
      );
}

class Explanation {
  final int id;
  final String procedure;
  final String procedureName;
  final String profile;
  final String status; // draft | edited | approved | rejected
  final String? model;
  final String? reviewer;
  final String? reviewerNote;
  final String createdAt;
  final String? reviewedAt;
  final String? profileCheck;
  final String disclaimer;
  final List<Section> sections;
  final List<Source> sources;
  final double? readingGrade;
  final List<Flag> flags;
  final String source; // clinician | patient
  final bool needsReview;
  final int heldCount;
  final bool spotCheck;

  Explanation({
    required this.id,
    required this.procedure,
    required this.procedureName,
    required this.profile,
    required this.status,
    required this.createdAt,
    this.model,
    this.reviewer,
    this.reviewerNote,
    this.reviewedAt,
    this.profileCheck,
    this.disclaimer = 'DRAFT ONLY - must be reviewed and approved by a clinician.',
    this.sections = const [],
    this.sources = const [],
    this.readingGrade,
    this.flags = const [],
    this.source = 'clinician',
    this.needsReview = true,
    this.heldCount = 0,
    this.spotCheck = false,
  });

  factory Explanation.fromJson(Map<String, dynamic> j) => Explanation(
        id: j['id'] as int,
        procedure: j['procedure'] as String,
        procedureName: j['procedure_name'] as String,
        profile: j['profile'] as String,
        status: j['status'] as String,
        createdAt: j['created_at'] as String,
        model: j['model'] as String?,
        reviewer: j['reviewer'] as String?,
        reviewerNote: j['reviewer_note'] as String?,
        reviewedAt: j['reviewed_at'] as String?,
        profileCheck: j['profile_check'] as String?,
        disclaimer: (j['disclaimer'] as String?) ??
            'DRAFT ONLY - must be reviewed and approved by a clinician.',
        sections: ((j['sections'] ?? []) as List)
            .map((e) => Section.fromJson(e as Map<String, dynamic>))
            .toList(),
        sources: ((j['sources'] ?? []) as List)
            .map((e) => Source.fromJson(e as Map<String, dynamic>))
            .toList(),
        readingGrade: (j['reading_grade'] as num?)?.toDouble(),
        flags: ((j['flags'] ?? []) as List)
            .map((e) => Flag.fromJson(e as Map<String, dynamic>))
            .toList(),
        source: (j['source'] as String?) ?? 'clinician',
        needsReview: (j['needs_review'] as bool?) ?? true,
        heldCount: (j['held_count'] as int?) ?? 0,
        spotCheck: (j['spot_check'] as bool?) ?? false,
      );
}


// ------------------------------------------------------------ procedures
class ProcedureInfo {
  final String id;
  final String name;
  final String signoffState; // none | stale | current
  final String? reviewer;
  final String? signedAt;
  ProcedureInfo({
    required this.id,
    required this.name,
    required this.signoffState,
    this.reviewer,
    this.signedAt,
  });

  factory ProcedureInfo.fromJson(Map<String, dynamic> j) {
    final so = (j['signoff'] ?? {}) as Map<String, dynamic>;
    return ProcedureInfo(
      id: j['id'] as String,
      name: j['name'] as String,
      signoffState: (so['state'] as String?) ?? 'none',
      reviewer: so['reviewer'] as String?,
      signedAt: so['signed_at'] as String?,
    );
  }
}

// --------------------------------------------------------- patient view
/// One section as the patient may see it. [held] = statements still waiting for a clinician.
class PatientSection {
  final String title;
  final List<Item> items;
  final int held;
  PatientSection({required this.title, required this.items, this.held = 0});

  factory PatientSection.fromJson(Map<String, dynamic> j) => PatientSection(
        title: j['title'] as String,
        items: ((j['items'] ?? []) as List)
            .map((e) => Item.fromJson(e as Map<String, dynamic>))
            .toList(),
        held: (j['held'] as int?) ?? 0,
      );
}

class PatientView {
  final String token;
  final String procedureName;
  final String profile;
  // clinician_approved | ai_checked | partly_held | waiting | withdrawn
  final String state;
  final String message;
  final String? label;
  final List<PatientSection> sections;
  final List<Source> sources;
  final String notice;
  final bool canDownload;
  final String sourceReviewState; // none | stale | current
  final String? sourceReviewer;

  PatientView({
    required this.token,
    required this.procedureName,
    required this.profile,
    required this.state,
    required this.message,
    required this.sections,
    required this.sources,
    required this.notice,
    required this.canDownload,
    required this.sourceReviewState,
    this.label,
    this.sourceReviewer,
  });

  factory PatientView.fromJson(Map<String, dynamic> j) {
    final so = (j['source_review'] ?? {}) as Map<String, dynamic>;
    return PatientView(
      token: j['token'] as String,
      procedureName: j['procedure_name'] as String,
      profile: j['profile'] as String,
      state: j['state'] as String,
      message: j['message'] as String,
      label: j['label'] as String?,
      sections: ((j['sections'] ?? []) as List)
          .map((e) => PatientSection.fromJson(e as Map<String, dynamic>))
          .toList(),
      sources: ((j['sources'] ?? []) as List)
          .map((e) => Source.fromJson(e as Map<String, dynamic>))
          .toList(),
      notice: j['notice'] as String,
      canDownload: (j['can_download'] as bool?) ?? false,
      sourceReviewState: (so['state'] as String?) ?? 'none',
      sourceReviewer: so['reviewer'] as String?,
    );
  }
}
