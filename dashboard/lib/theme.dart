import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

// Same palette as the eHospital app. Green, amber and red are used only for meaning.
const kPrimary = Color(0xFF1E4ED8);
const kInk = Color(0xFF0F172A);
const kText = kInk;
const kBg = Color(0xFFF5F7FB);
const kMuted = Color(0xFF64748B);
const kBorder = Color(0xFFE2E8F0);
const kBlueBg = Color(0xFFEAF0FF);
const kGreen = Color(0xFF15803D);
const kGreenBg = Color(0xFFDCFCE7);
const kAmber = Color(0xFFB45309);
const kAmberBg = Color(0xFFFEF3C7);
const kRed = Color(0xFFB91C1C);
const kRedBg = Color(0xFFFEE2E2);
const kHighlight = Color(0xFFFEF08A);
const kTeal = Color(0xFF0F766E);
const kTealBg = Color(0xFFCCFBF1);
const kLine = Color(0xFFCBD5E1);
const kInkSoft = Color(0xFF334155);
const double kRadius = 12;

/// Interface text: IBM Plex Sans.
TextStyle uiStyle({
  double size = 14,
  FontWeight weight = FontWeight.w400,
  Color color = kInk,
  double? height,
}) =>
    GoogleFonts.getFont('IBM Plex Sans',
        fontSize: size, fontWeight: weight, color: color, height: height);

/// The consent text itself: Source Serif 4.
TextStyle docStyle({
  double size = 16,
  FontWeight weight = FontWeight.w400,
  Color color = kInk,
  double? height = 1.55,
  FontStyle style = FontStyle.normal,
}) =>
    GoogleFonts.getFont('Source Serif 4',
        fontSize: size,
        fontWeight: weight,
        color: color,
        height: height,
        fontStyle: style);

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: kPrimary)
        .copyWith(primary: kPrimary, surface: Colors.white),
  );
  return base.copyWith(
    scaffoldBackgroundColor: kBg,
    textTheme: base.textTheme.apply(
      fontFamily: GoogleFonts.getFont('IBM Plex Sans').fontFamily,
      bodyColor: kInk,
      displayColor: kInk,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kRadius),
        borderSide: const BorderSide(color: kBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kRadius),
        borderSide: const BorderSide(color: kBorder),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        elevation: 0,
        textStyle: uiStyle(size: 14.5, weight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius)),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: kInk,
        backgroundColor: Colors.white,
        side: const BorderSide(color: kLine),
        textStyle: uiStyle(size: 14.5, weight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius)),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      ),
    ),
  );
}

/// White surface with a hairline border.
BoxDecoration surfaceBox({Color color = Colors.white, Color border = kBorder, double radius = kRadius}) =>
    BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: border),
      boxShadow: const [
        BoxShadow(color: Color(0x0A0F172A), blurRadius: 14, offset: Offset(0, 3)),
      ],
    );

// ---------------------------------------------------------------- status
class StatusStyle {
  final String label;
  final Color fg;
  final Color bg;
  const StatusStyle(this.label, this.fg, this.bg);
}

StatusStyle statusStyle(String status) {
  switch (status) {
    case 'approved':
      return const StatusStyle('Approved', kGreen, kGreenBg);
    case 'rejected':
      return const StatusStyle('Rejected', kRed, kRedBg);
    case 'auto_released':
      return const StatusStyle('AI-checked', Color(0xFF0F766E), Color(0xFFCCFBF1));
    case 'edited':
      return const StatusStyle('Edited', Color(0xFF1D4ED8), Color(0xFFDBEAFE));
    default:
      return const StatusStyle('Awaiting review', kAmber, kAmberBg);
  }
}

class StatusChip extends StatelessWidget {
  final String status;
  const StatusChip(this.status, {super.key});

  @override
  Widget build(BuildContext context) {
    final s = statusStyle(status);
    return Container(
      padding: const EdgeInsets.fromLTRB(9, 4, 11, 4),
      decoration: BoxDecoration(color: s.bg, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: s.fg, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(s.label, style: uiStyle(size: 12.5, weight: FontWeight.w600, color: s.fg)),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------- sections
class SectionStyle {
  final IconData icon;
  final Color color;
  final Color bg;
  const SectionStyle(this.icon, this.color, this.bg);
}

SectionStyle sectionStyle(String title) {
  final t = title.toLowerCase();
  if (t.contains('warning')) {
    return const SectionStyle(Icons.notification_important_outlined, kRed, kRedBg);
  }
  if (t.contains('risk')) {
    return const SectionStyle(Icons.warning_amber_rounded, kAmber, kAmberBg);
  }
  if (t.contains('benefit')) {
    return const SectionStyle(Icons.thumb_up_alt_outlined, kGreen, kGreenBg);
  }
  if (t.contains('alternative')) {
    return const SectionStyle(Icons.swap_horiz, kPrimary, kBlueBg);
  }
  if (t.contains('patient')) {
    return const SectionStyle(Icons.person_outline, kPrimary, kBlueBg);
  }
  if (t.contains('question')) {
    return const SectionStyle(Icons.question_answer_outlined, kMuted, Color(0xFFF1F5F9));
  }
  if (t.contains('why')) {
    return const SectionStyle(Icons.help_outline, kPrimary, kBlueBg);
  }
  return const SectionStyle(Icons.medical_services_outlined, kPrimary, kBlueBg);
}

// ----------------------------------------------------------------- dates
/// "2026-10-26T22:50:48+00:00" -> "2026-10-26 18:50" (local time)
String fmtDate(String? iso) {
  if (iso == null) return '';
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return iso;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

/// "5 minutes ago", "3 hours ago", "2 days ago", else the date.
String relativeDate(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return fmtDate(iso);
  final diff = DateTime.now().difference(d);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  if (diff.inDays < 7) return '${diff.inDays} d ago';
  return fmtDate(iso).substring(0, 10);
}


/// One short line under a section title that says what the section is for.
String sectionSubtitle(String title) {
  final t = title.toLowerCase();
  if (t.contains('warning')) return 'When to call your surgeon';
  if (t.contains('risk')) return 'What could go wrong';
  if (t.contains('benefit')) return 'What it may improve';
  if (t.contains('alternative')) return 'Other options to ask about';
  if (t.contains('patient')) return 'Based on what you told us';
  if (t.contains('question')) return 'Bring these to your appointment';
  if (t.contains('why')) return 'The problem it treats';
  return 'The procedure in plain words';
}

// --------------------------------------------------------------- buttons
enum AppButtonKind { primary, secondary, quiet }

/// The one button style used across the app: calm, rounded, with a clear hover and focus state.
class AppButton extends StatefulWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final AppButtonKind kind;
  final bool arrow; // adds a small arrow after the label
  final bool busy;
  final bool compact;
  const AppButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.kind = AppButtonKind.primary,
    this.arrow = false,
    this.busy = false,
    this.compact = false,
  });

  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null && !widget.busy;
    Color bg, fg, border;
    List<BoxShadow> shadow = const [];
    switch (widget.kind) {
      case AppButtonKind.primary:
        bg = !enabled ? const Color(0xFFE2E8F0) : (_hover ? const Color(0xFF1A43BF) : kPrimary);
        fg = enabled ? Colors.white : const Color(0xFF94A3B8);
        border = bg;
        if (enabled) {
          shadow = [
            BoxShadow(
              color: Color(_hover ? 0x401E4ED8 : 0x1F1E4ED8),
              blurRadius: _hover ? 18 : 10,
              offset: const Offset(0, 5),
            ),
          ];
        }
        break;
      case AppButtonKind.secondary:
        bg = _hover && enabled ? const Color(0xFFF8FAFC) : Colors.white;
        fg = enabled ? kInk : const Color(0xFF94A3B8);
        border = _hover && enabled ? const Color(0xFF94A3B8) : kLine;
        break;
      case AppButtonKind.quiet:
        bg = _hover && enabled ? kBlueBg : Colors.transparent;
        fg = enabled ? kPrimary : const Color(0xFF94A3B8);
        border = Colors.transparent;
        break;
    }
    final size = widget.compact ? 13.5 : 14.5;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(kRadius),
          border: Border.all(color: border),
          boxShadow: shadow,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(kRadius),
            onTap: enabled ? widget.onPressed : null,
            onHover: (h) => setState(() => _hover = h),
            child: Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: widget.compact ? 14 : 20, vertical: widget.compact ? 10 : 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.busy)
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: fg),
                    )
                  else if (widget.icon != null)
                    Icon(widget.icon, size: 18, color: fg),
                  if (widget.busy || widget.icon != null) const SizedBox(width: 9),
                  Text(widget.label, style: uiStyle(size: size, weight: FontWeight.w600, color: fg)),
                  if (widget.arrow && !widget.busy) ...[
                    const SizedBox(width: 8),
                    Icon(Icons.arrow_forward_rounded, size: 18, color: fg),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
