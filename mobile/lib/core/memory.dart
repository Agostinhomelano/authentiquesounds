/// Garde prêt ce qui a déjà été montré, jusqu'à une taille totale. Au-delà, le
/// plus ancien est oublié : il se relira si on y revient.
class RecentMemory {
  RecentMemory(this.limit);

  /// En octets.
  final int limit;

  final _kept = <(void Function() forget, int size)>[];
  int _size = 0;

  void keep(int size, void Function() forget) {
    _kept.add((forget, size));
    _size += size;
    while (_size > limit && _kept.length > 1) {
      final (forget, size) = _kept.removeAt(0);
      _size -= size;
      forget();
    }
  }
}
