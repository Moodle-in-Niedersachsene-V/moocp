// Positivliste, Bereich Buch (E3).
import '../browserliste.dart' show istZahl;
import 'erlaubt.dart';

final List<Erlaubt> buchRegeln = List.unmodifiable([
  Erlaubt(
    'GET',
    r'^/mod/book/tool/print/index\.php$',
    'Buch: alle Kapitel mit chapterid',
    parameter: (q) => q.length == 1 && istZahl(q['id']),
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/mod/book/view\.php$',
    'Buch: Inhaltsverzeichnis und Kapitel',
    parameter: (q) =>
        nurSchluessel(q, {'id', 'chapterid'}) &&
        istZahl(q['id']) &&
        (q['chapterid'] == null || istZahl(q['chapterid'])),
    lesend: true,
  ),
  Erlaubt(
    'GET',
    r'^/mod/book/edit\.php$',
    'Buchkapitel: Formular',
    parameter: (q) =>
        nurSchluessel(q, {'cmid', 'id', 'pagenum', 'subchapter'}) &&
        istZahl(q['cmid']) &&
        (istZahl(q['id']) || istZahl(q['pagenum'])),
    lesend: true,
  ),
  Erlaubt(
    'POST',
    r'^/mod/book/edit\.php$',
    'Buchkapitel speichern',
    parameter: (q) => q.isEmpty,
    formular: (f) =>
        istZahl(wertIn(f, 'cmid')) &&
        wertIn(f, '_qf__book_chapter_edit_form') != null,
  ),
  Erlaubt(
    'GET',
    r'^/mod/book/delete\.php$',
    'Buchkapitel löschen',
    parameter: (q) =>
        q.length == 4 &&
        istZahl(q['id']) &&
        istZahl(q['chapterid']) &&
        q['confirm'] == '1' &&
        istGesetzt(q['sesskey']),
  ),
  Erlaubt(
    'GET',
    r'^/mod/book/move\.php$',
    'Buchkapitel einen Schritt verschieben',
    parameter: (q) =>
        q.length == 4 &&
        istZahl(q['id']) &&
        istZahl(q['chapterid']) &&
        (q['up'] == '0' || q['up'] == '1') &&
        istGesetzt(q['sesskey']),
  ),
  Erlaubt(
    'GET',
    r'^/mod/book/show\.php$',
    'Buchkapitel verbergen oder zeigen',
    parameter: (q) => q.length == 3 && istZahl(q['id']) && istZahl(q['chapterid']) && istGesetzt(q['sesskey']),
  ),
]);
