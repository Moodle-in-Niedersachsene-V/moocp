// The avatars the teacher keeps in moocp for script templates of plugins (E51):
// several named pictures, app-wide, in `avatare.json` next to the settings.
// The AI only ever learns their names.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../einstellungen_ort.dart';
import 'avatar_image.dart';

const int maxAvatars = 20;
const int maxAvatarName = 40;

final _controlCharacters = RegExp('[\\x00-\\x1f\\x7f-\\x9f\\u200b-\\u200f\\u2028-\\u202e\\u2066-\\u2069\\ufeff]');

class Avatar {
  const Avatar(this.name, this.png);
  final String name;
  final Uint8List png;

  String get dataUri => 'data:image/png;base64,${base64Encode(png)}';
}

class AvatarStore extends ChangeNotifier {
  AvatarStore(this.file);

  /// The one store of the app.
  static final AvatarStore app = AvatarStore(File(p.join(einstellungenOrdner, 'avatare.json')));

  final File file;
  List<Avatar>? _avatars;

  /// In the order of their names; a missing or broken file is an empty list.
  List<Avatar> get avatars => List.unmodifiable(_avatars ??= _load());

  List<String> get names => [for (final a in avatars) a.name];

  /// Null if there is no avatar of exactly this name.
  String? dataUri(String name) => avatars.where((a) => a.name == name).firstOrNull?.dataUri;

  List<Avatar> _load() {
    try {
      if (!file.existsSync()) return [];
      final j = jsonDecode(file.readAsStringSync()) as Map;
      return _sorted([
        for (final e in j['avatars'] as List) Avatar('${e['name']}', base64Decode('${e['png']}')),
      ]);
    } catch (_) {
      return [];
    }
  }

  static List<Avatar> _sorted(List<Avatar> list) =>
      list..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// Why [name] will not do for a new avatar or for renaming [current]; null if
  /// it is fine.
  String? nameError(String name, {String? current}) {
    final n = name.trim();
    if (n.isEmpty) return 'Bitte einen Namen eintragen.';
    if (n.length > maxAvatarName) return 'Höchstens $maxAvatarName Zeichen.';
    if (_controlCharacters.hasMatch(n)) return 'Der Name enthält Steuerzeichen.';
    if (avatars.any((a) => a.name != current && a.name.toLowerCase() == n.toLowerCase())) {
      return 'Diesen Namen gibt es schon.';
    }
    return null;
  }

  /// Adds an avatar; throws [AvatarRejected] or [FileSystemException].
  Future<void> add(String name, List<int> bytes) async {
    final png = await prepareAvatar(bytes);
    if (avatars.length >= maxAvatars) throw const AvatarRejected('Höchstens $maxAvatars Avatare.');
    _check(name);
    _save([...avatars, Avatar(name.trim(), png)]);
  }

  Future<void> replaceImage(String name, List<int> bytes) async {
    final png = await prepareAvatar(bytes);
    _save([for (final a in avatars) a.name == name ? Avatar(name, png) : a]);
  }

  void rename(String name, String newName) {
    _check(newName, current: name);
    _save([for (final a in avatars) a.name == name ? Avatar(newName.trim(), a.png) : a]);
  }

  void remove(String name) => _save([for (final a in avatars) if (a.name != name) a]);

  void _check(String name, {String? current}) {
    if (nameError(name, current: current) case final error?) throw AvatarRejected(error);
  }

  void _save(List<Avatar> list) {
    final next = _sorted(list);
    file.parent.createSync(recursive: true);
    final temp = File('${file.path}.tmp');
    temp.writeAsStringSync(
      jsonEncode({
        'avatars': [for (final a in next) {'name': a.name, 'png': base64Encode(a.png)}],
      }),
      flush: true,
    );
    temp.renameSync(file.path);
    _avatars = next;
    notifyListeners();
  }
}
