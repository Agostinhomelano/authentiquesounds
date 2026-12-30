import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Un passage, du début (compris) à la fin (non comprise).
typedef Span = ({Duration from, Duration to});

/// Ce qu'on sait d'un fichier choisi. `extension` est celle du son qui en sort.
typedef AudioInfo = ({Duration length, String extension, bool video});

/// Le fichier ne se lit pas, et voici pourquoi.
class AudioRefused implements Exception {
  const AudioRefused(this.message);

  final String message;

  @override
  String toString() => message;
}

const _unknown = AudioRefused(
  'Format non pris en charge. Choisis un MP3, un M4A, un WAV ou une vidéo MP4.',
);
const _damaged = AudioRefused('Ce fichier est abîmé ou incomplet.');

/// Coupe un son sur le téléphone. Le son est recopié morceau par morceau, sans
/// être refait : la qualité ne change pas, et le fichier choisi non plus.
class AudioTools {
  const AudioTools();

  Future<AudioInfo> read(String path) =>
      Isolate.run(() => _open(path, (track) => track.info));

  /// Écrit dans `to` les passages gardés, à la suite. D'une vidéo, seul le son
  /// sort.
  Future<AudioInfo> cut(String path, String to, List<Span> keep) => Isolate.run(
    () => _open(path, (track) {
      track.write(File(to), keep);
      return track.info;
    }),
  );
}

final audioToolsProvider = Provider((_) => const AudioTools());

T _open<T>(String path, T Function(_Track track) use) {
  final bytes = _Bytes(File(path).openSync());
  try {
    final start = bytes.size < 12 ? '' : bytes.text(0, 12);
    return use(
      start.startsWith('RIFF') && start.endsWith('WAVE')
          ? _Wave(bytes)
          : start.length == 12 && start.substring(4, 8) == 'ftyp'
          ? _Mp4(bytes)
          : _Mp3(bytes),
    );
  } on RangeError {
    throw _damaged;
  } finally {
    bytes.close();
  }
}

/// Lit un gros fichier par fenêtres, sans jamais le charger en entier.
class _Bytes {
  _Bytes(this._file) : size = _file.lengthSync();

  final RandomAccessFile _file;
  final int size;
  Uint8List _window = Uint8List(0);
  int _from = 0;

  Uint8List at(int position, int length) {
    if (position < 0 || length < 0 || position + length > size) {
      throw RangeError('fin du fichier');
    }
    if (position < _from || position + length > _from + _window.length) {
      _file.setPositionSync(position);
      _window = _file.readSync(max(length, 1 << 18));
      _from = position;
    }
    return Uint8List.sublistView(
      _window,
      position - _from,
      position - _from + length,
    );
  }

  int u8(int position) => at(position, 1)[0];
  int number(int position, int length, [Endian endian = Endian.big]) {
    final bytes = at(position, length);
    var value = 0;
    for (var i = 0; i < length; i++) {
      value = value << 8 | bytes[endian == Endian.big ? i : length - 1 - i];
    }
    return value;
  }

  int u32(int position) => number(position, 4);
  String text(int position, int length) =>
      String.fromCharCodes(at(position, length));

  void close() => _file.closeSync();
}

abstract class _Track {
  AudioInfo get info;
  void write(File to, List<Span> keep);
}

void _save(File to, void Function(void Function(List<int> bytes) add) fill) {
  final out = to.openSync(mode: FileMode.write);
  final buffer = BytesBuilder(copy: true);
  try {
    fill((bytes) {
      buffer.add(bytes);
      if (buffer.length > 1 << 18) out.writeFromSync(buffer.takeBytes());
    });
    out.writeFromSync(buffer.takeBytes());
  } finally {
    out.closeSync();
  }
}

/// WAV : des échantillons de taille fixe.
class _Wave extends _Track {
  _Wave(this._bytes) {
    for (var at = 12; at + 8 <= _bytes.size;) {
      final name = _bytes.text(at, 4);
      final size = _bytes.number(at + 4, 4, Endian.little);
      if (name == 'fmt ') {
        _format = Uint8List.fromList(_bytes.at(at + 8, size));
        _rate = _bytes.number(at + 16, 4, Endian.little);
        _block = _bytes.number(at + 20, 2, Endian.little);
        _perSecond = _rate * _block;
      } else if (name == 'data') {
        _from = at + 8;
        _size = min(size, _bytes.size - _from);
        break;
      }
      at += 8 + size + size % 2;
    }
    if (_format == null || _block == 0 || _rate == 0 || _size < _block) {
      throw _damaged;
    }
  }

  final _Bytes _bytes;
  Uint8List? _format;
  int _rate = 0, _block = 0, _perSecond = 1, _from = 0, _size = 0;

  @override
  AudioInfo get info => (
    length: Duration(microseconds: _size * 1000000 ~/ _perSecond),
    extension: 'wav',
    video: false,
  );

  @override
  void write(File to, List<Span> keep) {
    int place(Duration time) =>
        min(_size ~/ _block, (time.inMicroseconds * _rate / 1000000).round()) *
        _block;
    final parts = [for (final s in keep) (place(s.from), place(s.to))];
    final size = parts.fold(0, (sum, part) => sum + part.$2 - part.$1);
    if (size <= 0) throw _damaged;
    Uint8List little(int value) =>
        Uint8List(4)..buffer.asByteData().setUint32(0, value, Endian.little);
    final format = _format!;
    _save(to, (add) {
      add('RIFF'.codeUnits);
      add(little(4 + 8 + format.length + 8 + size + size % 2));
      add('WAVEfmt '.codeUnits);
      add(little(format.length));
      add(format);
      add('data'.codeUnits);
      add(little(size));
      for (final (from, end) in parts) {
        for (var at = from; at < end;) {
          final length = min(1 << 16, end - at);
          add(_bytes.at(_from + at, length));
          at += length;
        }
      }
      if (size.isOdd) add(const [0]);
    });
  }
}

/// Un son fait de petits morceaux d'une vingtaine de millisecondes, qu'on garde
/// ou qu'on saute.
abstract class _Framed extends _Track {
  final _Bytes _bytes;
  _Framed(this._bytes);

  /// Place, taille et durée de chaque morceau, dans l'ordre.
  final _places = <int>[];
  final _sizes = <int>[];
  final _lengths = <int>[];

  /// Unités de durée par seconde.
  int _scale = 1;

  Duration _time(int units) =>
      Duration(microseconds: (units * 1000000 / _scale).round());

  Duration get _length => _time(_lengths.fold(0, (sum, one) => sum + one));

  List<int> _kept(List<Span> keep) {
    // Chaque passage est relu depuis le début : ils peuvent être peu nombreux,
    // et restent dans l'ordre demandé.
    final kept = <int>[];
    for (final (:from, :to) in keep) {
      final start = from.inMicroseconds * _scale / 1000000;
      final end = to.inMicroseconds * _scale / 1000000;
      var time = 0;
      for (var i = 0; i < _places.length && time < end; i++) {
        // Le milieu du morceau décide : l'erreur ne dépasse pas 13 ms.
        final middle = time + _lengths[i] / 2;
        if (middle >= start && middle < end) kept.add(i);
        time += _lengths[i];
      }
    }
    if (kept.isEmpty) throw _damaged;
    return kept;
  }
}

class _Mp3 extends _Framed {
  _Mp3(super._bytes) {
    var at = 0;
    while (at + 10 <= _bytes.size && _bytes.text(at, 3) == 'ID3') {
      var size = 0;
      for (final byte in _bytes.at(at + 6, 4)) {
        size = size << 7 | byte & 0x7f;
      }
      at += 10 + size + (_bytes.u8(at + 5) & 0x10 == 0 ? 0 : 10);
    }
    // Peu de sauts au début : autrement, ce n'est pas un MP3.
    final last = at + (1 << 16);
    int? version, rate;
    while (at + 4 <= _bytes.size) {
      final head = _header(at);
      final fits =
          head != null &&
          (version == null || head.version == version && head.rate == rate) &&
          at + head.size <= _bytes.size &&
          // Au début, deux de suite : quatre octets seuls peuvent tromper.
          (_places.isNotEmpty ||
              at + head.size + 4 > _bytes.size ||
              _header(at + head.size) != null);
      if (!fits) {
        if (_places.isEmpty && at > last) throw _unknown;
        at++;
        continue;
      }
      if (_places.isNotEmpty || !_isIndex(at, head)) {
        if (_places.isEmpty) _first = Uint8List.fromList(_bytes.at(at, 4));
        version = head.version;
        rate = head.rate;
        _places.add(at);
        _sizes.add(head.size);
        _lengths.add(head.samples);
      }
      at += head.size;
    }
    if (_places.isEmpty) throw _unknown;
    _scale = rate!;
  }

  late final Uint8List _first;

  static const _rates = {
    3: [44100, 48000, 32000],
    2: [22050, 24000, 16000],
    0: [11025, 12000, 8000],
  };
  static const _bits = {
    true: [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320],
    false: [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
  };

  ({int version, int rate, int size, int samples})? _header(int at) {
    final [a, b, c, _] = _bytes.at(at, 4);
    final version = b >> 3 & 3;
    final (speed, rate) = (c >> 4, c >> 2 & 3);
    if (a != 0xff || b & 0xe0 != 0xe0 || version == 1 || b >> 1 & 3 != 1) {
      return null;
    }
    if (speed == 0 || speed == 15 || rate == 3) return null;
    final hertz = _rates[version]![rate];
    final samples = version == 3 ? 1152 : 576;
    final size =
        samples ~/ 8 * _bits[version == 3]![speed - 1] * 1000 ~/ hertz +
        (c >> 1 & 1);
    return (version: version, rate: hertz, size: size, samples: samples);
  }

  static int _side(int second, int fourth) {
    final mono = fourth >> 6 == 3;
    return second >> 3 & 3 == 3 ? (mono ? 17 : 32) : (mono ? 9 : 17);
  }

  /// Le sommaire que certains fichiers portent en tête : il n'a pas de son.
  bool _isIndex(int at, ({int version, int rate, int size, int samples}) head) {
    final place = 4 + _side(_bytes.u8(at + 1), _bytes.u8(at + 3));
    if (head.size < 40) return false;
    return const {'Xing', 'Info'}.contains(_bytes.text(at + place, 4)) ||
        _bytes.text(at + 36, 4) == 'VBRI';
  }

  @override
  AudioInfo get info => (length: _length, extension: 'mp3', video: false);

  @override
  void write(File to, List<Span> keep) {
    final kept = _kept(keep);
    _save(to, (add) {
      add(_index(kept));
      for (final i in kept) {
        add(_bytes.at(_places[i], _sizes[i]));
      }
    });
  }

  /// Un sommaire neuf : sans lui, la durée affichée serait fausse quand le débit
  /// varie, et avancer dans le chant tomberait à côté.
  Uint8List _index(List<int> kept) {
    final [_, second, third, fourth] = _first;
    final full = second >> 3 & 3 == 3;
    final head = Uint8List.fromList([
      0xff,
      second | 1, // sans contrôle
      (full ? 9 : 8) << 4 | third & 0x0c, // 128 ou 64 kbit/s, sans bourrage
      fourth,
    ]);
    final hertz = _rates[second >> 3 & 3]![third >> 2 & 3];
    final size = (full ? 144 * 128000 : 72 * 64000) ~/ hertz;
    final frame = Uint8List(size)..setAll(0, head);
    final at = 4 + _side(second, fourth);
    final total = kept.fold(size, (sum, i) => sum + _sizes[i]);
    frame.setAll(at, 'Xing'.codeUnits);
    final data = frame.buffer.asByteData()
      ..setUint32(at + 4, 7)
      ..setUint32(at + 8, kept.length)
      ..setUint32(at + 12, total);
    var (place, next) = (size, 0);
    for (var i = 0; i < kept.length; i++) {
      while (next < 100 && next * kept.length <= i * 100) {
        data.setUint8(at + 16 + next++, min(255, place * 256 ~/ total));
      }
      place += _sizes[kept[i]];
    }
    while (next < 100) {
      data.setUint8(at + 16 + next++, 255);
    }
    return frame;
  }
}

typedef _Box = ({String name, int from, int to});

/// M4A, ou vidéo MP4 : on ne prend que la piste du son.
class _Mp4 extends _Framed {
  _Mp4(super._bytes) {
    final movie = _find(0, _bytes.size, 'moov');
    if (movie == null) throw _damaged;
    _Box? sound;
    for (final track in _boxes(movie.from, movie.to)) {
      if (track.name != 'trak') continue;
      final media = _need(track, 'mdia');
      final kind = _bytes.text(_need(media, 'hdlr').from + 8, 4);
      if (kind == 'vide') _video = true;
      if (kind == 'soun') sound ??= media;
    }
    if (sound == null) {
      throw const AudioRefused('Cette vidéo n’a pas de son.');
    }
    final header = _need(sound, 'mdhd').from;
    _scale = _bytes.u32(header + (_bytes.u8(header) == 1 ? 20 : 12));
    final table = _need(_need(sound, 'minf'), 'stbl');
    final description = _need(table, 'stsd');
    if (_bytes.text(description.from + 12, 4) != 'mp4a') throw _unknown;
    _description = Uint8List.fromList(
      _bytes.at(description.from, description.to - description.from),
    );
    _readSamples(table);
    if (_places.isEmpty || _scale == 0) throw _unknown;
  }

  bool _video = false;
  late final Uint8List _description;

  Iterable<_Box> _boxes(int from, int to) sync* {
    for (var at = from; at + 8 <= to;) {
      var (head, size) = (8, _bytes.u32(at));
      if (size == 1) (head, size) = (16, _bytes.number(at + 8, 8));
      if (size == 0) size = to - at;
      if (size < head || at + size > to) {
        // Une copie coupée : le reste ne se lit pas.
        if (at + 8 < to && from == 0) return;
        throw _damaged;
      }
      yield (name: _bytes.text(at + 4, 4), from: at + head, to: at + size);
      at += size;
    }
  }

  _Box? _find(int from, int to, String name) =>
      _boxes(from, to).where((box) => box.name == name).firstOrNull;

  _Box _need(_Box parent, String name) =>
      _find(parent.from, parent.to, name) ?? (throw _damaged);

  void _readSamples(_Box table) {
    final sizes = _need(table, 'stsz').from;
    final (same, count) = (_bytes.u32(sizes + 4), _bytes.u32(sizes + 8));
    // Enregistré en fragments : le sommaire est vide.
    if (count == 0) throw _unknown;
    for (var i = 0; i < count; i++) {
      _sizes.add(same == 0 ? _bytes.u32(sizes + 12 + 4 * i) : same);
    }
    final times = _need(table, 'stts').from;
    for (var i = 0; i < _bytes.u32(times + 4); i++) {
      final number = _bytes.u32(times + 8 + 8 * i);
      final length = _bytes.u32(times + 12 + 8 * i);
      for (var j = 0; j < number && _lengths.length < count; j++) {
        _lengths.add(length);
      }
    }
    if (_lengths.length != count) throw _damaged;
    final short = _find(table.from, table.to, 'stco');
    final chunks = (short ?? _need(table, 'co64')).from;
    final wide = short == null ? 8 : 4;
    final groups = _need(table, 'stsc').from;
    final kinds = _bytes.u32(groups + 4);
    var kind = 0;
    for (var chunk = 0; chunk < _bytes.u32(chunks + 4); chunk++) {
      while (kind + 1 < kinds &&
          _bytes.u32(groups + 8 + 12 * (kind + 1)) <= chunk + 1) {
        kind++;
      }
      var place = _bytes.number(chunks + 8 + wide * chunk, wide);
      final number = _bytes.u32(groups + 12 + 12 * kind);
      for (var i = 0; i < number && _places.length < count; i++) {
        _places.add(place);
        place += _sizes[_places.length - 1];
      }
    }
    if (_places.length != count) throw _damaged;
  }

  @override
  AudioInfo get info => (length: _length, extension: 'm4a', video: _video);

  @override
  void write(File to, List<Span> keep) {
    final kept = _kept(keep);
    final size = kept.fold(0, (sum, i) => sum + _sizes[i]);
    final start = _pack('ftyp', [
      ...'M4A '.codeUnits,
      ..._u32(0),
      ...'M4A mp42isom'.codeUnits,
    ]);
    // Le sommaire passe devant, pour écouter en ligne sans tout recevoir. Sa
    // taille ne dépend pas des places qu'il contient.
    final before = start.length + _movie(kept, 0).length + 8;
    _save(to, (add) {
      add(start);
      add(_movie(kept, before));
      add(_u32(size + 8));
      add('mdat'.codeUnits);
      for (final i in kept) {
        add(_bytes.at(_places[i], _sizes[i]));
      }
    });
  }

  static Uint8List _u32(int value) =>
      Uint8List(4)..buffer.asByteData().setUint32(0, value);
  static List<int> _u16(int value) => [value >> 8 & 255, value & 255];

  static Uint8List _pack(String name, List<int> content) =>
      (BytesBuilder()
            ..add(_u32(content.length + 8))
            ..add(name.codeUnits)
            ..add(content))
          .takeBytes();

  static Uint8List _join(Iterable<List<int>> parts) {
    final bytes = BytesBuilder();
    parts.forEach(bytes.add);
    return bytes.takeBytes();
  }

  /// Morceaux par groupe : environ une seconde.
  static const _group = 48;

  Uint8List _movie(List<int> kept, int start) {
    final units = kept.fold(0, (sum, i) => sum + _lengths[i]);
    final milliseconds = units * 1000 ~/ _scale;
    final matrix = _join([
      for (final n in const [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000])
        _u32(n),
    ]);
    final times = <(int number, int length)>[];
    final chunks = <int>[];
    var place = start;
    for (final (n, i) in kept.indexed) {
      if (n % _group == 0) chunks.add(place);
      place += _sizes[i];
      if (times.lastOrNull case (final number, final length)
          when length == _lengths[i]) {
        times.last = (number + 1, length);
      } else {
        times.add((1, _lengths[i]));
      }
    }
    final rest = kept.length % _group;
    final groups = [
      if (kept.length >= _group) (1, _group),
      if (rest > 0) (chunks.length, rest),
    ];
    Uint8List list(String name, int count, Iterable<List<int>> rows) =>
        _pack(name, _join([_u32(0), _u32(count), ...rows]));
    final table = _pack(
      'stbl',
      _join([
        _pack('stsd', _description),
        list('stts', times.length, [
          for (final (number, length) in times) ...[_u32(number), _u32(length)],
        ]),
        list('stsc', groups.length, [
          for (final (first, number) in groups) ...[
            _u32(first),
            _u32(number),
            _u32(1),
          ],
        ]),
        _pack(
          'stsz',
          _join([
            _u32(0),
            _u32(0),
            _u32(kept.length),
            for (final i in kept) _u32(_sizes[i]),
          ]),
        ),
        list('stco', chunks.length, chunks.map(_u32)),
      ]),
    );
    final nothing = _u32(0);
    return _pack(
      'moov',
      _join([
        _pack(
          'mvhd',
          _join([
            nothing, nothing, nothing, //
            _u32(1000), _u32(milliseconds), _u32(0x10000), //
            _u16(0x100), Uint8List(10), matrix, Uint8List(24), _u32(2),
          ]),
        ),
        _pack(
          'trak',
          _join([
            _pack(
              'tkhd',
              _join([
                _u32(7), nothing, nothing, _u32(1), nothing, //
                _u32(milliseconds), Uint8List(8), _u32(0), //
                _u16(0x100), _u16(0), matrix, Uint8List(8),
              ]),
            ),
            _pack(
              'mdia',
              _join([
                _pack(
                  'mdhd',
                  _join([
                    nothing, nothing, nothing, //
                    _u32(_scale), _u32(units), _u16(0x55c4), _u16(0),
                  ]),
                ),
                _pack(
                  'hdlr',
                  _join([
                    nothing, nothing, 'soun'.codeUnits, //
                    Uint8List(12), const [0],
                  ]),
                ),
                _pack(
                  'minf',
                  _join([
                    _pack('smhd', Uint8List(8)),
                    _pack(
                      'dinf',
                      _pack(
                        'dref',
                        _join([nothing, _u32(1), _pack('url ', _u32(1))]),
                      ),
                    ),
                    table,
                  ]),
                ),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }
}
