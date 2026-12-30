import 'formular.dart';
import 'formular_transport.dart';
import 'kurs.dart';
import 'moodle_zugang.dart';
import 'wirkung_pruefen.dart';

void checkRestrictedAddForm(Formular form, KursAbschnitt section, {
  required String typ, required int kurs, required bool sichtbar,
}) {
  final update = wertIn(form.felder, 'update');
  final visibility = sichtbar ? '1' : '0';
  if (form.modul != typ || form.kurs != kurs || wertIn(form.felder, 'section') != '${section.nummer}' ||
      wertIn(form.felder, 'add') != typ || (update != null && update.isNotEmpty && update != '0') ||
      wertIn(form.felder, '_qf__mod_${typ}_mod_form') == null ||
      form.form.querySelector('[name="visible"]') == null ||
      (form.form.querySelector('select[name="visible"]') != null &&
          form.form.querySelector('select[name="visible"] option[value="$visibility"]') == null)) {
    throw MoodleFehler('Das Moodle-Formular für ${typName(typ)} passt nicht zum Auftrag, '
        'zum Kursabschnitt oder zur Sichtbarkeit. Nichts angelegt.'
        '${typ == 'etherpadlite' ? ' Prüfe in Moodle, ob Etherpad Lite und sein Pad-Server eingerichtet und erreichbar sind.' : ''}');
  }
}

Map<String, Object?> hotQuestionCreationSettings(Formular form, Map<String, Object?> requested) => {
  'anonymouspost': '0',
  'authorhide': '0',
  ...requested,
  // The plugin rejects "view after closing" without a closing date, even if
  // both values come from the site's defaults. With no end date, this switch
  // has no effect on access, so there is no need to invent a date.
  if (wertIn(form.felder, 'viewaftertimeclose') == '1' &&
      const {null, '0', ''}.contains(wertIn(form.felder, 'timeclose[enabled]')))
    'viewaftertimeclose': '0',
};

const _galleryInteractionLabels = {
  'comments': 'Kommentare',
  'ispublic': 'Öffentlicher Zugriff',
  'rss': 'RSS',
};

void checkGalleryCreation(bool visible, Map<String, Object?> settings) {
  if (visible) {
    throw MoodleFehler('Die App legt Bildergalerien nur verborgen an. Nichts angelegt.');
  }
  if (settings.keys.any(_galleryInteractionLabels.containsKey)) {
    throw MoodleFehler('Beim Anlegen einer Bildergalerie schaltet die App Kommentare, öffentlichen Zugriff und RSS aus. '
        'Lass comments, ispublic und rss in den Einstellungen weg. Nichts angelegt.');
  }
}

void checkGalleryFiles(bool hasEditorFiles, bool hasFileAreas) {
  if (hasEditorFiles || hasFileAreas) {
    throw MoodleFehler('Beim Anlegen einer Bildergalerie sind weder dateien/ für Bilder in der Beschreibung '
        'noch bereiche/ erlaubt. Die Galeriebilder pflegst du anschließend mit galerie_aendern. Nichts angelegt.');
  }
}

Map<String, Object?> prepareGallery(Formular form, Map<String, Object?> settingsRequested) {
  final settings = {
    ...settingsRequested,
    for (final field in _galleryInteractionLabels.keys)
      if (settingOfControl(form.form, field, '0') case final setting?)
        setting.key: setting.value,
  };
  einstellungenZulassen('lightboxgallery', form.form, settings.keys);
  final fields = [...form.felder];
  einstellungenSetzen(form.form, fields, settings);
  for (final field in _galleryInteractionLabels.keys) {
    final value = wertIn(fields, field);
    if ((value != null || settings.containsKey(field)) && value != '0') {
      throw MoodleFehler('${_galleryInteractionLabels[field]} lässt sich im Formular nicht ausschalten. Nichts angelegt.');
    }
  }
  return settings;
}

Iterable<String> galleryApprovalNotes(Map<String, Object?> settings) sync* {
  for (final entry in _galleryInteractionLabels.entries) {
    if (settings.containsKey(entry.key)) yield '${entry.value}: Nein';
  }
}

bool isGalleryInteractionSetting(Gesetzt setting) => _galleryInteractionLabels.containsKey(setting.schluessel);

void verifyGallerySettings(Probe probe, Felder fields, Map<String, Object?> settings) {
  for (final entry in _galleryInteractionLabels.entries) {
    final value = wertIn(fields, entry.key);
    if (value != null || settings.containsKey(entry.key)) {
      probe.pruefe(value == '0', '${entry.value} ausgeschaltet');
    }
  }
}

class GroupChoiceCreation {
  GroupChoiceCreation(this.settings) {
    if (!settings.containsKey(gruppenauswahlSchluessel)) {
      throw MoodleFehler('Eine Gruppenwahl braucht vorhandene Gruppen: einstellungen.gruppenauswahl als Liste, '
          'etwa ["Gruppe A", "Gruppe B"]. Nichts angelegt.');
    }
    if (settings.containsKey('generallimitation')) {
      throw MoodleFehler('Moodle speichert „generallimitation“ nicht. '
          'Für Obergrenzen „gruppenlimits“ verwenden. Nichts angelegt.');
    }
  }

  final Map<String, Object?> settings;
  Map<String, String> _expectedChoices = const {};
  String? _expectedLimit;

  List<Gesetzt> _prepare(Formular form, Felder fields) {
    einstellungenZulassen('choicegroup', form.form, settings.keys);
    return einstellungenSetzen(form.form, fields, settings);
  }

  Iterable<String> approve(Formular form) {
    final fields = [...form.felder];
    final changed = _prepare(form, fields);
    _expectedChoices = wahlgruppenWerte(fields);
    _expectedLimit = wertIn(fields, 'limitanswers');
    return [
      for (final setting in changed.where((setting) => showsInApproval(setting.schluessel)))
        'Einstellung ${setting.label}: ${setting.nachher}',
      ?groupLimitHint(settings, fields),
    ];
  }

  bool showsInApproval(String key) =>
      const {gruppenauswahlSchluessel, gruppenlimitsSchluessel}.contains(key);

  void checkBeforeSave(Formular form) {
    final fields = [...form.felder];
    _prepare(form, fields);
    if (!_choicesMatch(fields) || !_limitMatches(fields)) {
      throw MoodleFehler('Gruppenauswahl oder Gruppenlimits seit der Vorbereitung geändert. Nichts angelegt.');
    }
  }

  bool _choicesMatch(Felder fields) => gleicheWerte(_expectedChoices, wahlgruppenWerte(fields));
  bool _limitMatches(Felder fields) => wertIn(fields, 'limitanswers') == _expectedLimit;

  void verify(Probe probe, Felder fields) {
    probe.pruefe(_choicesMatch(fields), 'Gruppenauswahl und Gruppenlimits wie verlangt');
    probe.pruefe(_limitMatches(fields), 'Begrenzung der Gruppenwahl');
  }
}
