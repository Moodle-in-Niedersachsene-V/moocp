// Vorprüfungen, Block- und Sichtbarkeitsplanung sowie Freigabetexte für
// Änderungen an Fortschrittslisten (mod_checklist).

import '../moodle_antwort.dart';
import 'modell.dart';

/// Die Art, die ein neuer Eintrag bekommen soll (`zustand`), oder null für
/// die Vorgabe. Unbekanntes bricht ab, bevor gefragt wird.
String? neuerZustand(Map<String, Object?> a) {
  final z = a['zustand'];
  if (z == null) return null;
  if (z is! String || !const {'pflicht', 'optional', 'ueberschrift'}.contains(z)) {
    throw MoodleFehler('zustand „$z" gibt es nicht. Möglich: pflicht, optional, ueberschrift.');
  }
  return z;
}

/// Ein Block ist ein Eintrag samt allen unmittelbar folgenden tiefer
/// eingerückten Einträgen.
({int start, int ende}) _blockBereich(List<Eintrag> l, int index) {
  final tiefe = l[index].tiefe;
  var ende = index;
  while (ende + 1 < l.length && l[ende + 1].tiefe > tiefe) {
    ende++;
  }
  return (start: index, ende: ende);
}

typedef BlockZug = ({
  List<int> blockIds,
  String richtung,
  int schritte,
  List<int> sollIds,
});

/// Plant eine Blockverschiebung (`vor` oder `nach`) auf der aktuellen Liste.
/// `nach` setzt den Block hinter den gesamten Zielblock, damit kein Block
/// zerrissen wird.
BlockZug blockPlanen(List<Eintrag> l, Map<String, Object?> a) {
  final hatVor = a.containsKey('vor') && a['vor'] != null;
  final hatNach = a.containsKey('nach') && a['nach'] != null;
  if (hatVor == hatNach) {
    throw MoodleFehler('block_verschieben braucht genau eines von vor oder nach.');
  }
  final start = l.indexWhere((e) => '${e.id}' == '${a['eintrag']}');
  if (start < 0) throw MoodleFehler('Eintrag ${a['eintrag']} gibt es nicht.');
  final block = _blockBereich(l, start);
  final zielWert = hatVor ? a['vor'] : a['nach'];
  final zielIndex = l.indexWhere((e) => '${e.id}' == '$zielWert');
  if (zielIndex < 0) throw MoodleFehler('Zieleintrag $zielWert gibt es nicht.');
  if (zielIndex >= block.start && zielIndex <= block.ende) {
    throw MoodleFehler('Zieleintrag $zielWert liegt innerhalb des verschobenen Blocks.');
  }
  final ids = [for (final e in l) e.id];
  final blockIds = ids.sublist(block.start, block.ende + 1);
  final String richtung;
  final int schritte;
  if (hatVor) {
    if (zielIndex < block.start) {
      richtung = 'hoch';
      schritte = block.start - zielIndex;
    } else {
      richtung = 'runter';
      schritte = zielIndex - 1 - block.ende;
    }
  } else {
    final zielBlock = _blockBereich(l, zielIndex);
    if (zielBlock.ende < block.start) {
      richtung = 'hoch';
      schritte = block.start - (zielBlock.ende + 1);
    } else {
      richtung = 'runter';
      schritte = zielBlock.ende - block.ende;
    }
  }
  final sollIds = [...ids];
  final neuStart = schritte == 0
      ? block.start
      : (richtung == 'hoch' ? block.start - schritte : block.start + schritte);
  if (schritte > 0) {
    sollIds.removeRange(block.start, block.ende + 1);
    sollIds.insertAll(neuStart, blockIds);
    final nachId = {for (final e in l) e.id: e};
    final kopf = nachId[blockIds.first]!;
    if (neuStart == 0 && kopf.tiefe > 0) {
      throw MoodleFehler('Block „${kopf.text}" (Tiefe ${kopf.tiefe}) kann nicht an den Anfang der Liste verschoben werden.');
    }
    if (neuStart > 0) {
      final vor = nachId[sollIds[neuStart - 1]]!;
      if (kopf.tiefe > vor.tiefe + 1) {
        throw MoodleFehler(
          'Block „${kopf.text}" (Tiefe ${kopf.tiefe}) wäre mehr als eine Stufe tiefer als der neue Vorgänger „${vor.text}" (Tiefe ${vor.tiefe}).',
        );
      }
    }
    final nachBlock = neuStart + blockIds.length;
    if (nachBlock < sollIds.length) {
      final dahinter = nachId[sollIds[nachBlock]]!;
      if (dahinter.tiefe > kopf.tiefe) {
        throw MoodleFehler(
          'Verschieben würde einen fremden Block zerreißen: „${dahinter.text}" (Tiefe ${dahinter.tiefe}) läge danach unter „${kopf.text}" (Tiefe ${kopf.tiefe}).',
        );
      }
    }
  }
  return (blockIds: blockIds, richtung: richtung, schritte: schritte, sollIds: sollIds);
}

/// Was sich an einem aus einer Aktivität übernommenen Eintrag ändern lässt:
/// ausblenden, einblenden, pflicht, optional. Alles andere weist Moodle ab oder
/// würde die Verknüpfung zur Aktivität lösen.
void uebernommenPruefen(Eintrag e, String art) {
  if (!e.uebernommen) return;
  final name = 'Eintrag ${e.id} („${e.text}")';
  switch (art) {
    case 'pflicht' || 'optional':
      if (e.sicht == sichtDurchMoodle) {
        throw MoodleFehler('$name ist ausgeblendet, weil die Aktivität in Moodle verborgen ist; '
            'daran ändert moocp hier nichts.');
      }
      if (e.zustand == '?') {
        throw MoodleFehler('Bei $name ließ sich nicht erkennen, ob er Pflicht oder optional ist.');
      }
      if (e.zustand == art) return;
      if (e.zustand == 'ueberschrift') {
        throw MoodleFehler('$name ist eine Überschrift aus dem Kurs und bleibt eine Überschrift.');
      }
      if (e.zustand == 'pflicht' && e.sicht != sichtSichtbar) {
        throw MoodleFehler('$name ist ausgeblendet; Moodle bietet dort keinen Wechsel an. '
            'Erst einblenden (art einblenden), dann optional setzen.');
      }
    case 'loeschen':
      throw MoodleFehler('$name stammt aus einer Kursaktivität und lässt sich nicht löschen. '
          'Aus der Liste nehmen geht mit art ausblenden; die Aktivität im Kurs bleibt dabei unverändert.');
    default:
      throw MoodleFehler('$name stammt aus einer Kursaktivität. Für solche Einträge gibt es nur ausblenden, '
          'einblenden, pflicht und optional.');
  }
}

typedef SichtPlan = ({
  List<int> senden,
  Map<int, String> soll,
  List<Eintrag> gewaehlt,
  List<Eintrag> mitbetroffen,
});

/// Plant ausblenden oder einblenden gebündelt: Moodle schaltet je Nummer um, und
/// eine Überschrift nimmt die Einträge bis zur nächsten Überschrift mit. Steht sie
/// schon im Ziel, werden ihre abweichenden Einträge einzeln gesendet. Es wird
/// nur gesendet, was vom Ziel abweicht -- in der Reihenfolge der Liste, wie
/// Moodle sie abarbeitet --, und der erwartete Stand jedes Eintrags nachgerechnet.
SichtPlan sichtPlanen(List<Eintrag> l, Map<String, Object?> a) {
  final ausblenden = a['art'] == 'ausblenden';
  final roh = a['eintraege'] ?? a['eintrag'];
  final nummern = roh is List ? roh : [roh];
  if (roh == null || nummern.isEmpty) throw MoodleFehler('${a['art']} braucht eintraege: die Nummern der Einträge.');
  final gewaehlt = <Eintrag>[];
  for (final n in nummern) {
    final e = l.where((x) => '${x.id}' == '$n').firstOrNull ?? (throw MoodleFehler('Eintrag $n gibt es nicht.'));
    if (gewaehlt.contains(e)) continue;
    if (!e.uebernommen) {
      throw MoodleFehler('Eintrag ${e.id} („${e.text}") ist ein eigener Eintrag der Liste; '
          'ausblenden gibt es nur für Einträge aus Kursaktivitäten. Eigene Einträge löscht art loeschen.');
    }
    if (e.sicht == sichtDurchMoodle) {
      throw MoodleFehler('Eintrag ${e.id} („${e.text}") ist ausgeblendet, weil die Aktivität in Moodle verborgen ist; '
          'daran ändert moocp hier nichts.');
    }
    if (e.sicht == sichtUnbekannt) {
      throw MoodleFehler('Bei Eintrag ${e.id} („${e.text}") ließ sich nicht erkennen, ob er ausgeblendet ist.');
    }
    gewaehlt.add(e);
  }
  final ziel = ausblenden ? sichtAusgeblendet : sichtSichtbar;
  final soll = {for (final e in l) e.id: e.sicht ?? ''};
  final senden = <int>[];
  for (final e in l.where(gewaehlt.contains)) {
    final umschalten = soll[e.id] != ziel;
    if (umschalten) {
      soll[e.id] = ziel;
      senden.add(e.id);
    }
    if (e.zustand != 'ueberschrift') continue;
    for (final x in l.skipWhile((y) => y != e).skip(1)) {
      if (x.zustand == 'ueberschrift') break;
      if (!x.uebernommen || soll[x.id] != (ausblenden ? sichtSichtbar : sichtAusgeblendet)) continue;
      soll[x.id] = ziel;
      // Ohne Umschalten der Überschrift nimmt Moodle nichts mit.
      if (!umschalten) senden.add(x.id);
    }
  }
  final mitbetroffen = [
    for (final e in l)
      if (e.uebernommen && soll[e.id] != e.sicht && !gewaehlt.contains(e)) e,
  ];
  return (senden: senden, soll: soll, gewaehlt: gewaehlt, mitbetroffen: mitbetroffen);
}

/// Der Stand der Liste, den ein Plan erwartet.
List<Eintrag> sichtErwartet(List<Eintrag> l, SichtPlan plan) => [
      for (final e in l) e.uebernommen ? e.mit(sicht: plan.soll[e.id] ?? e.sicht ?? sichtUnbekannt) : e,
    ];

/// Der Stand, den die folgende Aktion desselben Aufrufs vorfindet -- soweit er
/// Freigabetext und Vorprüfungen berührt: Sichtbarkeit, Art und Löschen.
List<Eintrag> vorschau(List<Eintrag> l, Map<String, Object?> a) {
  bool ziel(Eintrag e) => '${e.id}' == '${a['eintrag']}';
  return switch (a['art']) {
    'ausblenden' || 'einblenden' => sichtErwartet(l, sichtPlanen(l, a)),
    final String art when art == 'pflicht' || art == 'optional' || art == 'ueberschrift' => [
        for (final e in l) ziel(e) ? e.mit(zustand: art) : e,
      ],
    'loeschen' => [
        for (final e in l)
          if (!ziel(e)) e,
      ],
    _ => l,
  };
}

String sichtPunkt(List<Eintrag> l, Map<String, Object?> a) {
  final plan = sichtPlanen(l, a);
  final ausblenden = a['art'] == 'ausblenden';
  String namen(Iterable<Eintrag> es) => es.map((e) => '„${e.text}"').join(', ');
  return [
    '${ausblenden ? 'Aus der Liste ausblenden' : 'In der Liste einblenden'}: ${namen(plan.gewaehlt)} '
        '(die Aktivitäten im Kurs und ihre Abschlussverknüpfung bleiben unverändert)',
    if (plan.mitbetroffen.isNotEmpty)
      'Mitbetroffen, weil eine Überschrift ihre Einträge mitnimmt: ${namen(plan.mitbetroffen)}',
    if (plan.senden.isEmpty) 'Schon so: nichts zu ändern',
    'Moodle berechnet danach die Wertung der Liste neu',
  ].join('\n  ');
}

void aenderbarPruefen(Eintrag alt) {
  uebernommenPruefen(alt, 'aendern');
  if (alt.hatKurslink || alt.hatGruppierung) {
    throw MoodleFehler(
      'Eintrag ${alt.id} („${alt.text}") hat eine Kursverknüpfung oder Gruppierung; '
      'Ändern über moocp wird abgelehnt, damit diese Einstellung und der Lernfortschritt erhalten bleiben.',
    );
  }
}

String aendernText(Eintrag alt, Map<String, Object?> a) {
  if (!a.containsKey('text') || a['text'] == null) return alt.text;
  final t = a['text'];
  if (t is! String || t.trim().isEmpty) {
    throw MoodleFehler('text darf beim Ändern nicht leer sein.');
  }
  return t;
}

String aendernPunkt(Eintrag alt, Map<String, Object?> a) {
  aenderbarPruefen(alt);
  final altName = alt.text;
  final teile = <String>[];
  if (a.containsKey('text') && a['text'] != null) {
    final t = a['text'];
    if (t is! String || t.trim().isEmpty) {
      throw MoodleFehler('text darf beim Ändern nicht leer sein.');
    }
    teile.add('wird „$t"');
  }
  if (a.containsKey('faellig')) {
    final d = faelligPruefen(a['faellig']);
    teile.add(d == null ? 'Fälligkeitsdatum entfernen' : 'fällig ${d.iso}');
  }
  if (a.containsKey('link')) {
    final link = '${a['link'] ?? ''}'.trim();
    teile.add(link.isEmpty ? 'Link entfernen' : 'Link $link');
  }
  return teile.isEmpty ? '„$altName" unverändert' : '„$altName": ${teile.join(', ')}';
}
