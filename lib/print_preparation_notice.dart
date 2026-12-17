// The one-time notice after a login about the print preparation on the Moodle
// instance (E44): not set up (an informative tip), outdated, incomplete, or
// newer than this moocp knows. What to say is decided by [noticeContent]; when
// to show it, and that it is shown once per verdict, by
// [PrintPreparationNotices]. main.dart only wires both to the window.

import 'package:material_ui/material_ui.dart';

import 'einstellungen.dart';
import 'print_preparation/state.dart';
import 'update/update_dialoge.dart' show UpdateOccasion;

/// What the teacher chose in the notice.
enum NoticeChoice { settings, search, ok }

/// The words of a notice. [searchButton] marks the question "search for a
/// newer moocp now?" (buttons "Jetzt suchen" and "OK"); [settingsButton] the
/// notices that lead to the settings category (buttons "Einstellungen öffnen"
/// and "OK"); with neither, there is only "OK".
class NoticeContent {
  const NoticeContent({
    required this.title,
    required this.text,
    required this.icon,
    this.settingsButton = false,
    this.searchButton = false,
  });

  final String title;
  final String text;
  final IconData icon;
  final bool settingsButton;
  final bool searchButton;

  /// Small print under every notice.
  static const String onlyOnce = 'Dieser Hinweis erscheint nur einmal.';
}

const String _newerTitle = 'Druckaufbereitung neuer als moocp';

const String _instanceRemark =
    'Bitte wenden Sie sich an die Moodle-Administration; die neuen Snippets stehen in den '
    'moocp-Einstellungen unter „Druckaufbereitung“.';

String _incompleteParts(PrintPreparationState state) {
  final script = state.script;
  final css = state.css;
  if (script.multiple) {
    return 'Das Skript ist mehrfach eingefügt (Versionen ${script.versions.join(', ')})';
  }
  if (!script.present) {
    return 'Das Skript fehlt${css != null && css.present ? ' (Stylesheet Version ${css.version})' : ''}';
  }
  if (state.cssChecked && (css == null || !css.present)) {
    return 'Das Stylesheet fehlt (Skript Version ${script.versions.single})';
  }
  if (css != null && css.present) {
    return 'Skript Version ${script.versions.single}, Stylesheet Version ${css.version}';
  }
  return 'Skript Version ${script.versions.single}';
}

/// The reason sentence of the "newer" case; also the head of the update dialog.
String newerReason(PrintPreparationState state) =>
    'Die Druckaufbereitung auf dieser Moodle-Instanz (Version ${state.shownVersion}) ist neuer als die, '
    'die moocp kennt (Version ${state.expected}).';

/// The occasion of the update search that the "newer" case starts.
UpdateOccasion newerOccasion(PrintPreparationState state) => UpdateOccasion(
  reason: newerReason(state),
  noUpdateTitle: _newerTitle,
  noUpdateText:
      '${newerReason(state)} Eine neuere moocp-Version gibt es derzeit nicht. moocp arbeitet weiter; '
      'der Ausdruck in Moodle ist davon nicht betroffen.',
);

/// The notice for [state], or null if there is nothing to say (current).
/// [canSearch] says whether this moocp can look for a newer version of itself
/// (the "newer" case then asks before it searches).
/// With [profileName] (more than one profile) the title starts with it.
NoticeContent? noticeContent(
  PrintPreparationState state, {
  required bool canSearch,
  String? profileName,
}) {
  String title(String t) => profileName == null ? t : '$profileName: $t';
  switch (state.status) {
    case PrintPreparationStatus.current:
      return null;
    case PrintPreparationStatus.notSetUp:
      return NoticeContent(
        title: title('Tipp: Moodle-Seiten als Arbeitsblatt drucken'),
        text:
            'Moodle kann Kursseiten so ausdrucken, dass sie aussehen wie ein Arbeitsblatt: oben Kurs, '
            'Titel und Schullogo, unten Schule, „Seite x von y“ und Datum – und mit sauberen '
            'Seitenumbrüchen statt einer ausgedruckten Webseite. Dafür fügt die Moodle-Administration '
            'Ihrer Schule einmal eine kleine Ergänzung ein; auf Ihrer Moodle-Instanz ist sie noch nicht '
            'eingerichtet. Wenn Sie das möchten, sagen Sie Ihrer Moodle-Administration Bescheid – was sie '
            'dafür braucht, steht in den moocp-Einstellungen unter „Druckaufbereitung“.',
        icon: Icons.print_outlined,
        settingsButton: true,
      );
    case PrintPreparationStatus.outdated:
      return NoticeContent(
        title: title('Druckaufbereitung veraltet'),
        text:
            'Auf dieser Moodle-Instanz ist Version ${state.shownVersion} eingerichtet, moocp bringt '
            'Version ${state.expected} mit. $_instanceRemark',
        icon: Icons.warning_amber_outlined,
        settingsButton: true,
      );
    case PrintPreparationStatus.incomplete:
      return NoticeContent(
        title: title('Druckaufbereitung unvollständig'),
        text:
            'Die Druckaufbereitung auf dieser Moodle-Instanz ist unvollständig: ${_incompleteParts(state)}. '
            'moocp bringt Version ${state.expected} mit. $_instanceRemark '
            'Der Ausdruck kann dadurch fehlerhaft sein.',
        icon: Icons.warning_amber_outlined,
        settingsButton: true,
      );
    case PrintPreparationStatus.newer:
      if (!canSearch) {
        return NoticeContent(
          title: title(_newerTitle),
          text: '${newerReason(state)} Bitte moocp aktualisieren.',
          icon: Icons.info_outline,
        );
      }
      return NoticeContent(
        title: title(_newerTitle),
        text:
            '${newerReason(state)} Damit moocp sie richtig kennt, braucht es eine neuere Version. '
            'Jetzt bei GitHub nach einer neuen moocp-Version suchen?',
        icon: Icons.info_outline,
        searchButton: true,
      );
  }
}

/// The notice dialog. Returns the choice; "OK" is the default.
Future<NoticeChoice> showPrintPreparationNotice(BuildContext context, NoticeContent content) async {
  final choice = await showDialog<NoticeChoice>(
    context: context,
    builder: (c) => PrintPreparationNoticeDialog(content: content),
  );
  return choice ?? NoticeChoice.ok;
}

class PrintPreparationNoticeDialog extends StatelessWidget {
  const PrintPreparationNoticeDialog({required this.content, super.key});

  final NoticeContent content;

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    return AlertDialog(
      icon: Icon(content.icon),
      title: Text(content.title),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(content.text),
            const SizedBox(height: 12),
            Text(NoticeContent.onlyOnce, style: small),
          ],
        ),
      ),
      actions: [
        if (content.settingsButton)
          TextButton(
            onPressed: () => Navigator.pop(context, NoticeChoice.settings),
            child: const Text('Einstellungen öffnen'),
          ),
        if (content.searchButton)
          TextButton(
            onPressed: () => Navigator.pop(context, NoticeChoice.search),
            child: const Text('Jetzt suchen'),
          ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, NoticeChoice.ok),
          child: const Text('OK'),
        ),
      ],
    );
  }
}

/// What [PrintPreparationNotices.offer] did.
enum NoticeOutcome { shown, nothingToShow, blocked }

/// Decides when a notice comes and keeps it to once per verdict and profile
/// (`Einstellungen.printPreparationNoticesSeen`, entries `<profile>|<noticeKey>`).
/// A notice comes only for the profile on screen, after the start is through,
/// and never above another open dialog ([canShow]); otherwise [offer] answers
/// [NoticeOutcome.blocked] and the caller tries again later.
class PrintPreparationNotices {
  PrintPreparationNotices({
    required this.settings,
    required this.save,
    required this.canShow,
    required this.show,
    required this.canSearch,
    required this.openSettings,
    required this.search,
  });

  final Einstellungen settings;

  /// Stores the settings; a failure is the caller's to log.
  final Future<void> Function() save;

  /// False while the window cannot take a notice (start running, another
  /// dialog open).
  final bool Function() canShow;
  final Future<NoticeChoice> Function(NoticeContent content) show;
  final bool Function() canSearch;
  final Future<void> Function() openSettings;

  /// Searches for a newer moocp. [agreed]: the teacher said yes to this one
  /// search in the notice; false if the daily search is on anyway.
  final Future<void> Function(UpdateOccasion occasion, {required bool agreed}) search;

  bool _busy = false;

  /// Shows the notice for [state] of the profile [profileId] if it is due.
  Future<NoticeOutcome> offer({
    required String profileId,
    required PrintPreparationState? state,
    required bool active,
    String? profileName,
  }) async {
    if (state == null || !active || state.status == PrintPreparationStatus.current) {
      return NoticeOutcome.nothingToShow;
    }
    final key = '$profileId|${noticeKey(state)}';
    if (settings.printPreparationNoticesSeen.contains(key)) return NoticeOutcome.nothingToShow;
    if (_busy || !canShow()) return NoticeOutcome.blocked;
    _busy = true;
    try {
      settings.printPreparationNoticesSeen.add(key);
      await save();
      final searchAllowed = canSearch();
      final dailySearch = settings.updatePruefen == true;
      final content = noticeContent(state, canSearch: searchAllowed, profileName: profileName);
      if (content == null) return NoticeOutcome.nothingToShow;
      if (state.status == PrintPreparationStatus.newer && searchAllowed && dailySearch) {
        // The daily search is on: look right away, like a search by hand.
        await search(newerOccasion(state), agreed: false);
        return NoticeOutcome.shown;
      }
      switch (await show(content)) {
        case NoticeChoice.settings:
          await openSettings();
        case NoticeChoice.search:
          await search(newerOccasion(state), agreed: true);
        case NoticeChoice.ok:
          break;
      }
      return NoticeOutcome.shown;
    } finally {
      _busy = false;
    }
  }
}
