import 'package:flutter/foundation.dart' show kIsWeb;

/// Une voix du chœur, ou une division : Soprano 1 est de la famille Soprano.
class Voice {
  const Voice(this.code, this.name, this.position, {String? family})
    : family = family ?? code;

  factory Voice.fromJson(Map<String, dynamic> json) {
    final code = json['voice'] as String?;
    if (code == null) return main.first;
    final known = main.where((voice) => voice.code == code).firstOrNull;
    // Une fiche gardée par une ancienne version n'a que le code.
    return Voice(
      code,
      json['voice_label'] as String? ?? known?.name ?? code,
      json['voice_position'] as int? ?? known?.position ?? 0,
      family: json['voice_family'] as String?,
    );
  }

  /// Les voix de base. FULL : tout le chœur.
  static const main = [
    Voice('FULL', 'Complet', 0),
    Voice('S', 'Soprano', 10),
    Voice('A', 'Alto', 20),
    Voice('T', 'Ténor', 30),
    Voice('B', 'Basse', 40),
  ];

  final String code;
  final String name;
  final int position;
  final String family;
}

class Work {
  Work.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      title = json['title'] as String,
      author = json['author'] as String,
      composer = json['composer'] as String,
      category = json['category'] as String?,
      audio = (json['audio'] as List).cast(),
      score = (json['score'] as List).cast(),
      hasLyrics = json['has_lyrics'] as bool,
      // Absente d'une fiche gardée par une ancienne version.
      cover = json['cover'] as String? ?? '',
      files = {
        // Le téléphone garde la fiche entière de chaque chant.
        for (final version in json['versions'] as List? ?? const [])
          for (final resource in Version.fromJson(
            version as Map<String, dynamic>,
          ).downloadable)
            resource.id,
      };

  final String id;
  final String title;
  final String author;
  final String composer;
  final String? category;
  final List<String> audio;
  final List<String> score;
  final bool hasLyrics;

  /// Adresse de son image, sans le nom du serveur. Vide : aucune.
  final String cover;

  /// Ses audios et ses partitions, toutes versions comprises.
  final Set<String> files;

  String get byline => author.isNotEmpty
      ? author
      : composer.isNotEmpty
      ? composer
      : 'Auteur inconnu';
}

class WorkDetail extends Work {
  WorkDetail.fromJson(super.json)
    : description = json['description'] as String,
      aliases = (json['aliases'] as List).cast(),
      versions = [
        for (final version in json['versions'] as List)
          Version.fromJson(version as Map<String, dynamic>),
      ],
      super.fromJson();

  final String description;

  /// Autres titres du même chant.
  final List<String> aliases;
  final List<Version> versions;

  /// La version dont on lit les paroles : elle-même, ou à défaut la première qui
  /// en a. Deux enregistrements du même chant ont le plus souvent le même texte.
  Version wordsOf(Version version, {required bool mine}) =>
      mine || version.lyrics != null
      ? version
      : versions.firstWhere((v) => v.lyrics != null, orElse: () => version);
}

class Version {
  Version.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      label = json['label'] as String,
      keySignature = json['key_signature'] as String,
      arranger = json['arranger'] as String,
      resources = [
        for (final resource in json['resources'] as List)
          Resource.fromJson(resource as Map<String, dynamic>),
      ];

  final String id;
  final String label;
  final String keySignature;
  final String arranger;
  final List<Resource> resources;

  /// Les voix qui ont un audio ou une partition, dans l'ordre du chœur.
  List<Voice> get voices => {
    for (final resource in resources)
      if (resource.kind != 'LYRICS') resource.voice: resource.part,
  }.values.toList()..sort((a, b) => a.position.compareTo(b.position));

  /// Un audio par voix au plus, dans l'ordre du chœur.
  List<Resource> get audios => [
    for (final voice in voices) ?find('AUDIO', voice.code),
  ];

  /// La partition commune, puis celles des voix.
  List<Resource> get scores => [
    for (final voice in voices) ?find('SCORE', voice.code),
  ];

  /// Ce qui se télécharge. Les paroles sont toujours gardées. Un navigateur ne
  /// sait pas encore ouvrir les partitions.
  List<Resource> get downloadable => [...audios, if (!kIsWeb) ...scores];

  /// Les voix enregistrées ensemble partagent les mêmes repères.
  Cues? cuesOf(Resource audio) =>
      audio.cues ??
      (audio.syncGroup == null
          ? null
          : resources
                .where((other) => other.syncGroup == audio.syncGroup)
                .map((other) => other.cues)
                .nonNulls
                .firstOrNull);

  Resource? get lyrics =>
      resources.where((resource) => resource.kind == 'LYRICS').firstOrNull;

  Resource? find(String kind, String voice) => resources
      .where((resource) => resource.kind == kind && resource.voice == voice)
      .firstOrNull;
}

class ResourceFile {
  ResourceFile.fromJson(Map<String, dynamic> json)
    : page = json['page_no'] as int,
      url = json['url'] as String,
      size = json['size'] as int,
      sha256 = json['sha256'] as String;

  final int page;
  final String url;
  final int size;
  final String sha256;
}

class Resource {
  Resource.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      kind = json['kind'] as String,
      part = Voice.fromJson(json),
      text = json['text'] as String,
      language = json['language'] as String,
      // Absents d'une fiche gardée par une ancienne version.
      translation = json['translation'] as String? ?? '',
      translationLanguage = json['translation_language'] as String? ?? '',
      syncGroup = json['sync_group_id'] as String?,
      cues = Cues.read(json['cues']),
      files = [
        for (final file in json['files'] as List)
          ResourceFile.fromJson(file as Map<String, dynamic>),
      ],
      publishedAt = DateTime.tryParse(json['published_at'] as String? ?? '')
          ?.toLocal(),
      durationMs = _sum(json['files'] as List, 'duration_ms'),
      pages = _sum(json['files'] as List, 'page_count'),
      contributor = json['contributor'] as Map<String, dynamic>;

  static int _sum(List files, String key) => files.fold(
    0,
    (sum, file) => sum + ((file as Map<String, dynamic>)[key] as int? ?? 0),
  );

  final String id;
  final String kind;
  final Voice part;
  final String text;
  final String language;
  final String translation;
  final String translationLanguage;

  /// Les voix d'un même groupe ont été enregistrées ensemble.
  final String? syncGroup;

  /// Quand chaque phrase est chantée, si quelqu'un l'a noté pour cet audio.
  final Cues? cues;

  /// Un seul pour un audio ou un PDF, un par page pour des photos.
  final List<ResourceFile> files;
  final DateTime? publishedAt;
  final int durationMs;
  final int pages;

  /// name, ministry, community et district.
  final Map<String, dynamic> contributor;

  /// Adresse du premier fichier, sans le nom du serveur.
  String get url => files.isEmpty ? '' : files.first.url;

  /// Poids à annoncer avant un téléchargement.
  int get size => files.fold(0, (sum, file) => sum + file.size);

  String get voice => part.code;

  /// Le même contenu, avec les mêmes fichiers : ils ont pu être remplacés.
  bool sameAs(Resource other) =>
      id == other.id &&
      files.length == other.files.length &&
      files.indexed.every((f) => f.$2.sha256 == other.files[f.$1].sha256);

  /// « Soprano », « Partition » ou « Partition Soprano ».
  String get name => kind != 'SCORE'
      ? part.name
      : voice == 'FULL'
      ? 'Partition'
      : 'Partition ${part.name}';

  String get duration {
    final seconds = (durationMs / 1000).round();
    return '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}';
  }
}

/// Le moment où commence chaque phrase. Un refrain y revient plusieurs fois.
class Cues {
  const Cues(this.lines, this.at);

  static Cues? read(Object? json) {
    if (json is! Map || json['at'] is! List) return null;
    return Cues(json['lines'] as int, [
      for (final cue in json['at'] as List)
        (Duration(milliseconds: (cue as List)[0] as int), cue[1] as int),
    ]);
  }

  /// Nombre de phrases du texte suivi. S'il change, les repères ne valent plus.
  final int lines;
  final List<(Duration, int)> at;

  /// La phrase chantée à ce moment. Rien avant la première.
  int? lineAt(Duration time) =>
      at.where((cue) => cue.$1 <= time).lastOrNull?.$2;

  /// Le passage de cette phrase le plus proche de ce moment.
  Duration? nearest(int line, Duration time) {
    Duration? best;
    for (final (start, sung) in at) {
      if (sung != line) continue;
      if (best == null || (start - time).abs() < (best - time).abs()) {
        best = start;
      }
    }
    return best;
  }
}

/// Une phrase des paroles. `first` : elle ouvre une strophe.
typedef SingLine = ({String text, bool first});

List<SingLine> singLines(String text) => [
  for (final strophe in parseLyrics(text))
    for (final (i, line) in strophe.lines.split('\n').indexed)
      (text: line, first: i == 0),
];

class Strophe {
  const Strophe(this.name, this.lines, {this.refrain = false});

  final String name;
  final String lines;
  final bool refrain;
}

/// Une ligne vide sépare les strophes. « Refrain » au-dessus marque le refrain,
/// et « [Dies irae] » donne un autre nom à la strophe.
List<Strophe> parseLyrics(String text) {
  final strophes = <Strophe>[];
  var verse = 0;
  final heading = RegExp(
    r'^(refrain|ref|ch(?:œ|oe)ur|couplet|strophe|pont)\b[ .:\d]*$',
    caseSensitive: false,
  );
  for (final block in text.replaceAll('\r\n', '\n').split(RegExp(r'\n\s*\n'))) {
    final lines = block.trim().split('\n').map((l) => l.trim()).toList();
    if (lines.first.isEmpty) continue;
    final named = RegExp(r'^\[(.+)\]$').firstMatch(lines.first);
    if (named != null && lines.length > 1) {
      strophes.add(Strophe(named[1]!.trim(), lines.skip(1).join('\n')));
      continue;
    }
    final match = heading.firstMatch(lines.first);
    if (match != null && lines.length > 1) lines.removeAt(0);
    final kind = match?[1]!.toLowerCase() ?? 'couplet';
    final refrain = !{'couplet', 'strophe', 'pont'}.contains(kind);
    final name = refrain
        ? 'Refrain'
        : kind == 'pont'
        ? 'Pont'
        : 'Couplet ${++verse}';
    strophes.add(Strophe(name, lines.join('\n'), refrain: refrain));
  }
  return strophes;
}
