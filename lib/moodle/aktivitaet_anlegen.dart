// Aktivitäten anlegen (`aktivitaet_anlegen`): bündelt alle Spezialfälle
// (Lernlandkarte, Unterkurs, SCORM, Abstimmung, Test, Befragung,
// Fragensammlung, Einrückung, Platzhalter bei Schutzdienst-Übergabe und
// Rückleseprobe) oberhalb des Formular-Transports (E2, E34, E37, E50).
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../freigabe.dart';
import 'artbeschreibung/arten.dart' show anlegbareArten, artbeschreibung;
import 'artbeschreibung/forum.dart' show subscribingModes;
import 'choice_options.dart';
import 'collabora_template.dart';
import 'elemente.dart';
import 'formular.dart';
import 'formular_lesen.dart';
import 'formular_transport.dart';
import 'image_size.dart';
import 'kurs.dart';
import 'learningmap_checks.dart';
import 'lernlandkarte.dart' show checkLearningMapWarnings, mapImageKept, mapTargetNames;
import 'lernlandkarte_entwurf.dart';
import 'moodle_zugang.dart';
import 'overall_feedback.dart';
import 'schreibdatensatz.dart';
import 'schreiben.dart';
import 'schutzdienst_uebergabe.dart';
import 'scorm_schutz.dart';
import 'submission_block.dart';
import 'wirkung_pruefen.dart';

String wichtigeText(FormularGelesen g) {
  final zeigen = [...?artbeschreibung(g.modul)?.wichtig, ...gruppierungsSchluessel, ...immerZeigen];
  return [
    for (final k in zeigen)
      for (final e in g.einstellungen.where((e) => e.schluessel == k)) e.zeile,
  ].join('\n');
}

String? _elementText(List<int>? bytes) => bytes == null ? null : utf8.decode(bytes, allowMalformed: true);

/// What a new forum with these [fields] does to persons (forum_instance_created).
String? _subscriptionNote(Felder fields) => subscribingModes.contains(wertIn(fields, 'forcesubscribe'))
    ? 'Wirkung: Moodle abonniert die Teilnehmenden; sie bekommen Beiträge per Mail.'
    : null;

const _galleryInteractionLabels = {
  'comments': 'Kommentare',
  'ispublic': 'Öffentlicher Zugriff',
  'rss': 'RSS',
};

/// Die neue Aktivität aus der Kursstruktur: cmid und Name, wie Moodle sie
/// jetzt führt.
Future<(int, String)> _neueAktivitaet(
  MoodleZugang moodle,
  int kurs,
  String typ,
  Set<int> vorher,
) async {
  final neu = (await kursLesen(moodle, kurs)).nachCmid.values
      .where((c) => !vorher.contains(c.cmid) && c.modul == typ)
      .toList();
  if (neu.length != 1) {
    throw MoodleFehler(
      'Gespeichert, aber die neue Aktivität ist nicht eindeutig zu finden '
      '(${neu.length} neue ${typName(typ)}-Einträge in Kurs $kurs). Bitte mit kurs_uebersicht prüfen.',
    );
  }
  return (neu.single.cmid, neu.single.name);
}

Future<String> aktivitaetAnlegen(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int kurs,
  required int abschnittId,
  required String typ,
  required String name,
  required String arbeitsordner,
  String? ordner,
  bool sichtbar = false,
  Map<String, Object?> einstellungen = const {},
  int? einrueckung,
}) async => (await aktivitaetAnlegenMitErgebnis(moodle, freigaben, kurs: kurs,
    abschnittId: abschnittId, typ: typ, name: name, arbeitsordner: arbeitsordner,
    ordner: ordner, sichtbar: sichtbar, einstellungen: einstellungen,
    einrueckung: einrueckung)).$1;

/// Bericht, neue cmid und Ergebnis der Rückleseprüfung.
Future<(String, int?, bool)> aktivitaetAnlegenMitErgebnis(
  MoodleZugang moodle,
  Freigaben freigaben, {
  required int kurs,
  required int abschnittId,
  required String typ,
  required String name,
  required String arbeitsordner,
  String? ordner,
  bool sichtbar = false,
  Map<String, Object?> einstellungen = const {},
  int? einrueckung,
}) async {
  if (einrueckung != null) {
    einrueckungPruefen(einrueckung);
    if (typ == 'qbank') {
      throw MoodleFehler('Eine Fragensammlung steht nicht auf der Kursseite; einrueckung gilt dafür nicht.');
    }
  }
  if (!anlegbareArten.contains(typ)) {
    throw MoodleFehler(
      'Typ „$typ" kann die App nicht anlegen. Möglich: '
      '${anlegbareArten.map((t) => '$t (${typName(t)})').join(", ")}.',
    );
  }
  final isGallery = typ == 'lightboxgallery';
  final isCollabora = typ == 'collabora';
  if (isCollabora && sichtbar) {
    throw MoodleFehler('Die App legt Collabora-Aktivitäten nur verborgen an. Nichts angelegt.');
  }
  if (isCollabora && einstellungen.keys.any(const {'format', 'initialtext', collaboraTemplateField}.contains)) {
    throw MoodleFehler('Die App setzt das Collabora-Format über die Vorlagendatei. '
        'Lass format, initialtext und $collaboraTemplateField in den Einstellungen weg. Nichts angelegt.');
  }
  if (isGallery && sichtbar) {
    throw MoodleFehler('Die App legt Bildergalerien nur verborgen an. Nichts angelegt.');
  }
  if (isGallery && einstellungen.keys.any(_galleryInteractionLabels.containsKey)) {
    throw MoodleFehler('Beim Anlegen einer Bildergalerie schaltet die App Kommentare, öffentlichen Zugriff und RSS aus. '
        'Lass comments, ispublic und rss in den Einstellungen weg. Nichts angelegt.');
  }
  if (typ == 'subcourse' && !einstellungen.containsKey(targetCourseKey)) {
    throw MoodleFehler('Ein Unterkurs braucht seinen Zielkurs: einstellungen.refcourse als '
        '{"kurs": Kursnummer, "name": "Kursname"}. Nichts angelegt.');
  }
  final quelle = ordner == null ? null : imArbeitsordner(ordner, arbeitsordner);
  if (typ == 'scorm') scormAnlegenPruefen(einstellungen);
  final inhalt = await quelleLesen(quelle, kopf: elementKopfFuer(moodle), modul: typ,
      workingFolder: isCollabora ? arbeitsordner : null);
  MapEntry<String, List<int>>? template;
  if (isCollabora) {
    final files = inhalt.bereiche[collaboraTemplateField] ?? const <String, List<int>>{};
    if (files.length != 1 || files.keys.single.lastIndexOf('/') != 0) {
      throw MoodleFehler('Collabora braucht genau eine Vorlagendatei direkt in '
          'bereiche/$collaboraTemplateField/ im Arbeitsordner. Nichts angelegt.');
    }
    if (inhalt.bereiche.length != 1) {
      throw MoodleFehler('Der einzige Dateibereich für Collabora ist $collaboraTemplateField. Nichts angelegt.');
    }
    template = files.entries.single;
  }
  if (isGallery && (inhalt.bereiche.isNotEmpty || inhalt.dateien.isNotEmpty)) {
    throw MoodleFehler('Bilder und Dateien einer Bildergalerie fügst du in Moodle hinzu. Nichts angelegt.');
  }
  ({MapDraft draft, int height})? map;
  ({String svgcode, String placestore})? erwarteteKarte;
  // The names of the linked activities as Moodle shows them.
  var activityNames = <int, String>{};
  if (typ == 'learningmap') {
    final datei = quelle == null ? null : File(p.join(quelle, 'lernlandkarte.json'));
    if (datei == null || !datei.existsSync()) {
      // Without it Moodle would keep an empty map that reports as created.
      throw MoodleFehler(
        'Eine Lernlandkarte braucht die Datei lernlandkarte.json im Ordner (ordner), dazu das Hintergrundbild in '
        'bereiche/backgroundfile/; nichts angelegt.',
      );
    }
    final Object? json;
    try {
      json = jsonDecode(datei.readAsStringSync(encoding: utf8));
    } on FormatException {
      throw MoodleFehler('lernlandkarte.json ist ungültiges JSON; nichts angelegt.');
    }
    final images = inhalt.bereiche['backgroundfile'] ?? const {};
    if (images.length != 1) {
      throw MoodleFehler(
        'Eine Lernlandkarte braucht genau ein Hintergrundbild in bereiche/backgroundfile/; nichts angelegt.',
      );
    }
    // Format and image are checked before the approval.
    final height = mapHeight(images.keys.single, images.values.single);
    map = (draft: readMapDraft(json, height: height), height: height);
  }
  if (typ == 'choice' && !einstellungen.containsKey(choiceOptionsKey)) {
    throw MoodleFehler('Eine Abstimmung braucht Antwortoptionen: einstellungen.antwortoptionen als Liste, '
        'etwa ["Ja", "Nein"]. Nichts angelegt.');
  }
  if (typ == 'choicegroup' && !einstellungen.containsKey(gruppenauswahlSchluessel)) {
    throw MoodleFehler('Eine Gruppenwahl braucht vorhandene Gruppen: einstellungen.gruppenauswahl als Liste, '
        'etwa ["Gruppe A", "Gruppe B"]. Nichts angelegt.');
  }
  if (typ == 'choicegroup' && einstellungen.containsKey('generallimitation')) {
    throw MoodleFehler('Moodle speichert „generallimitation“ nicht. '
        'Für Obergrenzen „gruppenlimits“ verwenden. Nichts angelegt.');
  }
  if (typ == 'quiz') {
    final count = einstellungen.containsKey(overallFeedbackKey)
        ? overallFeedbackBoundaries(einstellungen[overallFeedbackKey]).length
        : 0;
    checkOverallFeedbackTexts(inhalt.felder, count);
  }
  final pflicht = artbeschreibung(typ)?.pflichtfeld;
  if (pflicht != null && (inhalt.felder[pflicht] ?? '').trim().isEmpty) {
    throw MoodleFehler(
      'Im Ordner fehlt $pflicht.html -- der Inhalt der ${typName(typ)}.',
    );
  }

  final paket = artbeschreibung(typ)?.paket;
  if (paket != null) paketPruefen(typ, inhalt.bereiche[paket.feld] ?? const {});

  // New questionnaires are anonymous unless the request says otherwise (A1).
  if (typ == 'questionnaire') einstellungen = {'respondenttype': 'anonymous', ...einstellungen};

  final istSammlung = typ == 'qbank';
  var wo = 'Kurs $kurs';
  Map<String, String> geschrieben = const {};
  List<Gesetzt> gesetzt = const [];
  String? limitHinweis;
  Map<String, String> expectedGroupChoices = const {};
  String? expectedLimitSetting;
  var gallerySettings = const <String, Object?>{};
  String? subscriptionNote;
  SchutzPruefung? angehalten;
  Object? sendeFehler;
  int? neueCmid;
  String? angelegtName;
  FormularGelesen? gelesen;
  String gleich = '';
  int? einzugVorher;
  String? einrText;
  String? imageNote;
  var mapWarnings = const <String>[];

  Future<({KursStruktur struktur, KursAbschnitt abschnitt, Set<int> vorher})> lesen() async {
    final struktur = await kursLesen(moodle, kurs);
    final abschnitt = struktur.nachId[abschnittId];
    if (abschnitt == null) {
      throw MoodleFehler(
        'Abschnitt id $abschnittId gibt es in Kurs $kurs nicht (kurs_uebersicht).',
      );
    }
    final vorher = istSammlung
        ? (await fragensammlungenLesen(moodle, kurs)).map((s) => s.cmid).toSet()
        : struktur.nachCmid.keys.toSet();
    return (struktur: struktur, abschnitt: abschnitt, vorher: vorher);
  }

  // An unclear request for further fields locks like the save itself (E37).
  var lockUnclear = () => '';

  void checkRestrictedAddForm(Formular form, KursAbschnitt section) {
    final update = wertIn(form.felder, 'update');
    final visibility = sichtbar ? '1' : '0';
    if (form.modul != typ || form.kurs != kurs || wertIn(form.felder, 'section') != '${section.nummer}' ||
        wertIn(form.felder, 'add') != typ || (update != null && update.isNotEmpty && update != '0') ||
        wertIn(form.felder, '_qf__mod_${typ}_mod_form') == null ||
        form.form.querySelector('[name="visible"]') == null ||
        (form.form.querySelector('select[name="visible"]') != null &&
            form.form.querySelector('select[name="visible"] option[value="$visibility"]') == null)) {
      throw MoodleFehler('Das Moodle-Formular für ${typName(typ)} passt nicht zum Auftrag, '
          'zum Kursabschnitt oder zur Sichtbarkeit. Nichts angelegt.');
    }
  }

  List<Gesetzt> prepareGroupChoice(Formular form, Felder fields, KursAbschnitt section) {
    checkRestrictedAddForm(form, section);
    einstellungenZulassen(typ, form.form, einstellungen.keys);
    return einstellungenSetzen(form.form, fields, einstellungen);
  }

  Map<String, Object?> prepareGallery(Formular form, KursAbschnitt section) {
    checkRestrictedAddForm(form, section);
    final settings = {
      ...einstellungen,
      for (final field in _galleryInteractionLabels.keys)
        if (settingOfControl(form.form, field, '0') case final setting?)
          setting.key: setting.value,
    };
    einstellungenZulassen(typ, form.form, settings.keys);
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

  Future<Formular> vorbereitenFormular(
    KursAbschnitt abschnitt,
    Map<String, String> felder,
  ) async {
    var f = await formularHolen(
      moodle,
      '/course/modedit.php?add=$typ&type=&course=$kurs'
      '&section=${istSammlung ? 0 : abschnitt.nummer}&return=0&sr=0',
      bei404: 'Moodle liefert beim Anlegen von ${typName(typ)} („$typ") HTTP 404. '
          'Wahrscheinlich ist diese Aktivitätsart (Moodle-Plugin „mod_$typ") auf dieser Moodle-Instanz '
          'nicht installiert oder abgeschaltet, oder sie darf in diesem Kurs nicht angelegt werden. '
          'Nichts angelegt.',
    );
    if (typ == 'learningmap' &&
        (f.modul != typ || f.kurs != kurs ||
            wertIn(f.felder, 'section') != '${abschnitt.nummer}' ||
            wertIn(f.felder, '_qf__mod_learningmap_mod_form') == null ||
            wertIn(f.felder, 'placestore') == null ||
            f.form.querySelector('textarea[name="svgcode"]') == null ||
            f.form.querySelector('[name="visible"]') == null ||
            (f.form.querySelector('select[name="visible"]') != null &&
                f.form.querySelector('select[name="visible"] option[value="0"]') ==
                    null) ||
            !f.bereiche.containsKey('backgroundfile'))) {
      throw MoodleFehler(
        'Das native Moodle-Formular passt nicht zur angeforderten Lernlandkarte, '
        'ihrem Kursabschnitt, Sichtbarkeit oder Hintergrundbild; nichts angelegt.',
      );
    }
    // Before the first upload: an unknown skeleton stops without a trace.
    if (map != null) readMapSkeleton(wertIn(f.felder, 'svgcode'), wertIn(f.felder, 'placestore'));
    if (typ == 'choicegroup') {
      final probeFields = [...f.felder];
      prepareGroupChoice(f, probeFields, abschnitt);
      if (!gleicheWerte(expectedGroupChoices, wahlgruppenWerte(probeFields)) ||
          wertIn(probeFields, 'limitanswers') != expectedLimitSetting) {
        throw MoodleFehler('Gruppenauswahl oder Gruppenlimits seit der Vorbereitung geändert. Nichts angelegt.');
      }
    }
    final effectiveSettings = isGallery ? prepareGallery(f, abschnitt) : einstellungen;
    if (isGallery && (gallerySettings.length != effectiveSettings.length ||
        !gallerySettings.keys.every(effectiveSettings.containsKey))) {
      throw MoodleFehler('Die Einstellungen im Galerieformular haben sich seit der Vorbereitung geändert. Nichts angelegt.');
    }
    if (template case final file?) {
      checkRestrictedAddForm(f, abschnitt);
      checkCollaboraUpload(f, file.key);
      einstellungenZulassen(typ, f.form, einstellungen.keys);
    }
    f = await withRepeatedFields(moodle, f, einstellungen, onUnclear: lockUnclear);
    final (neuGeschrieben, neuGesetzt, adressen) = await formularFuellen(
      moodle,
      f,
      felder: felder,
      dateien: inhalt.dateien,
      bereiche: inhalt.bereiche,
      einstellungen: effectiveSettings,
      name: f.form.querySelector('input[name="name"]') != null ? name : null,
      was: 'einer ${typName(typ)}',
    );
    if (isCollabora) setze(f.felder, 'format', 'upload');
    if (map case final upload?) {
      erwarteteKarte = lernlandkarteEntwurfErzeugen(
        upload.draft,
        skeleton: wertIn(f.felder, 'svgcode')!,
        nativesPlacestore: wertIn(f.felder, 'placestore')!,
        // Exactly one background image was required above.
        imageUrl: adressen['backgroundfile']!.values.single,
        height: upload.height,
        activityNames: activityNames,
      );
      setze(f.felder, 'svgcode', erwarteteKarte!.svgcode);
      setze(f.felder, 'placestore', erwarteteKarte!.placestore);
    }
    if (typ == 'assign') {
      checkSubmissionBlockSetup(
          f.form, f.felder, inhalt.felder['introeditor'] ?? '', (file) => _elementText(inhalt.dateien[file]));
    }
    setze(f.felder, 'visible', sichtbar ? '1' : '0');
    if (typ == 'choice') limitHinweis = choiceLimitHint(f.felder);
    if (typ == 'forum') subscriptionNote = _subscriptionNote(f.felder);
    geschrieben = neuGeschrieben;
    gesetzt = neuGesetzt;
    return f;
  }

  Future<Formular> vorbereitenMitNeuanmeldung(
    KursAbschnitt abschnitt,
    Map<String, String> felder,
  ) async {
    try {
      return await vorbereitenFormular(abschnitt, felder);
    } on SitzungAbgelaufen {
      return vorbereitenFormular(abschnitt, felder);
    }
  }

  final ergebnis = await schreibvorgang<({KursStruktur struktur, KursAbschnitt abschnitt, Set<int> vorher})>(
    moodle,
    freigaben,
    Schreibauftrag(
      ziel: Formularziel.kurs(kurs),
      name: const OhneNamenspruefung('die Aktivität entsteht erst'),
      lesen: lesen,
      stand: (s) => {
        'abschnitt': '${s.abschnitt.nummer}|${s.abschnitt.titel}|${s.abschnitt.sichtbar}',
        'vorher': ([...s.vorher]..sort()).join(','),
        // What the approval shows of the linked activities (map targets).
        for (final place in map?.draft.places ?? const <MapPlace>[])
          if (place.activity case final link?)
            'ziel ${link.cmid}': '${s.struktur.nachCmid[link.cmid]?.modul}|${s.struktur.nachCmid[link.cmid]?.name}',
      },
      zielstand: (s) => {
        'abschnitt': '${s.abschnitt.nummer}|${s.abschnitt.titel}|${s.abschnitt.sichtbar}',
        'neu': '$typ|$name|${sichtbar ? 1 : 0}|${einrueckung ?? ''}',
        for (final e in inhalt.felder.entries) 'text:${e.key}': e.value,
        for (final e in einstellungen.entries) 'einstellung:${e.key}': '${e.value}',
      },
      anfrage: (s) async {
        // Every target is checked before anything is uploaded or created.
        if (map != null) {
          try {
            activityNames = mapTargetNames(map.draft.places, s.struktur, kurs);
          } on MoodleFehler catch (x) {
            throw MoodleFehler('${x.meldung}; nichts angelegt.');
          }
        }
        // Eine Fragensammlung ist eine Aktivität, aber keine Kursseite: Moodle nimmt
        // sie nur im allgemeinen Abschnitt an (gemessen: add=qbank&section=0 -> 200,
        // jeder andere Abschnitt -> 404), und sie steht nicht in der Kursstruktur.
        wo = istSammlung
            ? '${await kursBezeichnung(moodle, kurs)}, allgemeiner Abschnitt'
            : '${await kursBezeichnung(moodle, kurs)}, Abschnitt „${s.abschnitt.titel}"';
        // These checks need the empty form. A wrong target course or settings that
        // do not fit the submission block stop here, before anyone is asked.
        String? targetCourse;
        var anonymous = false;
        final blockIntro = typ == 'assign' ? inhalt.felder['introeditor'] ?? '' : '';
        String? subscribes;
        List<Gesetzt> groupSettings = const [];
        final ungeprueft = ohneGepruefteWirkung(typ, einstellungen.keys);
        if (typ == 'subcourse' || typ == 'questionnaire' || typ == 'choice' || typ == 'forum' ||
            typ == 'choicegroup' || isGallery || isCollabora ||
            carriesSubmissionBlock(blockIntro) || ungeprueft.isNotEmpty) {
          final probe = await formularHolen(
              moodle, '/course/modedit.php?add=$typ&type=&course=$kurs&section=${s.abschnitt.nummer}&return=0&sr=0');
          final probeFields = [...probe.felder];
          if (typ != 'choicegroup' && !isGallery) einstellungenZulassen(typ, probe.form, einstellungen.keys);
          if (typ == 'subcourse') {
            einstellungenSetzen(probe.form, probeFields, {targetCourseKey: einstellungen[targetCourseKey]});
            targetCourse = targetCourseText(probe.form, probeFields);
          } else if (typ == 'assign') {
            einstellungenSetzen(probe.form, probeFields, einstellungen);
            checkSubmissionBlockSetup(
                probe.form, probeFields, blockIntro, (file) => _elementText(inhalt.dateien[file]));
          } else if (typ == 'choice') {
            einstellungenSetzen(probe.form, probeFields, einstellungen);
          } else if (typ == 'choicegroup') {
            groupSettings = prepareGroupChoice(probe, probeFields, s.abschnitt)
                .where((e) => e.schluessel == gruppenauswahlSchluessel || e.schluessel == gruppenlimitsSchluessel)
                .toList();
            expectedGroupChoices = wahlgruppenWerte(probeFields);
            expectedLimitSetting = wertIn(probeFields, 'limitanswers');
            limitHinweis = groupLimitHint(einstellungen, probeFields);
          } else if (isGallery) {
            gallerySettings = prepareGallery(probe, s.abschnitt);
          } else if (template case final file?) {
            checkRestrictedAddForm(probe, s.abschnitt);
            checkCollaboraUpload(probe, file.key);
            einstellungenSetzen(probe.form, probeFields, einstellungen);
          } else if (typ == 'forum') {
            // The site may preset a subscribing mode, so the form decides.
            einstellungenSetzen(probe.form, probeFields, einstellungen);
            subscribes = _subscriptionNote(probeFields);
          } else if (typ == 'questionnaire') {
            // Decide by the form value: `einstellungen` also takes the label.
            einstellungenSetzen(probe.form, probeFields, einstellungen);
            anonymous = wertIn(probeFields, 'respondenttype') == 'anonymous';
          }
        }
        // Sichtbar anlegen fragt ab „mittel", verborgen anlegen erst bei „alle":
        // Verborgenes sieht niemand außer der Lehrkraft (A3).
        return FreigabeAnfrage(
          testziel: Testziel(kurse: [kurs]),
          titel: sichtbar ? 'Sichtbar anlegen?' : 'Verborgen anlegen?',
          punkte: [
            '${typName(typ)} „$name" in $wo',
            sichtbar
                ? 'Für Lernende SOFORT SICHTBAR (sonst legt die App verborgen an).'
                : 'Für Lernende verborgen; sichtbar wird es erst mit sichtbarkeit_setzen.',
            for (final e in inhalt.felder.entries)
              if (e.value.trim().isNotEmpty) '${e.key}: ${e.value.length} Zeichen',
            if (targetCourse != null) 'Zielkurs: $targetCourse',
            for (final setting in groupSettings) 'Einstellung ${setting.label}: ${setting.nachher}',
            if (typ == 'choicegroup') ?limitHinweis,
            if (isGallery)
              for (final entry in _galleryInteractionLabels.entries)
                if (gallerySettings.containsKey(entry.key)) '${entry.value}: Nein',
            for (final e in einstellungen.entries)
              if ((e.key != targetCourseKey || targetCourse == null) &&
                  !groupSettings.any((setting) => setting.schluessel == e.key))
                'Einstellung ${e.key}: ${e.key == choiceOptionsKey ? choiceOptionsText(e.value) : e.value}${ungeprueft.contains(e.key) ? ' (Wirkung nicht geprüft)' : ''}',
            if (typ == 'questionnaire')
              anonymous
                  ? 'Antworten anonym (respondenttype: anonymous).'
                  : 'Antworten NICHT anonym: Bei jeder Antwort steht, von wem sie ist.',
            ?subscribes,
            ?paket?.hinweis,
            if (template case final file?) 'Vorlagendatei: ${file.key.substring(1)}',
            if (einrueckung != null) 'Einrückung: Stufe $einrueckung (gehört zum Anlegen)',
            if (map != null) ...[
              'Kartenvorlage: ${map.draft.places.length} Orte, ${map.draft.paths.length} Wege.',
              for (final place in map.draft.places)
                switch (place.activity) {
                  final link? => 'Ziel von ${place.id} → „${activityNames[link.cmid]}" (cmid ${link.cmid})',
                  null => '${place.id} ohne Ziel${place.title.isEmpty ? '' : ' (geplant: „${place.title}")'}',
                },
            ],
          ],
          vergleich: const [],
          knopf: sichtbar ? 'Sichtbar anlegen' : 'Anlegen',
          ohneEntscheidung: 'wird nichts angelegt',
          ab: sichtbar ? Bestaetigungen.mittel : Bestaetigungen.alle,
        );
      },
      aktionen: (s) => [
        Schreibaktion('${typName(typ)} „$name" anlegen', () async {
          lockUnclear = () {
            // The new activity has no state yet that aendern_status could compare.
            final datensatz = Schreibdatensatz(moodle, Formularziel.kurs(kurs));
            if (!datensatz.offen) datensatz.beginnen(const {}, const {});
            return datensatz.hinweis;
          };
          Formular aktuell;
          try {
            aktuell = await vorbereitenMitNeuanmeldung(s.abschnitt, inhalt.felder);
          } on UnclearFieldRequest catch (e) {
            sendeFehler = e;
            rethrow;
          }
          return () async {
            var erneutAngemeldet = false;
            try {
              while (true) {
                try {
                  await absenden(
                    moodle,
                    aktuell,
                    knoepfe: isCollabora ? const ['submitbutton2'] : const ['submitbutton2', 'submitbutton'],
                    aendert: {
                      ...geaenderteFelder(aktuell.form,
                          einstellungen: isGallery ? gallerySettings.keys : einstellungen.keys,
                          editoren: geschrieben.keys, name: true),
                      'visible',
                      if (isCollabora) 'format',
                      if (erwarteteKarte != null) ...['svgcode', 'placestore'],
                    },
                  );
                  return;
                } on SitzungAbgelaufen catch (abgelaufen, stack) {
                  if (erneutAngemeldet) rethrow;
                  erneutAngemeldet = true;
                  // Scheitert schon das erneute Holen, kam nachweislich nichts an:
                  // die Sitzungsmeldung weiterreichen, keine Sperre (E37).
                  try {
                    aktuell = await vorbereitenFormular(
                      s.abschnitt,
                      angehalten == null ? inhalt.felder : platzhalterFelder(inhalt.felder),
                    );
                  } on UnclearFieldRequest {
                    rethrow;
                  } catch (_) {
                    Error.throwWithStackTrace(abgelaufen, stack);
                  }
                } on SchutzPruefung catch (x, stack) {
                  if (angehalten != null) rethrow;
                  // Abgelehnt, bevor etwas gespeichert wurde: scheitert das
                  // Neuholen, bleibt die Schutzmeldung die Ursache.
                  try {
                    aktuell = await vorbereitenFormular(s.abschnitt, platzhalterFelder(inhalt.felder));
                  } on UnclearFieldRequest {
                    rethrow;
                  } catch (_) {
                    Error.throwWithStackTrace(x, stack);
                  }
                  angehalten = x;
                }
              }
            } catch (x) {
              sendeFehler = x;
              rethrow;
            }
          };
        }),
        if (einrueckung != null)
          Schreibaktion('Einrückung auf Stufe $einrueckung setzen', () async {
            final (cmid, angelegt) = await _neueAktivitaet(moodle, kurs, typ, s.vorher);
            neueCmid = cmid;
            angelegtName = angelegt;
            if (!sichtbar) moodle.selbstAngelegt.add(cmid);
            final k = await kursLesen(moodle, kurs);
            final jetzt = k.nachCmid[cmid]?.einzug;
            if (jetzt == null) {
              throw MoodleFehler('Einrückung: Aktivität $cmid in der Kursstruktur nicht gefunden.');
            }
            einzugVorher = jetzt;
            final schritte = einrueckung - jetzt;
            return () async {
              for (var i = 0; i < schritte.abs(); i++) {
                await kursAktion(moodle, kurs, schritte > 0 ? 'cm_moveright' : 'cm_moveleft', [cmid]);
              }
            };
          }),
      ],
      pruefen: (s) async {
        if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.verwerfen) {
          return const Rueckprobe();
        }
        KursStruktur? struktur;
        if (neueCmid == null) {
          if (istSammlung) {
            final neu = (await fragensammlungenLesen(moodle, kurs))
                .where((x) => !s.vorher.contains(x.cmid))
                .toList();
            if (neu.isEmpty) {
              return Rueckprobe(abweichungen: ['Die neue Fragensammlung „$name" steht nicht im Kurs']);
            }
            if (neu.length > 1) {
              return Rueckprobe(
                abweichungen: ['Mehrere neue Fragensammlungen (${neu.length}) in Kurs $kurs, nicht eindeutig zuordenbar'],
              );
            }
            neueCmid = neu.single.cmid;
            angelegtName = neu.single.name;
          } else {
            struktur = await kursLesen(moodle, kurs);
            final neu = struktur.nachCmid.values
                .where((c) => !s.vorher.contains(c.cmid) && c.modul == typ)
                .toList();
            if (neu.isEmpty) {
              return Rueckprobe(abweichungen: ['Die neue ${typName(typ)} „$name" steht nicht im Kurs']);
            }
            if (neu.length > 1) {
              return Rueckprobe(
                abweichungen: ['Mehrere neue ${typName(typ)}-Einträge (${neu.length}) in Kurs $kurs, nicht eindeutig zuordenbar'],
              );
            }
            neueCmid = neu.single.cmid;
            angelegtName = neu.single.name;
          }
          if (!sichtbar) moodle.selbstAngelegt.add(neueCmid!);
        }
        final cmid = neueCmid!;
        final g = await formularLesen(moodle, Formularziel.aktivitaet(cmid), arbeitsordner);
        gelesen = g;
        var expectedAreas = inhalt.bereiche;
        if (map != null) {
          final source = inhalt.bereiche['backgroundfile']!.entries.single;
          final file = File(p.joinAll([g.ordner, 'bereiche', 'backgroundfile', ...source.key.split('/')]));
          final stored = await file.exists() ? await file.readAsBytes() : null;
          if (stored != null && !gleicheBytes(stored, source.value)) {
            if (mapImageKept(source.value, stored)) {
              expectedAreas = {
                ...inhalt.bereiche,
                'backgroundfile': {source.key: stored},
              };
              imageNote = 'Moodle hat das gedrehte Hintergrundbild beim Hochladen aufrecht neu gespeichert.';
            } else if (const {2, 3, 4}.contains(exifOrientation(source.value))) {
              imageNote =
                  'Das Hintergrundbild hat eine EXIF-Drehung, deren Umsetzung sich nicht prüfen lässt: '
                  'das Bild in der Karte ansehen.';
            }
          }
        }
        final probe = await zuruecklesen(
          g,
          felder: geschrieben,
          dateien: inhalt.dateien,
          bereiche: isCollabora ? const {} : expectedAreas,
          einstellungen: isGallery
              ? gesetzt.where((setting) => !_galleryInteractionLabels.containsKey(setting.schluessel)).toList()
              : gesetzt,
          // Der Name immer, sonst prüfte die Probe bei einer Aktivität ohne Text und
          // Einstellungen nichts, und „verified: true" hieße 0 von 0. Ein Textfeld
          // hat keinen eigenen Namen; Moodle bildet ihn aus dem Text.
          name: typ == 'label' ? null : name,
        );
        if (template case final file?) {
          probe.pruefe(await collaboraTemplateMatches(moodle, g, file),
              'Vorlagendatei mit verlangtem Namen und Inhalt gespeichert');
        }
        if (typ == 'choicegroup') {
          probe.pruefe(
            gleicheWerte(expectedGroupChoices, wahlgruppenWerte(g.werte)),
            'Gruppenauswahl und Gruppenlimits wie verlangt',
          );
          probe.pruefe(wertIn(g.werte, 'limitanswers') == expectedLimitSetting, 'Begrenzung der Gruppenwahl');
        }
        if (isGallery) {
          for (final entry in _galleryInteractionLabels.entries) {
            final value = wertIn(g.werte, entry.key);
            if (value != null || gallerySettings.containsKey(entry.key)) {
              probe.pruefe(value == '0', '${entry.value} ausgeschaltet');
            }
          }
        }
        if (einrueckung != null) {
          final k = await kursLesen(moodle, kurs);
          struktur ??= k;
          final danach = k.nachCmid[cmid]?.einzug;
          final ok = danach == einrueckung;
          einrText = ok
              ? 'Einrückung von ${einzugVorher ?? danach} auf $einrueckung gesetzt'
              : 'Einrückung: verlangt $einrueckung, in Moodle jetzt ${danach ?? '?'} (vorher ${einzugVorher ?? '?'}). '
                  'Nicht wiederholt; die Einrückung ist mit dem Kursformat oder den Moodle-Grenzen so nicht erreichbar';
          probe.pruefe(ok, 'Einrückung');
        }
        // A question bank is not on the course page. What cannot be read is not
        // compared.
        if (!istSammlung) {
          struktur ??= await kursLesen(moodle, kurs);
          final neu = struktur.nachCmid[cmid];
          if (typ == 'learningmap' || typ == 'subcourse') {
            probe.pruefe(nameNormal(angelegtName ?? '') == nameNormal(name), 'Name in der Kursstruktur');
          }
          probe.pruefe(neu?.modul == typ, 'Modultyp in der Kursstruktur');
          // In a hidden section Moodle decides the visibility itself.
          final parent = s.struktur.nachId[s.abschnitt.elternId];
          final sectionHidden = !s.abschnitt.sichtbar || parent?.sichtbar == false;
          if (!sichtbar || !sectionHidden) {
            probe.pruefe(neu?.sichtbar == sichtbar, 'Sichtbarkeit in der Kursstruktur');
          }
          if (neu?.abschnittId != 0) {
            probe.pruefe(neu?.abschnittId == s.abschnitt.id, 'Abschnitt in der Kursstruktur');
          }
          if (g.modul != null) probe.pruefe(g.modul == typ, 'Modultyp (gelesen ${g.modul})');
          if (g.kurs != null) probe.pruefe(g.kurs == kurs, 'Kurs (gelesen ${g.kurs})');
        }
        if (typ == 'learningmap') {
          probe.pruefe(
            g.lernlandkarte != null,
            'native svgcode-/placestore-Felder zurückgelesen',
          );
          if (erwarteteKarte != null) {
            final parts = checkMapReadback(
              erwarteteKarte!,
              g.lernlandkarte?['svgcode'] as String?,
              g.lernlandkarte?['placestore'],
              draft: wertIn(g.werte, 'backgroundfile'),
            );
            for (final part in parts.entries) {
              probe.pruefe(part.value, part.key);
            }
          }
          final placestore = g.lernlandkarte?['placestore'];
          final graph = placestore is Map<String, dynamic>
              ? LearningMapGraph.fromPlacestore(placestore)
              : map == null
                  ? null
                  : LearningMapGraph.fromDraft(map.draft);
          if (graph != null) {
            mapWarnings = await checkLearningMapWarnings(moodle, graph, struktur ?? s.struktur);
          }
        }
        gleich = '${probe.gleich} von ${probe.gesamt} Prüfungen gleich.';
        return Rueckprobe(abweichungen: probe.abweichend);
      },
      meldung: (_, _) {
        if (neueCmid != null) {
          return 'Angelegt: ${typName(typ)} „${angelegtName ?? name}" in $wo, cmid $neueCmid, '
              '${sichtbar ? "SICHTBAR" : "verborgen"}.${gleich.isEmpty ? '' : ' $gleich'}';
        }
        if (sendeFehler != null && fehlerfolge(sendeFehler!) == Fehlerfolge.offenHalten) {
          return 'Ausgang unklar: ${typName(typ)} „$name" in $wo.';
        }
        return 'Nicht angelegt: ${typName(typ)} „$name" in $wo.';
      },
      nachsatz: (s) {
        if (neueCmid == null) return null;
        if (gelesen == null) {
          return [
            'Die Aktivität ist bereits angelegt (${typName(typ)}, cmid $neueCmid, '
                '${sichtbar ? 'SICHTBAR' : 'verborgen'}). Nicht erneut anlegen; mit aktivitaet_lesen nachsehen.',
            if (einrText != null) '$einrText.',
          ].join('\n');
        }
        return [
          if (istSammlung && s.abschnitt.nummer != 0)
            'Hinweis: Moodle legt Fragensammlungen nur im allgemeinen Abschnitt an; '
                'der gewünschte Abschnitt „${s.abschnitt.titel}" wurde nicht verwendet.',
          if (geschrieben.isNotEmpty ||
              inhalt.dateien.isNotEmpty ||
              inhalt.bereiche.isNotEmpty)
            'Geschrieben: ${[if (geschrieben.isNotEmpty) geschrieben.keys.map((k) => '$k.html').join(", "), if (inhalt.dateien.isNotEmpty) 'Dateien: ${inhalt.dateien.keys.join(", ")}', if (inhalt.bereiche.isNotEmpty) 'Dateibereiche: ${inhalt.bereiche.entries.map((b) => '${b.key} (${b.value.length})').join(", ")}'].join('; ')}.',
          if (gesetzt.isNotEmpty)
            'Einstellungen: ${gesetzt.map((x) => '${x.label}: ${x.nachher}').join("; ")}.',
          ?wirkungsHinweis(typ, gesetzt),
          ?limitHinweis,
          ?subscriptionNote,
          ?paket?.nichtGeprueft,
          if (isCollabora) 'Ob Collabora das Dokument öffnet, ist nicht geprüft.',
          ?imageNote,
          if (mapWarnings.isNotEmpty) 'Hinweise zur Lernlandkarte:\n- ${mapWarnings.join('\n- ')}',
          if (einrText != null) '$einrText.',
          'Einstellungen jetzt:',
          wichtigeText(gelesen!),
          'Zurückgelesen nach: ${gelesen!.ordner}',
        ].join('\n');
      },
    ),
  );
  if (angehalten == null) return (ergebnis.text, neueCmid, ergebnis.verified);
  if (ergebnis.sperrhinweis != null) {
    return (
      '${ergebnis.text}\nMIT PLATZHALTER: Der Schutzdienst vor Moodle hat das Anlegen mit diesem Inhalt '
      'angehalten; versucht wurde es mit „Inhalt folgt.".',
      neueCmid,
      false,
    );
  }
  if (neueCmid == null) return (ergebnis.text, null, false);
  final (bericht, ok) = await inhaltUebergebenMitErgebnis(
    moodle,
    freigaben,
    ziel: Formularziel.aktivitaet(neueCmid!),
    felder: inhalt.felder,
    arbeitsordner: arbeitsordner,
    fehler: angehalten!,
    angelegt: ergebnis.text,
  );
  return (bericht, neueCmid, ok && ergebnis.verified);
}
