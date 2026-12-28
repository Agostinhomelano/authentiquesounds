/// Lettres accentuées, rangées sous la lettre simple. Tableau tiré de Python,
/// pour chercher sur le téléphone comme sur le serveur.
const _plain = {
  'a': 'àáâãäåāăąǎǟǡǻȁȃȧḁạảấầẩẫậắằẳẵặ',
  'ae': 'æ',
  'aʾ': 'ẚ',
  'b': 'ḃḅḇ',
  'c': 'çćĉċčḉ',
  'd': 'ďḋḍḏḑḓ',
  'dz': 'ǆǳ',
  'e': 'èéêëēĕėęěȅȇȩḕḗḙḛḝẹẻẽếềểễệ',
  'f': 'ḟ',
  'g': 'ĝğġģǧǵḡ',
  'h': 'ĥȟḣḥḧḩḫẖ',
  'i': 'ìíîïĩīĭįǐȉȋḭḯỉị',
  'ij': 'ĳ',
  'j': 'ĵǰ',
  'k': 'ķǩḱḳḵ',
  'l': 'ĺļľŀḷḹḻḽ',
  'lj': 'ǉ',
  'm': 'ḿṁṃ',
  'n': 'ñńņňǹṅṇṉṋ',
  'nj': 'ǌ',
  'o': 'òóôõöōŏőơǒǫǭȍȏȫȭȯȱṍṏṑṓọỏốồổỗộớờởỡợ',
  'oe': 'œ',
  'p': 'ṕṗ',
  'r': 'ŕŗřȑȓṙṛṝṟ',
  's': 'śŝşšſșṡṣṥṧṩẛ',
  'ss': 'ß',
  't': 'ţťțṫṭṯṱẗ',
  'u': 'ùúûüũūŭůűųưǔǖǘǚǜȕȗṳṵṷṹṻụủứừửữự',
  'v': 'ṽṿ',
  'w': 'ŵẁẃẅẇẉẘ',
  'x': 'ẋẍ',
  'y': 'ýÿŷȳẏẙỳỵỷỹ',
  'z': 'źżžẑẓẕ',
  'æ': 'ǣǽ',
  'ø': 'ǿ',
  'ʒ': 'ǯ',
  'ʼn': 'ŉ',
};

final _table = {
  for (final MapEntry(key: plain, value: letters) in _plain.entries)
    for (final letter in letters.split('')) letter: plain,
};
final _accents = RegExp('[\u0300-\u036f]');
final _words = RegExp(r'[\p{L}\p{N}_]+', unicode: true);

/// « Grâce  Infinie ! » devient « grace infinie », comme `normalize` côté serveur.
String normalize(String value) {
  final letters = StringBuffer();
  for (final letter in value.toLowerCase().replaceAll(_accents, '').split('')) {
    letters.write(_table[letter] ?? letter);
  }
  return _words.allMatches('$letters').map((word) => word[0]).join(' ');
}
