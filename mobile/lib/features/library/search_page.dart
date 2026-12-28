import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'home_page.dart';
import 'work_widgets.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _input = TextEditingController();
  Timer? _pause;
  String _search = '';
  String? _kind;
  String? _voice;

  @override
  void dispose() {
    _pause?.cancel();
    _input.dispose();
    super.dispose();
  }

  // On attend une petite pause dans la frappe avant d'interroger le serveur.
  void _typed(String value) {
    _pause?.cancel();
    _pause = Timer(
      const Duration(milliseconds: 350),
      () => setState(() => _search = value.trim()),
    );
  }

  void _clear() {
    _pause?.cancel();
    _input.clear();
    setState(() => _search = '');
  }

  Widget _filter(String label, List<Widget> choices) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        SizedBox(
          width: 82,
          child: Text(label, style: body(13.5, 600, AppColors.textSoft)),
        ),
        Expanded(
          child: ClipRect(
            clipBehavior: Clip.none,
            child: Wrap(spacing: 7, runSpacing: 7, children: choices),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final query = (
      search: _search,
      kind: _kind,
      // Les paroles sont communes à toutes les voix.
      voice: _kind == 'LYRICS' ? null : _voice,
      category: null,
      recent: false,
    );
    final filtered = _search.isNotEmpty || _kind != null || _voice != null;
    return LoadMoreOnScroll(
      query,
      child: AppPage(
        children: [
          const SizedBox(height: 20),
          Text('Recherche', style: title(28)),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.only(left: 14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.amber, width: 1.5),
            ),
            child: Row(
              children: [
                const AppIcon('search', size: 20, color: AppColors.amber),
                const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    label: 'Rechercher un chant',
                    child: TextField(
                      controller: _input,
                      onChanged: _typed,
                      autocorrect: false,
                      textInputAction: TextInputAction.search,
                      style: body(16.5),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        hintText: 'Titre, auteur, paroles…',
                        hintStyle: body(16.5, 400, AppColors.textSoft),
                      ),
                    ),
                  ),
                ),
                RoundButton(
                  'x',
                  'Effacer',
                  _clear,
                  color: AppColors.textSoft,
                  iconSize: 18,
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          _filter('Ressource', [
            for (final (code, label) in const [
              ('AUDIO', 'Audio'),
              ('SCORE', 'Partition'),
              ('LYRICS', 'Paroles'),
            ])
              ChoiceButton(
                label,
                _kind == code,
                () => setState(() => _kind = _kind == code ? null : code),
              ),
          ]),
          if (_kind != 'LYRICS')
            _filter('Voix', [
              for (final (code, label) in const [
                ('S', 'Soprano'),
                ('A', 'Alto'),
                ('T', 'Ténor'),
                ('B', 'Basse'),
              ])
                ChoiceButton(
                  label,
                  _voice == code,
                  () => setState(() => _voice = _voice == code ? null : code),
                ),
            ]),
          const SizedBox(height: 8),
          WorkResults(
            query,
            countLabel: countSongs,
            empty: filtered
                ? 'Aucun chant trouvé. Essaie un autre mot ou retire un filtre.'
                : 'Aucun chant pour le moment.',
          ),
        ],
      ),
    );
  }
}
