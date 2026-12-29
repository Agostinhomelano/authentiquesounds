import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/theme.dart';
import 'core/widgets.dart';
import 'features/admin/lyrics_changes_page.dart';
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
import 'features/library/score_page.dart';
import 'features/library/search_page.dart';
import 'features/library/song_page.dart';
import 'features/lists/lists_pages.dart';
import 'features/player/lock_screen.dart';
import 'features/player/mini_player.dart';
import 'features/player/player.dart';
import 'features/player/player_page.dart';
import 'features/profile/edit_profile_page.dart';
import 'features/profile/password_page.dart';
import 'features/profile/profile_page.dart';
import 'features/profile/settings_page.dart';

const _outside = {'/intro', '/login', '/signup', '/code', '/reset'};

/// Ce qui décide des pages permises.
Object _access(Session session) => (
  session.ready,
  session.introSeen,
  session.member != null,
  session.member?.isAdministrator,
);

final routerProvider = Provider<GoRouter>((ref) {
  final changes = ValueNotifier(0);
  late final GoRouter router;
  ref.listen(sessionProvider, (before, now) {
    if (before != null &&
        before.ready &&
        before.member == null &&
        now.member != null) {
      // Connexion réussie : on ferme les pages ouvertes par-dessus l'accueil.
      router.go('/home');
    } else if (before == null || _access(before) != _access(now)) {
      // Un nom modifié ne compte pas : relancer annulerait un retour en cours.
      changes.value++;
    }
  });
  ref.onDispose(changes.dispose);
  router = GoRouter(
    initialLocation: '/home',
    refreshListenable: changes,
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      final here = state.matchedLocation;
      if (!session.ready) {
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
      if (session.member != null && _outside.contains(here)) return '/home';
      // Confort seulement : c'est Django qui refuse les droits.
      if (here.startsWith('/account') && session.member == null ||
          (here.startsWith('/structures') || here == '/lyrics-changes') &&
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
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => _Shell(shell),
        branches: [
          for (final (path, page) in const [
            ('/home', HomePage()),
            ('/library', LibraryPage()),
            ('/search', SearchPage()),
            ('/lists', ListsPage()),
          ])
            StatefulShellBranch(
              routes: [GoRoute(path: path, builder: (_, _) => page)],
            ),
        ],
      ),
      GoRoute(path: '/player', builder: (_, _) => const PlayerPage()),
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
      GoRoute(
        path: '/lyrics-changes',
        builder: (_, _) => const LyricsChangesPage(),
      ),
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

/// Ouvre une page une seule fois : si elle est déjà dessous, on y revient.
void openPage(BuildContext context, String path) {
  final router = GoRouter.of(context);
  List<String> opened() => [
    for (final match in router.routerDelegate.currentConfiguration.matches)
      if (match is ImperativeRouteMatch)
        match.matches.uri.path
      else
        match.matchedLocation,
  ];
  final pages = opened();
  final index = pages.lastIndexOf(path);
  if (index < 0) {
    router.push(path);
    return;
  }
  for (var i = pages.length - 1; i > index; i--) {
    router.pop();
  }
}

class App extends ConsumerWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref
      ..watch(lockScreenLinkProvider)
      // La file reprend dès l'ouverture, sans attendre qu'un écran la montre.
      ..listen(downloadsProvider, (_, _) {})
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
      builder: (_, child) => OfflineNotice(child!),
    );
  }
}

class _Shell extends StatelessWidget {
  const _Shell(this.shell);

  final StatefulNavigationShell shell;

  static const _tabs = [
    ('home', 'Accueil'),
    ('lib', 'Bibliothèque'),
    ('search', 'Recherche'),
    ('list', 'Playlists'),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    body: shell,
    bottomNavigationBar: DecoratedBox(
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
                    Expanded(child: _tab(index, icon, label)),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _tab(int index, String icon, String label) {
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
              AppIcon(icon, size: 23, color: color),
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
