import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'browser_native.dart' if (dart.library.js_interop) 'browser_web.dart';

enum Network { wifi, mobile, none }

/// Pour les textes : dans un navigateur, l'appareil est parfois un ordinateur.
const onThisDevice = kIsWeb ? 'sur cet appareil' : 'sur le téléphone';
const ofThisDevice = kIsWeb ? 'de cet appareil' : 'du téléphone';

/// Un fichier choisi, copié dans le dossier temporaire de l'application.
typedef PickedFile = ({String path, String name, int size});

/// Un rappel que le téléphone affichera à `at`, ou plus tard s'il était éteint,
/// mais jamais après `until`. Le toucher ouvre `route`.
typedef Reminder = ({
  DateTime at,
  DateTime until,
  String title,
  String text,
  String route,
});

/// Un audio du téléphone, tel qu'Android le connaît.
class PhoneAudio {
  const PhoneAudio({
    required this.address,
    required this.title,
    required this.name,
    required this.length,
    required this.size,
    this.details = '',
  });

  final String address;
  final String title;

  /// L'artiste, sinon le dossier.
  final String details;
  final String name;
  final Duration length;
  final int size;

  bool get usable =>
      const {'mp3', 'm4a', 'wav'}.contains(name.split('.').last.toLowerCase());
}

/// Ce que l'application demande au téléphone (voir DevicePlugin.kt).
/// Les tests le remplacent par un faux.
class Device {
  const Device();

  static const _space = MethodChannel('authentic_sounds/space');
  static const _pdf = MethodChannel('authentic_sounds/pdf');
  static const _app = MethodChannel('authentic_sounds/app');
  static const _network = EventChannel('authentic_sounds/network');

  /// Un navigateur n'ouvre pas les dossiers de l'appareil : ni partitions, ni
  /// ajouts, ni rappels.
  bool get canStore => !kIsWeb;

  /// Les chants, eux, se gardent partout pour écouter sans Internet.
  bool get canKeep => canStore || kIsWeb;

  /// Le réseau actuel tout de suite, puis chaque changement.
  Stream<Network> get network => kIsWeb
      ? browserNetwork()
      : _network.receiveBroadcastStream().map(
          (name) => Network.values.byName(name as String),
        );

  /// Octets libres sur le téléphone.
  Future<int> freeSpace() async =>
      kIsWeb ? await browserSpace() : (await _space.invokeMethod<int>('free'))!;

  /// Nombre de pages d'un PDF, lu par Android lui-même.
  Future<int> pdfPages(String path) async =>
      (await _pdf.invokeMethod<int>('pages', {'path': path}))!;

  /// Une page dessinée à cette largeur, en JPEG.
  Future<Uint8List> pdfPicture(String path, int page, int width) async =>
      (await _pdf.invokeMethod<Uint8List>('picture', {
        'path': path,
        'page': page,
        'width': width,
      }))!;

  /// Copie un fichier dans les Téléchargements du téléphone. Faux si cet
  /// Android, trop ancien, a ouvert le partage à la place.
  Future<bool> save(String path, String name, String mime) async => (await _pdf
      .invokeMethod<bool>('save', {'path': path, 'name': name, 'mime': mime}))!;

  /// Laisse choisir des fichiers dans le téléphone. Vide si on renonce.
  Future<List<PickedFile>> pick(List<String> mimes, {bool many = false}) async {
    final found = await _app.invokeListMethod<Map<Object?, Object?>>('pick', {
      'mimes': mimes,
      'many': many,
    });
    return [...?found?.map(_picked)];
  }

  static PickedFile _picked(Map<Object?, Object?> file) => (
    path: file['path']! as String,
    name: file['name']! as String,
    size: file['size']! as int,
  );

  /// Les audios du téléphone, les plus récents d'abord. Rien si la personne n'a
  /// pas donné l'accès ; `ask` : Android le lui demande.
  Future<List<PhoneAudio>?> audios({bool ask = true}) async {
    final found = await _app.invokeListMethod<Map<Object?, Object?>>('audios', {
      'ask': ask,
    });
    return found?.map((audio) {
      final name = audio['name'] as String? ?? '';
      final title = audio['title'] as String?;
      return PhoneAudio(
        address: audio['address']! as String,
        title: title == null || title.isEmpty ? name : title,
        name: name,
        details: audio['artist'] as String? ?? audio['folder'] as String? ?? '',
        length: Duration(milliseconds: audio['length']! as int),
        size: audio['size']! as int,
      );
    }).toList();
  }

  /// Copie un audio du téléphone dans le dossier temporaire.
  Future<PickedFile> copyAudio(PhoneAudio audio) async => _picked(
    (await _app.invokeListMethod<Map<Object?, Object?>>('copy', {
      'address': audio.address,
    }))!.single,
  );

  /// Remplace tous les rappels du téléphone.
  Future<void> remind(List<Reminder> reminders) =>
      _app.invokeMethod<void>('remind', {
        'reminders': jsonEncode([
          for (final reminder in reminders)
            {
              'at': reminder.at.millisecondsSinceEpoch,
              'until': reminder.until.millisecondsSinceEpoch,
              'title': reminder.title,
              'text': reminder.text,
              'route': reminder.route,
            },
        ]),
      });

  /// Demande le droit d'afficher les rappels, s'il manque.
  Future<void> allowReminders() => _app.invokeMethod<void>('allow');

  /// La page du rappel qu'on vient de toucher, une seule fois.
  Future<String?> openedReminder() => _app.invokeMethod<String>('opened');

  /// Prévient quand un rappel est touché, application déjà ouverte.
  void onReminder(void Function() opened) =>
      _app.setMethodCallHandler((_) async => opened());

  /// La page de l'application dans les réglages d'Android.
  Future<void> openSettings() => _app.invokeMethod<void>('settings');

  /// La version installée. `build` augmente à chaque version publiée.
  Future<({String name, int build})> version() async {
    final info = (await _app.invokeMapMethod<String, Object?>('version'))!;
    return (name: info['name']! as String, build: info['build']! as int);
  }

  /// Ouvre l'installateur d'Android, qui demande son accord à l'usager.
  Future<void> install(String path) =>
      _app.invokeMethod<void>('install', {'path': path});

  /// Où attend une mise à jour. Android peut vider ce dossier.
  Future<Directory> updates() async =>
      Directory('${(await getTemporaryDirectory()).path}/updates')
          .create(recursive: true);

  /// Où les ajouts d'un membre attendent le réseau. Dossier privé, lui aussi.
  Future<Directory> waiting(String member) async => Directory(
    '${(await getApplicationSupportDirectory()).path}/waiting/$member',
  ).create(recursive: true);

  /// Dossier privé : les chants gardés n'apparaissent pas dans les autres
  /// applications.
  Future<Directory> folder() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/downloads')
          .create(recursive: true);
}

final deviceProvider = Provider((ref) => const Device());

/// Une seule écoute pour toute l'application : Android n'a qu'un canal.
final networkProvider = StreamProvider(
  (ref) => ref.watch(deviceProvider).network,
);
