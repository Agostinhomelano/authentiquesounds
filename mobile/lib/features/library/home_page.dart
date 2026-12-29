import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import '../update/update_panel.dart';
import 'repository.dart';
import 'work_widgets.dart';

const _recent = (
  search: '',
  kind: null,
  voice: null,
  category: null,
  recent: true,
);

String countSongs(int total) => total == 1 ? '1 chant' : '$total chants';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(sessionProvider).member;
    return AppPage(
      wood: 300,
      onRefresh: () => refreshSongs(context, ref),
      children: [
        const SizedBox(height: 20),
        Text(
          member == null ? 'Bienvenue' : 'Bonjour ${member.firstName}',
          style: body(15, 500, AppColors.textOnWood),
        ),
        const SizedBox(height: 2),
        Text('Que chantons-nous ?', style: title(30)),
        const SizedBox(height: 20),
        Semantics(
          button: true,
          child: Material(
            color: AppColors.ebony,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => context.go('/search'),
              child: Container(
                constraints: const BoxConstraints(minHeight: 50),
                padding: const EdgeInsets.symmetric(horizontal: 15),
                child: Row(
                  children: [
                    const AppIcon(
                      'search',
                      size: 20,
                      color: AppColors.textSoft,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Titre, auteur, paroles…',
                        style: body(15.5, 400, AppColors.textSoft),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 24),
        const UpdatePanel(),
        if (member == null) ...[
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Rejoins la chorale', style: title(21)),
                const SizedBox(height: 6),
                Text(
                  'Tu peux écouter et lire sans compte. Avec un compte, tu '
                  'pourras aussi télécharger les chants.',
                  style: body(14, 400, AppColors.textSoft),
                ),
                const SizedBox(height: 14),
                Row(
                  spacing: 9,
                  children: [
                    Expanded(
                      child: AppButton(
                        'Créer un compte',
                        onPressed: () => openPage(context, '/signup'),
                      ),
                    ),
                    Expanded(
                      child: AppButton(
                        'Se connecter',
                        secondary: true,
                        onPressed: () => openPage(context, '/login'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
        Row(
          children: [
            Expanded(
              child: Text('Derniers chants ajoutés', style: body(18, 700)),
            ),
            LinkButton('Tout voir', () => context.go('/library')),
          ],
        ),
        const WorkResults(_recent, limit: 10),
      ],
    );
  }
}

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  String? _category;

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(categoriesProvider).value ?? const [];
    final query = (
      search: '',
      kind: null,
      voice: null,
      category: _category,
      recent: false,
    );
    return LoadMoreOnScroll(
      query,
      child: AppPage(
        onRefresh: () => refreshSongs(context, ref),
        children: [
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(child: Text('Bibliothèque', style: title(28))),
              RoundButton(
                'list',
                'Playlists',
                () => openPage(context, '/lists'),
                background: AppColors.surfaceHigh,
              ),
              const SizedBox(width: 10),
              RoundButton(
                'dl',
                'Téléchargements',
                () => openPage(context, '/downloads'),
                background: AppColors.surfaceHigh,
              ),
            ],
          ),
          const SizedBox(height: 18),
          ChoiceStrip([
            ChoiceButton(
              'Tout',
              _category == null,
              () => setState(() => _category = null),
            ),
            for (final category in categories)
              ChoiceButton(
                category.label,
                category.id == _category,
                () => setState(() => _category = category.id),
              ),
          ]),
          const SizedBox(height: 18),
          WorkResults(
            query,
            countLabel: countSongs,
            empty: _category == null
                ? 'Aucun chant pour le moment.'
                : 'Aucun chant dans cette catégorie.',
          ),
        ],
      ),
    );
  }
}
