import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/wide.dart';
import '../../core/widgets.dart';
import '../admin/todo.dart';
import '../auth/session.dart';
import '../lists/lists_pages.dart';
import '../people/leader_requests.dart';
import '../profile/more_menu.dart';
import '../update/update_panel.dart';
import 'repository.dart';
import 'suggestions.dart';
import 'waiting_page.dart';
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
    final Session(:member, :expired, :notice) = ref.watch(sessionProvider);
    return AppPage(
      broad: true,
      wood: 300,
      onRefresh: () => refreshSongs(context, ref),
      children: [
        const SizedBox(height: 8),
        if (!WideScreen.of(context)) ...[
          Row(
            children: [
              const AppLogo(44),
              const SizedBox(width: 12),
              Expanded(child: Text('Authentic Sounds', style: title(22))),
              const MoreMenu(),
            ],
          ),
          const SizedBox(height: 18),
        ],
        Text(
          member == null ? 'Bienvenue' : 'Bonjour ${member.firstName}',
          style: body(15, 500, AppColors.textOnWood),
        ),
        const SizedBox(height: 2),
        Text('Que chantons-nous ?', style: title(30)),
        if (expired || notice != null) ...[
          const SizedBox(height: 14),
          Panel(
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    notice ?? 'Reconnecte-toi pour recevoir les nouveautés.',
                    style: body(14, 500, AppColors.textSoft),
                  ),
                ),
                LinkButton('Se reconnecter', () => openPage(context, '/login')),
              ],
            ),
          ),
        ],
        const SizedBox(height: 20),
        Snug(
          width: 720,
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
        ),
        const SizedBox(height: 24),
        const UpdatePanel(),
        const RequestsNotice(),
        const TodoNotice(),
        const HomeLists(),
        const ForYou(),
        if (member == null) ...[
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Rejoins la chorale', style: title(21)),
                const SizedBox(height: 6),
                Text(
                  'Crée un compte pour télécharger les chants et préparer tes playlists.',
                  style: body(14, 400, AppColors.textSoft),
                ),
                const SizedBox(height: 14),
                Snug(
                  width: 480,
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
  static const _playlists = 'playlists';
  static const _events = 'événements';

  /// Une catégorie de chants, les playlists, les événements, ou tout.
  String? _choice;

  @override
  Widget build(BuildContext context) {
    final categories = ref.watch(categoriesProvider).value ?? const [];
    final lists = _choice == _playlists || _choice == _events;
    final publisher = ref.watch(
      sessionProvider.select((s) => s.member?.canPublish ?? false),
    );
    final query = (
      search: '',
      kind: null,
      voice: null,
      category: lists ? null : _choice,
      recent: false,
    );
    return LoadMoreOnScroll(
      query,
      child: AppPage(
        broad: true,
        onRefresh: () =>
            lists ? refreshLists(context, ref) : refreshSongs(context, ref),
        children: [
          const SizedBox(height: 20),
          TabHeader(
            'Bibliothèque',
            action: publisher
                ? RoundButton(
                    'plus',
                    'Ajouter un chant',
                    () => openPage(context, '/publish'),
                    background: AppColors.amber,
                    color: AppColors.ebony,
                  )
                : RoundButton(
                    'dl',
                    'Téléchargements',
                    () => openPage(context, '/downloads'),
                  ),
          ),
          const SizedBox(height: 18),
          ChoiceStrip([
            ChoiceButton(
              'Tout',
              _choice == null,
              () => setState(() => _choice = null),
            ),
            for (final (name, choice) in [
              ('Playlists', _playlists),
              ('Événements', _events),
            ])
              ChoiceButton(
                name,
                _choice == choice,
                () => setState(() => _choice = choice),
              ),
            for (final category in categories)
              ChoiceButton(
                category.label,
                category.id == _choice,
                () => setState(() => _choice = category.id),
              ),
          ]),
          const SizedBox(height: 18),
          if (publisher) const WaitingLine(),
          if (lists)
            ListsView(events: _choice == _events)
          else
            WorkResults(
              query,
              countLabel: countSongs,
              empty: _choice == null
                  ? 'Aucun chant pour le moment.'
                  : 'Aucun chant dans cette catégorie.',
            ),
        ],
      ),
    );
  }
}
