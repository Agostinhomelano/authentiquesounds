import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/wide.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import '../profile/more_menu.dart';
import 'home_page.dart';
import 'work_widgets.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  String _search = '';
  String? _kind;
  String? _voice;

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
    final scores = ref.watch(seesScoresProvider);
    if (!scores && _kind == 'SCORE') _kind = null;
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
        broad: true,
        children: [
          const SizedBox(height: 20),
          const TabHeader('Recherche'),
          const SizedBox(height: 16),
          Snug(
            SearchField((search) => setState(() => _search = search)),
            width: 720,
          ),
          const SizedBox(height: 20),
          _filter('Ressource', [
            for (final (code, label) in [
              ('AUDIO', 'Audio'),
              if (scores) ('SCORE', 'Partition'),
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
