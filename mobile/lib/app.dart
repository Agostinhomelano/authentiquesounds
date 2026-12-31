import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/device.dart';
import 'core/theme.dart';
import 'core/wide.dart';
import 'core/widgets.dart';
import 'features/admin/duplicates_page.dart';
import 'features/admin/lyrics_changes_page.dart';
import 'features/admin/reports_page.dart';
import 'features/admin/trash_page.dart';
import 'features/admin/structures_page.dart';
import 'features/auth/code_page.dart';
import 'features/auth/intro_pages.dart';
import 'features/auth/login_page.dart';
import 'features/auth/session.dart';
import 'features/auth/signup_page.dart';
import 'features/downloads/download_widgets.dart';
import 'features/downloads/downloads.dart';
import 'features/downloads/downloads_page.dart';
import 'features/library/home_page.dart';
import 'features/library/lyrics_page.dart';
import 'features/library/manage.dart';
import 'features/library/news.dart';
import 'features/library/outbox.dart';
import 'features/library/publish_page.dart';
import 'features/library/waiting_page.dart';
import 'features/library/score_page.dart';
import 'features/library/search_page.dart';
import 'features/library/song_page.dart';
import 'features/lists/lists_pages.dart';
import 'features/lists/reminders.dart';
import 'features/people/leader_requests.dart';
import 'features/people/members_page.dart';
import 'features/player/listens.dart';
import 'features/player/lock_screen.dart';
import 'features/player/mini_player.dart';
import 'features/player/player.dart';
import 'features/player/player_page.dart';
import 'features/player/queue.dart';
import 'features/player/sing_page.dart';
import 'features/profile/edit_profile_page.dart';
import 'features/profile/password_page.dart';
import 'features/profile/profile_page.dart';
import 'features/profile/settings_page.dart';
import 'frame.dart';

const _outside = {'/intro', '/login', '/signup', '/code', '/reset'};

const _adminPages = {'/lyrics-changes', '/reports', '/duplicates', '/trash'};

/// Ce qui décide des pages permises.
Object _access(Session session) => (
  session.ready,
  session.introSeen,
  session.member != null,
  session.member?.roleCode,
  session.expired,
);

final routerProvider = Provider<GoRouter>((ref) {
  final changes = ValueNotifier(0);
  late final GoRouter router;
  ref.listen(sessionProvider, (before, now) {
    if (before != null &&
        before.ready &&
        (before.member == null || before.expired) &&
        now.member != null &&
        !now.expired) {
      // Connexion réussie : on ferme les pages ouvertes par-dessus l'accueil.
      router.go('/home');
    } else if (before == null || _access(before) != _access(now)) {
      // Un nom modifié ne compte pas : relancer annulerait un retour en cours.
      changes.value++;
    }
  });
  ref.listen(openingProvider, (_, _) => changes.value++);
  ref.onDispose(changes.dispose);
  router = GoRouter(
    initialLocation: '/home',
    refreshListenable: changes,
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      final here = state.matchedLocation;
      if (!session.ready || !ref.read(openingProvider)) {
        // On retient la page demandée pendant l'ouverture.
        return here == '/splash'
            ? null
            : Uri(
                path: '/splash',
                queryParameters: {'to': state.uri.toString()},
              ).toString();
      }
      final first = session.member == null && !session.introSeen;
      if (here == '/splash') {
        return first ? '/intro' : state.uri.queryParameters['to'] ?? '/home';
      }
      // Chrome peut ouvrir l'adresse sans page, ou l'accueil directement.
      if (here == '/' || here == '/home' && first) {
        return first ? '/intro' : '/home';
      }
      if (session.member != null &&
          !session.expired &&
          _outside.contains(here)) {
        return '/home';
      }
      // Confort seulement : c'est Django qui refuse les droits.
      if (here.startsWith('/account') && session.member == null ||
          (here == '/publish' || here.endsWith('/add')) &&
              !here.startsWith('/lists/') &&
              !(session.member?.canPublish ?? false) ||
          (here == '/requests' || here == '/sing/time' || here == '/waiting') &&
              !(session.member?.canPublish ?? false) ||
          (here.startsWith('/structures') ||
                  here.startsWith('/members') ||
                  _adminPages.contains(here)) &&
              !(session.member?.isAdministrator ?? false)) {
        return '/home';
      }
      if (here == '/code' && state.extra is! CodeSent) return '/login';
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (_, _) => const SplashPage()),
      GoRoute(path: '/splash', builder: (_, _) => const SplashPage()),
      GoRoute(path: '/intro', builder: (_, _) => const IntroPage()),
      GoRoute(path: '/login', builder: (_, _) => const LoginPage()),
      GoRoute(path: '/reset', builder: (_, _) => const ResetPage()),
      GoRoute(path: '/signup', builder: (_, _) => const SignupPage()),
      GoRoute(
        path: '/code',
        // La demande de code se perd si la page est rechargée dans Chrome.
        builder: (_, state) => switch (state.extra) {
          final CodeSent sent => CodePage(sent),
          _ => const LoginPage(),
        },
      ),
      StatefulShellRoute(
        builder: (_, _, shell) => _Shell(shell),
        navigatorContainerBuilder: _TabPages.new,
        branches: [
          for (final (path, page) in const [
            ('/home', HomePage()),
            ('/library', LibraryPage()),
            ('/search', SearchPage()),
            ('/lists', ListsPage()),
          ])
            StatefulShellBranch(
              // Prête avant d'y glisser le doigt.
              preload: true,
              routes: [GoRoute(path: path, builder: (_, _) => page)],
            ),
        ],
      ),
      GoRoute(path: '/player', builder: (_, _) => const PlayerPage()),
      GoRoute(path: '/queue', builder: (_, _) => const QueuePage()),
      GoRoute(path: '/sing', builder: (_, _) => const SingPage()),
      GoRoute(path: '/sing/time', builder: (_, _) => const TimingPage()),
      GoRoute(path: '/downloads', builder: (_, _) => const DownloadsPage()),
      GoRoute(
        path: '/lists/:id',
        builder: (_, state) => ListPage(state.pathParameters['id']!),
        routes: [
          GoRoute(
            path: 'add',
            builder: (_, state) => AddSongsPage(state.pathParameters['id']!),
          ),
        ],
      ),
      GoRoute(path: '/profile', builder: (_, _) => const ProfilePage()),
      GoRoute(path: '/settings', builder: (_, _) => const SettingsPage()),
      GoRoute(path: '/account', builder: (_, _) => const EditProfilePage()),
      GoRoute(
        path: '/account/password',
        builder: (_, _) => const PasswordPage(),
      ),
      GoRoute(path: '/requests', builder: (_, _) => const RequestsPage()),
      GoRoute(
        path: '/members',
        builder: (_, _) => const MembersPage(),
        routes: [
          GoRoute(
            path: ':id',
            builder: (_, state) => MemberPage(state.pathParameters['id']!),
          ),
        ],
      ),
      GoRoute(path: '/publish', builder: (_, _) => const PublishPage()),
      GoRoute(path: '/waiting', builder: (_, _) => const WaitingPage()),
      GoRoute(
        path: '/lyrics-changes',
        builder: (_, _) => const LyricsChangesPage(),
      ),
      GoRoute(path: '/reports', builder: (_, _) => const ReportsPage()),
      GoRoute(path: '/duplicates', builder: (_, _) => const DuplicatesPage()),
      GoRoute(path: '/trash', builder: (_, _) => const TrashPage()),
      GoRoute(
        path: '/structures',
        builder: (_, _) => const StructuresPage(),
        routes: [
          GoRoute(
            path: 'field/:id',
            builder: (_, state) =>
                StructuresPage(field: state.pathParameters['id']),
          ),
          GoRoute(
            path: 'district/:id',
            builder: (_, state) =>
                StructuresPage(district: state.pathParameters['id']),
          ),
        ],
      ),
      GoRoute(
        path: '/song/:id',
        builder: (_, state) => SongPage(state.pathParameters['id']!),
        routes: [
          GoRoute(
            path: 'edit',
            builder: (_, state) => ManageSongPage(state.pathParameters['id']!),
          ),
          GoRoute(
            path: 'add',
            builder: (_, state) => PublishPage(
              work: state.pathParameters['id'],
              newVersion: state.uri.queryParameters['version'] == 'new',
            ),
          ),
          GoRoute(
            path: 'score/:resource',
            builder: (_, state) => ScorePage(
              state.pathParameters['id']!,
              state.pathParameters['resource']!,
            ),
          ),
          GoRoute(
            path: 'lyrics/:version',
            builder: (_, state) => LyricsPage(
              state.pathParameters['id']!,
              state.pathParameters['version']!,
            ),
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

/// Revient en arrière, ou à l'accueil si la page a été ouverte directement.
void goBack(BuildContext context, [String fallback = '/home']) =>
    context.canPop() ? context.pop() : context.go(fallback);

/// Les pages ouvertes, la plus récente en dernier.
List<String> openedPages(GoRouter router) => [
  for (final match in router.routerDelegate.currentConfiguration.matches)
    if (match is ImperativeRouteMatch)
      match.matches.uri.path
    else
      match.matchedLocation,
];

/// Ouvre une page une seule fois : si elle est déjà dessous, on y revient.
void openPage(BuildContext context, String path) =>
    openPageOf(GoRouter.of(context), path);

void openPageOf(GoRouter router, String path) {
  final pages = openedPages(router);
  final index = pages.lastIndexOf(path);
  if (index < 0) {
    router.push(path);
    return;
  }
  for (var i = pages.length - 1; i > index; i--) {
    router.pop();
  }
}

/// Un rappel touché ouvre son événement, une fois l'application prête.
final reminderLinkProvider = Provider<void>((ref) {
  final device = ref.watch(deviceProvider);
  final ready = ref.watch(sessionProvider.select((s) => s.ready));
  if (!device.canStore || !ready || !ref.watch(openingProvider)) return;
  Future<void> open() async {
    final route = await device.openedReminder();
    if (route == null || !ref.mounted) return;
    final router = ref.read(routerProvider);
    if (route == '/lists') ref.read(eventsShownProvider.notifier).show(true);
    if (route != '/lists' && !route.startsWith('/lists/')) return;
    router.go('/lists');
    if (route != '/lists') unawaited(router.push(route));
  }

  device.onReminder(open);
  unawaited(open());
});

class App extends ConsumerWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref
      ..watch(lockScreenLinkProvider)
      ..watch(playerMemoryLinkProvider)
      ..watch(listensLinkProvider)
      ..watch(tasksRefreshProvider)
      ..listen(newsProvider, (_, _) {})
      ..watch(reminderLinkProvider)
      ..listen(remindersProvider, (_, _) {})
      // La file reprend dès l'ouverture, sans attendre qu'un écran la montre.
      ..listen(downloadsProvider, (_, _) {})
      // Les ajouts faits sans réseau partent de même.
      ..listen(outboxProvider, (_, _) {})
      ..listen(sessionProvider.select((s) => s.member != null), (_, member) {
        if (!member) ref.read(playerProvider.notifier).closeKept();
      });
    return MaterialApp.router(
      title: 'Authentic Sounds',
      debugShowCheckedModeBanner: false,
      theme: appTheme(),
      // Le calendrier et les menus d'Android, en français.
      locale: const Locale('fr'),
      supportedLocales: const [Locale('fr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: ref.watch(routerProvider),
      builder: (_, child) => OfflineNotice(WideFrame(child!)),
    );
  }
}

/// Les quatre onglets côte à côte : on passe de l'un à l'autre en glissant.
class _TabPages extends StatefulWidget {
  const _TabPages(BuildContext _, this.shell, this.pages);

  final StatefulNavigationShell shell;
  final List<Widget> pages;

  @override
  State<_TabPages> createState() => _TabPagesState();
}

class _TabPagesState extends State<_TabPages> {
  late final _pages = PageController(initialPage: widget.shell.currentIndex);

  /// L'onglet demandé par un bouton : ceux qu'on traverse ne comptent pas.
  int? _target;

  @override
  void didUpdateWidget(_TabPages old) {
    super.didUpdateWidget(old);
    final index = widget.shell.currentIndex;
    if (index == old.shell.currentIndex) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _goTo(index));
  }

  Future<void> _goTo(int index) async {
    if (!mounted || !_pages.hasClients) return;
    if (_pages.page?.round() == index && _target == null) return;
    _target = index;
    if (MediaQuery.disableAnimationsOf(context) || WideScreen.of(context)) {
      _pages.jumpToPage(index);
    } else {
      await _pages.animateToPage(
        index,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
    if (_target != index || !mounted) return;
    _target = null;
    // Un doigt a pu arrêter le mouvement en route.
    final page = _pages.page!.round();
    if (page != index) widget.shell.goBranch(page);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageView(
    controller: _pages,
    onPageChanged: (index) {
      if (_target == null) widget.shell.goBranch(index);
    },
    children: [for (final page in widget.pages) _KeptPage(page)],
  );
}

/// Garde la recherche et la position d'un onglet qu'on quitte.
class _KeptPage extends StatefulWidget {
  const _KeptPage(this.child);

  final Widget child;

  @override
  State<_KeptPage> createState() => _KeptPageState();
}

class _KeptPageState extends State<_KeptPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _Shell extends ConsumerWidget {
  const _Shell(this.shell);

  final StatefulNavigationShell shell;

  static const _tabs = [
    ('home', 'Accueil'),
    ('lib', 'Bibliothèque'),
    ('search', 'Recherche'),
    ('list', 'Playlists'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: shell,
    bottomNavigationBar: WideScreen.of(context)
        ? null
        : DecoratedBox(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              border: Border(top: BorderSide(color: AppColors.surfaceHigh)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    const MiniPlayer(),
                    Row(
                      children: [
                        for (final (index, (icon, label)) in _tabs.indexed)
                          Expanded(
                            child: _tab(
                              index,
                              icon,
                              label,
                              ref.watch(
                                    badgesProvider,
                                  )['/${const ['home', 'library', 'search', 'lists'][index]}'] ??
                                  0,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
  );

  Widget _tab(int index, String icon, String label, int count) {
    final on = index == shell.currentIndex;
    final color = on ? AppColors.amber : AppColors.textSoft;
    return Semantics(
      button: true,
      selected: on,
      child: InkResponse(
        // Toucher l'onglet déjà ouvert ramène à son début.
        onTap: () => shell.goBranch(index, initialLocation: on),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Badged(count, AppIcon(icon, size: 23, color: color)),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: body(12, on ? 700 : 500, color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
