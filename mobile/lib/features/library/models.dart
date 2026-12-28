/// Voix dans l'ordre du chœur. FULL : tout le chœur.
const voiceNames = {
  'FULL': 'Complet',
  'S': 'Soprano',
  'A': 'Alto',
  'T': 'Ténor',
  'B': 'Basse',
};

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
      versions = [
        for (final version in json['versions'] as List)
          Version.fromJson(version as Map<String, dynamic>),
      ],
      super.fromJson();

  final String description;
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

  Resource? get lyrics =>
      resources.where((resource) => resource.kind == 'LYRICS').firstOrNull;

  Resource? find(String kind, String voice) => resources
      .where((resource) => resource.kind == kind && resource.voice == voice)
      .firstOrNull;
}

class Resource {
  Resource.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      kind = json['kind'] as String,
      voice = json['voice'] as String? ?? 'FULL',
      text = json['text'] as String,
      language = json['language'] as String,
      syncGroup = json['sync_group_id'] as String?,
      url = _firstUrl(json['files'] as List),
      publishedAt = DateTime.tryParse(json['published_at'] as String? ?? '')
          ?.toLocal(),
      durationMs = _sum(json['files'] as List, 'duration_ms'),
      pages = _sum(json['files'] as List, 'page_count'),
      contributor = json['contributor'] as Map<String, dynamic>;

  static String _firstUrl(List files) => files.isEmpty
      ? ''
      : (files.first as Map<String, dynamic>)['url'] as String;

  static int _sum(List files, String key) => files.fold(
    0,
    (sum, file) => sum + ((file as Map<String, dynamic>)[key] as int? ?? 0),
  );

  final String id;
  final String kind;
  final String voice;
  final String text;
  final String language;

  /// Les voix d'un même groupe ont été enregistrées ensemble.
  final String? syncGroup;

  /// Adresse du premier fichier, sans le nom du serveur.
  final String url;
  final DateTime? publishedAt;
  final int durationMs;
  final int pages;

  /// name, ministry, community et district.
  final Map<String, dynamic> contributor;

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
