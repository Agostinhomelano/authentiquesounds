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

  /// Toujours montrées, même absentes. FULL : tout le chœur.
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
      hasLyrics = json['has_lyrics'] as bool;

  final String id;
  final String title;
  final String author;
  final String composer;
  final String? category;
  final List<String> audio;
  final List<String> score;
  final bool hasLyrics;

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

  /// Voix à montrer, dans l'ordre du chœur. Une voix divisée laisse la place à
  /// ses divisions, sauf si elle a aussi ses propres fichiers.
  List<Voice> get voices {
    final found = {
      for (final resource in resources)
        if (resource.kind != 'LYRICS') resource.voice: resource.part,
    };
    final divided = {
      for (final voice in found.values)
        if (voice.family != voice.code) voice.family,
    };
    return [
      for (final voice in Voice.main)
        if (!found.containsKey(voice.code) && !divided.contains(voice.code))
          voice,
      ...found.values,
    ]..sort((a, b) => a.position.compareTo(b.position));
  }

  /// Un audio par voix au plus, dans l'ordre du chœur.
  List<Resource> get audios => [
    for (final voice in voices) ?find('AUDIO', voice.code),
  ];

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
      syncGroup = json['sync_group_id'] as String?,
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

  /// Les voix d'un même groupe ont été enregistrées ensemble.
  final String? syncGroup;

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

  String get duration {
    final seconds = (durationMs / 1000).round();
    return '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}';
  }
}

class Strophe {
  const Strophe(this.name, this.lines, {this.refrain = false});

  final String name;
  final String lines;
  final bool refrain;
}

/// Une ligne vide sépare les strophes. « Refrain » au-dessus marque le refrain.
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
