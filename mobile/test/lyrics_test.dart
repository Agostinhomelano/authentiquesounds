import 'package:authentic_sounds/features/library/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('les strophes et le refrain sont reconnus', () {
    final found = parseLyrics(
      'Un\nDeux\r\n\r\nRefrain :\nTrois\n\n\nCouplet 2\nQuatre\n\nPont\nCinq\n',
    );
    expect(
      [for (final s in found) (s.name, s.lines, s.refrain)],
      [
        ('Couplet 1', 'Un\nDeux', false),
        ('Refrain', 'Trois', true),
        ('Couplet 2', 'Quatre', false),
        ('Pont', 'Cinq', false),
      ],
    );
  });

  test('un vers qui commence par un mot réservé reste un vers', () {
    final [only] = parseLyrics('Chœur des anges, chantez\nGloire');
    expect(
      (only.name, only.lines),
      ('Couplet 1', 'Chœur des anges, chantez\nGloire'),
    );
    expect(parseLyrics('  \n\n '), isEmpty);
  });
}
