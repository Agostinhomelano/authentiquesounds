import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:authentic_sounds/core/audio_cut.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

Uint8List _join(Iterable<List<int>> parts) {
  final bytes = BytesBuilder();
  parts.forEach(bytes.add);
  return bytes.takeBytes();
}

Uint8List _u32(int value, [Endian endian = Endian.big]) =>
    Uint8List(4)..buffer.asByteData().setUint32(0, value, endian);

Uint8List _box(String name, List<List<int>> content) {
  final inside = _join(content);
  return _join([_u32(inside.length + 8), name.codeUnits, inside]);
}

/// Dix secondes de son, dont chaque morceau porte son numéro.
Uint8List _wave() => _join([
  'RIFF'.codeUnits,
  _u32(36 + 80000, Endian.little),
  'WAVEfmt '.codeUnits,
  _u32(16, Endian.little),
  [1, 0, 1, 0],
  _u32(8000, Endian.little),
  _u32(8000, Endian.little),
  [1, 0, 8, 0],
  'data'.codeUnits,
  _u32(80000, Endian.little),
  [for (var i = 0; i < 80000; i++) i ~/ 8000],
]);

/// 128 kbit/s, 48 kHz : 384 octets et 24 ms par morceau.
Uint8List _mp3(int count) => _join([
  [...'ID3'.codeUnits, 4, 0, 0, 0, 0, 0, 5, 0xff, 0xfb, 0x94, 0, 0],
  for (var i = 0; i < count; i++)
    Uint8List(384)
      ..setAll(0, [0xff, 0xfb, 0x94, 0])
      ..setAll(200, _u32(i)),
]);

/// Une vidéo : deux pistes, et des morceaux de son de tailles différentes.
Uint8List _video({bool sound = true}) {
  final samples = [
    for (var i = 0; i < 100; i++) Uint8List(20 + i % 7)..fillRange(0, 20, i),
  ];
  final head = _box('ftyp', ['isom'.codeUnits, _u32(0)]);
  final data = _box('mdat', [Uint8List(500), ...samples]);
  final start = head.length + 8 + 500;
  final chunks = <int>[];
  var place = start;
  for (final (i, sample) in samples.indexed) {
    if (i % 10 == 0) chunks.add(place);
    place += sample.length;
  }
  Uint8List track(String kind, List<List<int>> table) => _box('trak', [
    _box('mdia', [
      _box('mdhd', [Uint8List(12), _u32(10240), _u32(102400), _u32(0)]),
      _box('hdlr', [Uint8List(8), kind.codeUnits, Uint8List(13)]),
      _box('minf', [_box('stbl', table)]),
    ]),
  ]);
  return _join([
    head,
    data,
    _box('moov', [
      track('vide', const []),
      if (sound)
        track('soun', [
          _box('stsd', [
            _u32(0),
            _u32(1),
            _box('mp4a', [Uint8List(28)]),
          ]),
          _box('stts', [_u32(0), _u32(1), _u32(100), _u32(1024)]),
          _box('stsc', [_u32(0), _u32(1), _u32(1), _u32(10), _u32(1)]),
          _box('stsz', [
            _u32(0),
            _u32(0),
            _u32(100),
            for (final sample in samples) _u32(sample.length),
          ]),
          _box('stco', [_u32(0), _u32(10), ...chunks.map(_u32)]),
        ]),
    ]),
  ]);
}

Span _span(num from, num to) => (
  from: Duration(milliseconds: (from * 1000).round()),
  to: Duration(milliseconds: (to * 1000).round()),
);

void main() {
  const tools = AudioTools();
  late Directory folder;
  setUp(() => folder = temporaryFolder());

  String file(List<int> bytes) =>
      (File('${folder.path}/source')..writeAsBytesSync(bytes)).path;
  String out() => '${folder.path}/coupe';

  test('WAV : garde les passages demandés, à la suite', () async {
    final path = file(_wave());
    final before = File(path).readAsBytesSync();
    expect(await tools.read(path), (
      length: const Duration(seconds: 10),
      extension: 'wav',
      video: false,
    ));
    await tools.cut(path, out(), [_span(2, 4), _span(7, 8)]);
    expect((await tools.read(out())).length, const Duration(seconds: 3));
    final sound = File(out()).readAsBytesSync().sublist(44);
    expect(sound.length, 24000);
    expect({...sound.take(8000)}, {2});
    expect({...sound.skip(8000).take(8000)}, {3});
    expect({...sound.skip(16000)}, {7});
    expect(File(path).readAsBytesSync(), before);
  });

  test('MP3 : garde les bons morceaux, avec un sommaire neuf', () async {
    final path = file(_mp3(500)); // 12 secondes
    expect((await tools.read(path)).length, const Duration(seconds: 12));
    await tools.cut(path, out(), [_span(2.4, 4.8), _span(9.6, 12)]);
    // Le sommaire ne compte pas comme du son.
    expect(
      (await tools.read(out())).length,
      const Duration(milliseconds: 4800),
    );
    final bytes = File(out()).readAsBytesSync();
    expect(bytes.length, 384 * 201);
    expect(String.fromCharCodes(bytes.sublist(36, 40)), 'Xing');
    final data = bytes.buffer.asByteData();
    expect([data.getUint32(44), data.getUint32(48)], [200, bytes.length]);
    expect(
      [for (var i = 1; i <= 200; i++) data.getUint32(384 * i + 200)],
      [for (var i = 100; i < 200; i++) i, for (var i = 400; i < 500; i++) i],
    );
  });

  test('vidéo : seul le son sort, dans l’ordre', () async {
    final path = file(_video());
    final info = await tools.read(path);
    expect(info, (
      length: const Duration(seconds: 10),
      extension: 'm4a',
      video: true,
    ));
    await tools.cut(path, out(), [_span(1, 2), _span(5, 8.5)]);
    final cut = await tools.read(out());
    expect(
      (cut.length, cut.video),
      (const Duration(milliseconds: 4500), false),
    );
    // Coupé une seconde fois, on retrouve toujours les bons morceaux.
    await tools.cut(out(), '${out()}2', [_span(0.5, 1.5)]);
    final bytes = File('${out()}2').readAsBytesSync();
    final sound = bytes.sublist(
      bytes.length -
          [for (final i in _again) 20 + i % 7].reduce((a, b) => a + b),
    );
    var at = 0;
    for (final i in _again) {
      expect({...sound.sublist(at, at + 20)}, {i});
      at += 20 + i % 7;
    }
  });

  test('refuse clairement ce qui ne se lit pas', () async {
    Future<void> refused(List<int> bytes, String message) => expectLater(
      tools.read(file(bytes)),
      throwsA(
        isA<AudioRefused>().having(
          (e) => e.message,
          'message',
          contains(message),
        ),
      ),
    );
    final random = Random(1);
    await refused(_video(sound: false), 'pas de son');
    await refused([
      for (var i = 0; i < 200000; i++) random.nextInt(255),
    ], 'Format non pris en charge');
    await refused(utf8Text, 'Format non pris en charge');
    await refused(const [], 'Format non pris en charge');
    await refused(_wave().sublist(0, 30), 'abîmé');
    final video = _video();
    await refused(video.sublist(0, video.length - 300), 'abîmé');
  });
}

final utf8Text = 'Nzambe malamu, na yo nde nazali.'.codeUnits;
const _again = [15, 16, 17, 18, 19, 50, 51, 52, 53, 54];
