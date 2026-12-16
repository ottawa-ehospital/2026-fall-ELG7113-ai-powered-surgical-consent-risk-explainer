import 'package:flutter/material.dart';

import 'models.dart';
import 'theme.dart';

const _stop = {
  'this', 'that', 'with', 'from', 'have', 'been', 'were', 'will', 'your', 'they',
  'them', 'their', 'there', 'which', 'would', 'could', 'should', 'about', 'after',
  'before', 'also', 'into', 'more', 'most', 'some', 'such', 'than', 'then', 'very',
  'when', 'where', 'while', 'what', 'only', 'other', 'does', 'done', 'make', 'made',
  'many', 'much', 'like', 'just',
};

Set<String> _stems(String text) {
  return RegExp(r'[a-z]+')
      .allMatches(text.toLowerCase())
      .map((m) => m.group(0)!)
      .where((w) => w.length >= 4 && !_stop.contains(w))
      .map((w) => w.length > 5 ? w.substring(0, 5) : w)
      .toSet();
}

/// True for statements that say "nothing to report" (they have no source on purpose).
bool isNotice(String text) => RegExp(
        r'not covered in the provided|no details in this patient|do not mention',
        caseSensitive: false)
    .hasMatch(text);

class PassageMatch {
  final List<String> sentences;
  final int best; // index of the closest sentence, or -1
  final double score; // share of the statement's words found in that sentence
  const PassageMatch(this.sentences, this.best, this.score);

  bool get good => best >= 0 && score >= 0.5;
}

/// Finds the sentence of [passage] that shares the most words with [statement].
PassageMatch bestMatch(String passage, String statement) {
  final clean = passage.replaceAll(RegExp(r'\s+'), ' ').trim();
  final sentences = clean.split(RegExp(r'(?<=[.!?])\s+|(?<=[›•])\s+'));
  // "age: ..." labels in the patient section are not part of the claim
  final claim = statement.replaceFirst(RegExp(r'^[A-Za-z0-9 ]{2,30}:\s+'), '');
  final words = _stems(claim);
  var best = -1;
  var score = 0.0;
  if (words.isNotEmpty) {
    for (var i = 0; i < sentences.length; i++) {
      final s = words.intersection(_stems(sentences[i])).length / words.length;
      if (s > score) {
        score = s;
        best = i;
      }
    }
  }
  return PassageMatch(sentences, best, score);
}

/// One source passage. If [item] is given, the closest sentence is highlighted.
class EvidenceCard extends StatelessWidget {
  final Source source;
  final Item? item;
  const EvidenceCard({super.key, required this.source, this.item});

  @override
  Widget build(BuildContext context) {
    final m = item == null ? null : bestMatch(source.text, item!.text);
    final good = m != null && m.good;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: surfaceBox(border: kPrimary),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: kPrimary,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text('${source.id}',
                    style: uiStyle(size: 12, weight: FontWeight.w700, color: Colors.white)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(source.source,
                    style: uiStyle(size: 13.5, weight: FontWeight.w600)),
              ),
            ],
          ),
          if (m != null) ...[
            const SizedBox(height: 14),
            if (good)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: kHighlight.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Closest sentence in this passage',
                        style: uiStyle(size: 12, color: kMuted)),
                    const SizedBox(height: 4),
                    Text(m.sentences[m.best], style: docStyle(size: 14.5)),
                  ],
                ),
              )
            else
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: kAmberBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_rounded, size: 18, color: kAmber),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'No sentence in this passage closely matches the statement. Read the passage to check it.',
                        style: uiStyle(size: 13, color: const Color(0xFF92400E), height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 14),
          Text('Full passage', style: uiStyle(size: 12, color: kMuted)),
          const SizedBox(height: 4),
          if (m == null)
            Text(source.text, style: docStyle(size: 14, height: 1.5))
          else
            RichText(
              text: TextSpan(
                style: docStyle(size: 14, height: 1.5),
                children: [
                  for (var i = 0; i < m.sentences.length; i++)
                    TextSpan(
                      text: '${m.sentences[i]} ',
                      style: (good && i == m.best)
                          ? TextStyle(backgroundColor: kHighlight.withValues(alpha: 0.6))
                          : null,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
