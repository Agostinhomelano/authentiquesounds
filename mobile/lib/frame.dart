import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/theme.dart';
import 'core/wide.dart';
import 'core/widgets.dart';
import 'features/auth/session.dart';
import 'features/library/news.dart';
import 'features/people/portrait.dart';
import 'features/player/player.dart';
import 'features/player/player_bar.dart';

/// Vrai pendant qu'une ligne du menu ferme les pages ouvertes : le lecteur ne
/// montre alors pas la page du chant.
final leavingByMenuProvider = Provider((ref) {
  final leaving = ValueNotifier(false);
  ref.onDispose(leaving.dispose);
  return leaving;
});

/// Sur un grand écran : le menu à gauche et le lecteur en bas, autour de
/// toutes les pages. Sur un téléphone, rien ne change.
class WideFrame extends ConsumerStatefulWidget {
  const WideFrame(this.child, {super.key});

  final Widget child;

  @override
  ConsumerState<WideFrame> createState() => _WideFrameState();
}

class _WideFrameState extends ConsumerState<WideFrame> {
  /// Les pages gardent leur état quand la fenêtre change de taille.
  final _pages = GlobalKey();

  static const _alone = {
    '',
    '/',
    '/splash',
    '/intro',
    '/login',
    '/signup',
    '/code',
    '/reset',
  };

  /// Ces pages ont déjà leurs grandes commandes.
  static const _ownControls = {'/player', '/sing', '/sing/time'};

  late final GoRouter _router = ref.read(routerProvider);

  @override
  void initState() {
    super.initState();
    _router.routerDelegate.addListener(_moved);
  }

  @override
  void dispose() {
    _router.routerDelegate.removeListener(_moved);
    super.dispose();
  }

  /// La première page s'ouvre pendant que l'écran se dessine déjà.
  void _moved() {
    final leaving = ref.read(leavingByMenuProvider);
    if (leaving.value) {
      // Les pages se ferment dans la prochaine image.
      SchedulerBinding.instance.addPostFrameCallback(
        (_) => leaving.value = false,
      );
    }
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = _router;
    final loaded = ref.watch(playerProvider.select((now) => now != null));
    final media = MediaQuery.of(context);
    final pages = KeyedSubtree(key: _pages, child: widget.child);
    final here = openedPages(router).lastOrNull ?? '';
    if (!WideScreen.fits(media.size) || _alone.contains(here)) {
      return WideScreen(wide: false, child: pages);
    }
    final full = media.size.width >= 1100;
    final menu = (full ? 236.0 : 88.0) + media.padding.left;
    final bar =
        loaded && !_ownControls.contains(here) && media.viewInsets.bottom == 0;
    return InheritedGoRouter(
      goRouter: router,
      // Les bulles d'aide des boutons ont besoin d'une couche à elles.
      child: Overlay.wrap(
        child: Column(
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: menu,
                    child: _Menu(router, here, full: full),
                  ),
                  Expanded(
                    child: MediaQuery(
                      data: media
                          .removePadding(removeLeft: true, removeBottom: bar)
                          .copyWith(
                            size: Size(
                              media.size.width - menu,
                              media.size.height,
                            ),
                          ),
                      child: WideScreen(wide: true, child: pages),
                    ),
                  ),
                ],
              ),
            ),
            if (bar) const PlayerBar(),
          ],
        ),
      ),
    );
  }
}

class _Menu extends ConsumerWidget {
  const _Menu(this.router, this.here, {required this.full});

  final GoRouter router;
  final String here;

  /// Les noms à côté des icônes, sinon dessous.
  final bool full;

  /// Ferme d'abord ce qui est ouvert. Une page qui demande avant de quitter
  /// pose sa question.
  void _open(WidgetRef ref, String path) {
    final pages = router.routerDelegate.navigatorKey.currentState;
    Route<dynamic>? top;
    pages?.popUntil((route) {
      top = route;
      return true;
    });
    if (top is PopupRoute ||
        top?.popDisposition == RoutePopDisposition.doNotPop) {
      pages?.maybePop();
      return;
    }
    if (path == here) return;
    ref.read(leavingByMenuProvider).value = true;
    router.go(path);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(sessionProvider).member;
    return Material(
      color: AppColors.surface,
      child: SafeArea(
        right: false,
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: full ? 12 : 6,
              vertical: 16,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight - 32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 20),
                        child: full
                            ? Row(
                                children: [
                                  const AppLogo(38),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Text(
                                      'Authentic Sounds',
                                      style: title(18),
                                    ),
                                  ),
                                ],
                              )
                            : const AppLogo(38),
                      ),
                      _line(ref, '/home', 'home', 'Accueil'),
                      _line(ref, '/library', 'lib', 'Bibliothèque'),
                      _line(ref, '/search', 'search', 'Recherche'),
                      _line(ref, '/lists', 'list', 'Playlists'),
                      const SizedBox(height: 14),
                      _line(ref, '/downloads', 'dl', 'Téléchargements'),
                      // Confort seulement : Django revérifie le droit.
                      if (member?.canPublish ?? false)
                        _line(ref, '/publish', 'plus', 'Ajouter un chant'),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Column(
                      children: [
                        _line(ref, '/settings', 'gear', 'Paramètres'),
                        if (member == null)
                          _line(ref, '/login', 'user', 'Se connecter')
                        else
                          _line(
                            ref,
                            '/profile',
                            'user',
                            full ? member.fullName : 'Mon profil',
                            picture: Portrait(
                              member.fullName,
                              member.photo,
                              size: full ? 32 : 28,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _line(
    WidgetRef ref,
    String path,
    String icon,
    String label, {
    Widget? picture,
  }) {
    final on = here == path || here.startsWith('$path/');
    final color = on ? AppColors.amber : AppColors.textSoft;
    final count = ref.watch(badgesProvider)[path] ?? 0;
    final image = picture ?? AppIcon(icon, size: 22, color: color);
    return Semantics(
      button: true,
      selected: on,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Material(
          color: on ? AppColors.surfaceHigh : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _open(ref, path),
            child: full
                ? Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: picture == null ? 12 : 7,
                      vertical: picture == null ? 11 : 6,
                    ),
                    child: Row(
                      children: [
                        image,
                        SizedBox(width: picture == null ? 14 : 9),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: body(
                              14.5,
                              on ? 700 : 500,
                              on ? AppColors.amber : AppColors.text,
                            ),
                          ),
                        ),
                        if (count > 0) CountPill(count),
                      ],
                    ),
                  )
                : SizedBox(
                    width: double.infinity,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        children: [
                          Badged(count, image),
                          const SizedBox(height: 4),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              label,
                              style: body(11.5, on ? 700 : 500, color),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
