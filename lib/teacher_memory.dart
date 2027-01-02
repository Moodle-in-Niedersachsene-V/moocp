// What moocp remembers about the teacher across all courses and profiles (E54):
// the consent, subjects, programmes, the usual way of working and the operator
// lists. One local file outside the working folder. No Flutter: the tools
// `lehrkraft_lesen` and `lehrkraft_merken` and the settings both use it.
//
// All file access is synchronous, so that one change (read, apply, write, read
// back) never interleaves with another one of this app: neither two AI sessions
// nor the open settings overwrite each other.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'einrichtung/school_selection.dart';
import 'einstellungen_ort.dart';
import 'plattform/datei_rechte.dart';

/// Whether the teacher lets moocp remember something. The stored values are the
/// ones of the tool interface.
enum MemoryConsent { ungefragt, ja, nein }

const maxSubjects = 20;
const maxSubjectLength = 60;
const maxPrograms = 20;
const maxProgramLength = 80;
const maxWorkStyleLength = 500;
const maxOperatorLists = 30;
const maxSourceLength = 300;
const maxAsOfLength = 40;
const maxOperatorTextLength = 20000;

/// The school types an operator list can belong to.
bool isListSchoolType(String id) => schoolTypeNames.containsKey(id) || id == otherAnswer;

/// A value or the file does not have the allowed form. The message names the
/// field and the limit, never a value: it ends up in the log (E11).
class TeacherMemoryException implements Exception {
  const TeacherMemoryException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The stored file cannot be read. It is left as it is.
class TeacherMemoryDamaged extends TeacherMemoryException {
  const TeacherMemoryDamaged(super.message);
}

final _controls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');

/// One line without control characters and repeated blanks.
String _line(String value) => value.replaceAll(_controls, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

String _limited(String value, int max, String field) {
  if (value.length > max) throw TeacherMemoryException('$field ist zu lang (höchstens $max Zeichen).');
  return value;
}

/// The entries of a list field: one line each, without empty and double ones.
List<String> cleanEntries(Iterable<String> values, {required int maxCount, required int maxLength, required String field}) {
  final seen = <String>{};
  final result = [
    for (final value in values.map(_line))
      if (value.isNotEmpty && seen.add(value.toLowerCase())) _limited(value, maxLength, field),
  ];
  if (result.length > maxCount) throw TeacherMemoryException('$field: höchstens $maxCount Einträge.');
  return List.unmodifiable(result);
}

/// An operator list the teacher gave, for one subject and school type.
class OperatorList {
  const OperatorList._(this.subject, this.schoolType, this.source, this.asOf, this.text);

  factory OperatorList({
    required String subject,
    required String schoolType,
    required String source,
    required String asOf,
    required String text,
  }) {
    String required(String value, int max, String field) {
      if (value.isEmpty) throw TeacherMemoryException('$field fehlt.');
      return _limited(value, max, field);
    }

    if (!isListSchoolType(schoolType)) {
      throw const TeacherMemoryException('schulform ist keine bekannte Schulform.');
    }
    return OperatorList._(
      required(_line(subject), maxSubjectLength, 'fach'),
      schoolType,
      required(_line(source), maxSourceLength, 'quelle'),
      required(_line(asOf), maxAsOfLength, 'stand'),
      required(text.replaceAll('\r\n', '\n').replaceAll(_controls, ' ').trim(), maxOperatorTextLength, 'text'),
    );
  }

  final String subject;
  final String schoolType;
  final String source;
  final String asOf;
  final String text;

  /// Whether this is the list of [otherSubject] and [otherSchoolType].
  bool isFor(String otherSubject, String otherSchoolType) =>
      schoolType == otherSchoolType && subject.toLowerCase() == _line(otherSubject).toLowerCase();

  Map<String, Object?> toJson() =>
      {'subject': subject, 'schoolType': schoolType, 'source': source, 'asOf': asOf, 'text': text};
}

class TeacherMemory {
  const TeacherMemory({
    this.consent = MemoryConsent.ungefragt,
    this.subjects = const [],
    this.programs = const [],
    this.workStyle = '',
    this.operatorLists = const [],
  });

  final MemoryConsent consent;
  final List<String> subjects;

  /// Bildungsgänge or occupations.
  final List<String> programs;
  final String workStyle;
  final List<OperatorList> operatorLists;

  /// Whether something besides the consent is stored.
  bool get hasContent => subjects.isNotEmpty || programs.isNotEmpty || workStyle.isNotEmpty || operatorLists.isNotEmpty;

  OperatorList? operatorList(String subject, String schoolType) {
    for (final list in operatorLists) {
      if (list.isFor(subject, schoolType)) return list;
    }
    return null;
  }

  TeacherMemory withConsent(MemoryConsent value) => TeacherMemory(
    consent: value,
    subjects: subjects,
    programs: programs,
    workStyle: workStyle,
    operatorLists: operatorLists,
  );

  /// Replaces only the fields that are given; an empty value clears its field.
  TeacherMemory withDetails({List<String>? subjects, List<String>? programs, String? workStyle}) => TeacherMemory(
    consent: consent,
    subjects: subjects == null
        ? this.subjects
        : cleanEntries(subjects, maxCount: maxSubjects, maxLength: maxSubjectLength, field: 'faecher'),
    programs: programs == null
        ? this.programs
        : cleanEntries(programs, maxCount: maxPrograms, maxLength: maxProgramLength, field: 'bildungsgaenge'),
    workStyle: workStyle == null ? this.workStyle : _limited(_line(workStyle), maxWorkStyleLength, 'arbeitsweise'),
    operatorLists: operatorLists,
  );

  /// Adds [list] or replaces the one with the same subject and school type.
  TeacherMemory withOperatorList(OperatorList list) {
    final lists = [
      for (final old in operatorLists)
        if (old.isFor(list.subject, list.schoolType)) list else old,
      if (operatorList(list.subject, list.schoolType) == null) list,
    ];
    if (lists.length > maxOperatorLists) {
      throw const TeacherMemoryException('Höchstens $maxOperatorLists Operatorenlisten; erst eine löschen.');
    }
    return _withLists(lists);
  }

  TeacherMemory withoutOperatorList(String subject, String schoolType) =>
      _withLists([for (final l in operatorLists) if (!l.isFor(subject, schoolType)) l]);

  /// Everything remembered is gone; the consent stays as the teacher gave it.
  TeacherMemory cleared() => TeacherMemory(consent: consent);

  TeacherMemory _withLists(List<OperatorList> lists) => TeacherMemory(
    consent: consent,
    subjects: subjects,
    programs: programs,
    workStyle: workStyle,
    operatorLists: List.unmodifiable(lists),
  );

  String encode() => const JsonEncoder.withIndent('  ').convert({
    'version': 1,
    'consent': consent.name,
    'subjects': subjects,
    'programs': programs,
    'workStyle': workStyle,
    'operatorLists': [for (final l in operatorLists) l.toJson()],
  });

  /// Reads what [encode] wrote and checks its form.
  static TeacherMemory decode(String content) {
    const damaged = TeacherMemoryDamaged('Die Datei mit den gemerkten Angaben ist beschädigt.');
    try {
      final json = jsonDecode(content);
      if (json is! Map || json['version'] != 1) throw damaged;
      List<String> strings(Object? x) => x is List ? x.cast<String>().toList() : throw damaged;
      final lists = json['operatorLists'];
      if (lists is! List) throw damaged;
      var memory = TeacherMemory(consent: MemoryConsent.values.byName(json['consent'] as String)).withDetails(
        subjects: strings(json['subjects']),
        programs: strings(json['programs']),
        workStyle: json['workStyle'] as String,
      );
      for (final l in lists) {
        if (l is! Map) throw damaged;
        memory = memory.withOperatorList(
          OperatorList(
            subject: l['subject'] as String,
            schoolType: l['schoolType'] as String,
            source: l['source'] as String,
            asOf: l['asOf'] as String,
            text: l['text'] as String,
          ),
        );
      }
      return memory;
    } on TeacherMemoryException {
      throw damaged;
    } on FormatException {
      throw damaged;
    } on ArgumentError {
      throw damaged;
    } on TypeError {
      throw damaged;
    }
  }
}

/// The file behind [TeacherMemory].
class TeacherMemoryStore {
  TeacherMemoryStore(this.file);

  /// The store of this app, one for all profiles. It lies in the settings
  /// folder, so a second instance (E27) has its own.
  factory TeacherMemoryStore.standard() {
    final path = p.join(einstellungenOrdner, 'teacher-memory.json');
    return _standard[path] ??= TeacherMemoryStore(File(path));
  }

  static final _standard = <String, TeacherMemoryStore>{};

  final File file;
  final _listeners = <void Function()>[];

  /// [listener] is called after every change through this store.
  void addListener(void Function() listener) => _listeners.add(listener);
  void removeListener(void Function() listener) => _listeners.remove(listener);

  /// The stored state; without a file an empty one.
  TeacherMemory read() {
    try {
      if (!file.existsSync()) return const TeacherMemory();
      return TeacherMemory.decode(file.readAsStringSync());
    } on FileSystemException {
      throw const TeacherMemoryDamaged('Die Datei mit den gemerkten Angaben lässt sich nicht lesen.');
    }
  }

  /// Applies [change] to the stored state, writes the result and reads it back.
  /// A damaged file is not overwritten: [read] throws before anything happens.
  TeacherMemory update(TeacherMemory Function(TeacherMemory current) change) {
    final wanted = change(read()).encode();
    final temp = File('${file.path}.tmp');
    try {
      file.parent.createSync(recursive: true);
      temp.writeAsStringSync(wanted, flush: true);
      if (!Platform.isWindows) dateiPrivat(temp.path);
      temp.renameSync(file.path);
    } on FileSystemException {
      throw const TeacherMemoryException('Die Angaben ließen sich nicht speichern.');
    }
    final stored = read();
    if (stored.encode() != wanted) {
      throw const TeacherMemoryException('Gespeichert, aber beim Zurücklesen steht etwas anderes in der Datei.');
    }
    _notify();
    return stored;
  }

  /// Removes the file, also a damaged one. Only on the teacher's word.
  void discard() {
    try {
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException {
      throw const TeacherMemoryException('Die Datei ließ sich nicht löschen.');
    }
    _notify();
  }

  void _notify() {
    for (final listener in [..._listeners]) {
      listener();
    }
  }
}
