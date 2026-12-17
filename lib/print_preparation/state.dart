// What is set up on the Moodle instance for the print preparation (E44), read
// from the login page (the script) and the theme's stylesheet (the CSS), and
// the verdict against the version this moocp ships. Pure logic: the requests
// are made by the Moodle access (moodle_zugang.dart), which hands the text in.
//
// The lines this file reads are the ones snippets.dart writes (AB_VERSION,
// SCHULE, the two switches, --ab-version, --ab-logo). Moodle's minifier may
// remove spaces and quotes from the CSS, so the CSS reading is tolerant.

import 'dart:convert';

import 'format.dart';
import 'logo.dart' show MoodleLogo;
import 'snippets.dart';

/// What the script on the login page says. [versions] is empty when the
/// script is absent; a script without version line has version 0.
class ScriptFinding {
  const ScriptFinding({
    required this.present,
    this.versions = const [],
    this.schoolName,
    this.courseWithSection = true,
    this.askOrientation = true,
  });

  const ScriptFinding.absent()
    : present = false,
      versions = const [],
      schoolName = null,
      courseWithSection = true,
      askOrientation = true;

  final bool present;

  /// The distinct AB_VERSION values in the page; more than one means the
  /// snippet was pasted several times.
  final List<int> versions;
  final String? schoolName;
  final bool courseWithSection;
  final bool askOrientation;

  bool get multiple => versions.length > 1;
}

/// What the stylesheet says.
class CssFinding {
  const CssFinding({
    required this.present,
    this.version = 0,
    this.logoText,
    this.bodyFont,
    this.headFont,
  });
  const CssFinding.absent()
    : present = false,
      version = 0,
      logoText = null,
      bodyFont = null,
      headFont = null;

  final bool present;

  /// 0 when the stylesheet has the marker but no version line.
  final int version;

  /// The value of `--ab-logo` between `url(` and `)`, decoded.
  final String? logoText;

  /// The font chains of `--ab-font-body` and `--ab-font-head`, decoded; null
  /// if the stylesheet has no such line.
  final String? bodyFont;
  final String? headFont;

  /// The logo as the settings show it: a data URI becomes a [LogoFile], an
  /// https address a [LogoUrl]; null if there is none or it is neither.
  Logo? get logo {
    final text = logoText;
    if (text == null) return null;
    final data = RegExp(
      r'^data:([a-z]+/[a-z0-9.+-]+);base64,(.*)$',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(text);
    if (data != null) {
      try {
        return LogoFile(
          data.group(1)!.toLowerCase(),
          base64.decode(data.group(2)!.trim()),
        );
      } on FormatException {
        return null;
      }
    }
    final uri = Uri.tryParse(text);
    if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
      return LogoUrl(uri);
    }
    return null;
  }
}

bool _switch(String html, String name) {
  final m = jsSwitchLine(name).firstMatch(html);
  if (m == null) return true;
  final v = m.group(1)!;
  return v == 'true' || v == '!0';
}

/// Decodes the escapes of a JavaScript string content.
String _decodeJsString(String raw) {
  final out = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    final c = raw[i];
    if (c != r'\' || i + 1 >= raw.length) {
      out.write(c);
      continue;
    }
    final n = raw[++i];
    int? code;
    if (n == 'u' &&
        i + 4 < raw.length &&
        RegExp(r'^[0-9a-fA-F]{4}$').hasMatch(raw.substring(i + 1, i + 5))) {
      code = int.parse(raw.substring(i + 1, i + 5), radix: 16);
      i += 4;
    } else if (n == 'x' &&
        i + 2 < raw.length &&
        RegExp(r'^[0-9a-fA-F]{2}$').hasMatch(raw.substring(i + 1, i + 3))) {
      code = int.parse(raw.substring(i + 1, i + 3), radix: 16);
      i += 2;
    }
    if (code != null) {
      out.writeCharCode(code);
    } else {
      out.write(switch (n) {
        'n' => '\n',
        't' => '\t',
        'r' => '\r',
        'b' => '\b',
        'f' => '\f',
        '0' => '\u0000',
        _ => n,
      });
    }
  }
  return out.toString();
}

/// Reads the print preparation script out of the login page [html]. It is
/// there if the page mentions `ab-print-root`.
ScriptFinding scriptFindingIn(String html) {
  if (!html.contains('ab-print-root')) return const ScriptFinding.absent();
  final versions = <int>[];
  for (final m in jsVersionLine.allMatches(html)) {
    final v = int.parse(m.group(1)!);
    if (!versions.contains(v)) versions.add(v);
  }
  if (versions.isEmpty) versions.add(0);
  final school = jsSchoolLine.firstMatch(html);
  final rawName = school == null ? null : (school.group(1) ?? school.group(2));
  return ScriptFinding(
    present: true,
    versions: versions,
    schoolName: rawName == null ? null : _decodeJsString(rawName),
    courseWithSection: _switch(html, courseWithSectionVariable),
    askOrientation: _switch(html, askOrientationVariable),
  );
}

/// Decodes the escapes of a CSS string content (`\"`, `\\`, `\00XXXX`). A
/// hex escape takes one white space after it with it (CSS syntax); a code
/// point that is no character (0, a surrogate, above U+10FFFF) is U+FFFD.
String _decodeCssString(String raw) => raw.replaceAllMapped(
  RegExp(r'\\(?:([0-9a-fA-F]{1,6})(?:\r\n|[ \t\n\r\f])?|(.))', dotAll: true),
  (m) {
    final hex = m.group(1);
    if (hex == null) return m.group(2)!;
    final code = int.parse(hex, radix: 16);
    final valid = code != 0 && code <= 0x10FFFF && !(code >= 0xD800 && code <= 0xDFFF);
    return String.fromCharCode(valid ? code : 0xFFFD);
  },
);

/// The value of the custom property [name], decoded: up to `;` or `}`, so a
/// minifier's missing spaces and changed quotes do not matter.
String? _cssFont(String css, String name) {
  final m = cssFontLine(name).firstMatch(css);
  final value = m == null ? null : _decodeCssString(m.group(1)!).trim();
  return value == null || value.isEmpty ? null : value;
}

/// Reads the print preparation block out of the stylesheet [css]. It is there
/// if the CSS mentions `--ab-logo` or `ab-print-root`.
CssFinding cssFindingIn(String css) {
  if (!css.contains('--ab-logo') && !css.contains('ab-print-root')) {
    return const CssFinding.absent();
  }
  final version = cssVersionLine.firstMatch(css);
  final logo = cssLogoLine.firstMatch(css);
  final raw = logo == null
      ? null
      : (logo.group(1) ?? logo.group(2) ?? logo.group(3));
  return CssFinding(
    present: true,
    version: version == null ? 0 : int.parse(version.group(1)!),
    logoText: raw == null || raw.isEmpty ? null : _decodeCssString(raw),
    bodyFont: _cssFont(css, cssBodyFontProperty),
    headFont: _cssFont(css, cssHeadFontProperty),
  );
}

/// The outcome of reading the stylesheet.
sealed class CssCheck {
  const CssCheck();
}

/// The login page names no stylesheet path.
class CssMissingPath extends CssCheck {
  const CssMissingPath();
}

/// The stylesheet could not be read; [reason] is a short word for the log.
class CssUnreadable extends CssCheck {
  const CssUnreadable(this.reason);
  final String reason;
}

/// The stylesheet was read.
class CssRead extends CssCheck {
  const CssRead(this.finding);
  final CssFinding finding;
}

enum PrintPreparationStatus { current, outdated, incomplete, newer, notSetUp }

/// The verdict: what is found against what moocp expects.
class PrintPreparationState {
  const PrintPreparationState({
    required this.status,
    required this.expected,
    required this.script,
    required this.css,
    required this.cssChecked,
    this.cssNote,
    this.moodleLogo,
  });

  final PrintPreparationStatus status;
  final int expected;
  final ScriptFinding script;

  /// Null if the stylesheet was not read.
  final CssFinding? css;

  /// False if the stylesheet could not be checked; the verdict then rests on
  /// the script alone.
  final bool cssChecked;

  /// Why the stylesheet could not be checked.
  final String? cssNote;

  /// The logo of the Moodle site in original resolution, as the login page
  /// shows it; null if it shows none.
  final MoodleLogo? moodleLogo;

  /// The versions found, script first.
  List<int> get foundVersions => [
    ...script.versions,
    if (css != null && css!.present) css!.version,
  ];

  /// The one version to show in a sentence: the highest found, null if none.
  int? get shownVersion => foundVersions.isEmpty
      ? null
      : foundVersions.reduce((a, b) => a > b ? a : b);

  bool get needsAttention =>
      status != PrintPreparationStatus.current &&
      status != PrintPreparationStatus.notSetUp;
}

/// The verdict for [script] and [css] against the version [expected];
/// [moodleLogo] is carried along for the settings and decides nothing.
/// Order: anything newer than moocp knows wins; nothing found is "not set
/// up"; both equal to [expected] is current, both equal and older is
/// outdated; everything else (one part missing, different versions, pasted
/// twice) is incomplete. Without a readable stylesheet the script decides.
PrintPreparationState evaluate(
  ScriptFinding script,
  CssCheck css,
  int expected, {
  MoodleLogo? moodleLogo,
}) {
  final finding = css is CssRead ? css.finding : null;
  final note = switch (css) {
    CssRead() => null,
    CssMissingPath() => 'kein Stylesheet auf der Anmeldeseite gefunden',
    CssUnreadable(:final reason) => reason,
  };
  final checked = css is CssRead;
  final cssVersions = finding != null && finding.present
      ? [finding.version]
      : <int>[];
  final all = [...script.versions, ...cssVersions];

  PrintPreparationStatus status;
  if (all.any((v) => v > expected)) {
    status = PrintPreparationStatus.newer;
  } else if (!script.present && cssVersions.isEmpty) {
    status = PrintPreparationStatus.notSetUp;
  } else if (script.multiple) {
    status = PrintPreparationStatus.incomplete;
  } else if (!checked) {
    if (!script.present) {
      status = PrintPreparationStatus.notSetUp;
    } else {
      status = script.versions.single == expected
          ? PrintPreparationStatus.current
          : PrintPreparationStatus.outdated;
    }
  } else if (!script.present ||
      cssVersions.isEmpty ||
      script.versions.single != cssVersions.single) {
    status = PrintPreparationStatus.incomplete;
  } else {
    status = script.versions.single == expected
        ? PrintPreparationStatus.current
        : PrintPreparationStatus.outdated;
  }
  return PrintPreparationState(
    status: status,
    expected: expected,
    script: script,
    css: finding,
    cssChecked: checked,
    cssNote: note,
    moodleLogo: moodleLogo,
  );
}

const String _followUp =
    ' Bitte an die Moodle-Administration wenden; mehr in den moocp-Einstellungen unter '
    '„Druckaufbereitung“.';

/// The script's part of a sentence: "Skript Version 1", "Skript fehlt", …
String scriptPart(ScriptFinding s) {
  if (!s.present) return 'Skript fehlt';
  if (s.multiple) {
    return 'Skript mehrfach eingefügt (Versionen ${s.versions.join(', ')})';
  }
  return 'Skript Version ${s.versions.single}';
}

/// The stylesheet's part of a sentence.
String cssPart(PrintPreparationState state) {
  final css = state.css;
  if (css == null || !css.present) return 'Stylesheet fehlt';
  return 'Stylesheet Version ${css.version}';
}

/// The one line for the log (A4: one line per check, nothing from Moodle but
/// the version numbers).
String logLine(PrintPreparationState state) {
  final e = state.expected;
  final extra = state.cssNote == null
      ? ''
      : ' (Stylesheet nicht prüfbar: ${state.cssNote})';
  switch (state.status) {
    case PrintPreparationStatus.current:
      return 'Druckaufbereitung Version ${state.shownVersion} eingerichtet (erwartet: $e)$extra';
    case PrintPreparationStatus.outdated:
      return 'Druckaufbereitung veraltet: Version ${state.shownVersion} eingerichtet (erwartet: $e)$extra.$_followUp';
    case PrintPreparationStatus.incomplete:
      final parts = state.cssChecked
          ? '${scriptPart(state.script)}, ${cssPart(state)}'
          : scriptPart(state.script);
      return 'Druckaufbereitung unvollständig: $parts (erwartet: $e)$extra.$_followUp';
    case PrintPreparationStatus.newer:
      return 'Druckaufbereitung Version ${state.shownVersion} eingerichtet, neuer als diese moocp '
          '(erwartet: $e)$extra';
    case PrintPreparationStatus.notSetUp:
      return 'Druckaufbereitung nicht eingerichtet$extra.$_followUp';
  }
}

/// Identifies a verdict for the "seen" mark: the same state is shown once.
/// `<status>|v<found versions, sorted and distinct, joined by +, or ->|e<expected>`,
/// e.g. `outdated|v0|e1`, `notSetUp|v-|e1`. Whether the stylesheet could be
/// read does not matter: the notice is about what was found, and it must not
/// come back because a later check could read what an earlier one could not.
String noticeKey(PrintPreparationState state) {
  final versions = state.foundVersions.toSet().toList()..sort();
  final found = versions.isEmpty ? '-' : versions.join('+');
  return '${state.status.name}|v$found|e${state.expected}';
}
