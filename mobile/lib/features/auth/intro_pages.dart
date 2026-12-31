import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/loading.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'session.dart';

/// Le temps de voir l'ouverture. Court : on vient pour chanter.
final openingTimeProvider = Provider((_) => const Duration(milliseconds: 1600));

/// Vrai quand l'ouverture animée est finie.
class _Opening extends Notifier<bool> {
  @override
  bool build() {
    final time = ref.watch(openingTimeProvider);
    if (time == Duration.zero) return true;
    final timer = Timer(time, () => state = true);
    ref.onDispose(timer.cancel);
    return false;
  }
}

final openingProvider = NotifierProvider<_Opening, bool>(_Opening.new);

class SplashPage extends StatelessWidget {
  const SplashPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.brown,
    body: Stack(
      fit: StackFit.expand,
      children: [
        SvgPicture.asset(
          'assets/art/ouies.svg',
          fit: BoxFit.cover,
          excludeFromSemantics: true,
        ),
        // Rétrécit sur un très petit écran ou un téléphone couché.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            children: [
              const Appear(from: .7, child: Emblem(168)),
              const SizedBox(height: 26),
              const Appear(after: .2, child: Wordmark(52)),
              const SizedBox(height: 26),
              Appear(
                after: .35,
                child: Text(
                  'Église Nouvelle Apostolat Authentique\nRDC',
                  textAlign: TextAlign.center,
                  style: body(14.5, 500, AppColors.textOnWood),
                ),
              ),
              const SizedBox(height: 30),
              const SoundLoader(size: 34),
            ],
          ),
        ),
      ],
    ),
  );
}

class IntroPage extends ConsumerWidget {
  const IntroPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> visit() async {
      await ref.read(sessionProvider.notifier).visit();
      if (context.mounted) context.go('/home');
    }

    final height = MediaQuery.sizeOf(context).height;
    return Scaffold(
      body: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: height * .48,
            child: SvgPicture.asset(
              'assets/art/violon.svg',
              fit: BoxFit.cover,
              excludeFromSemantics: true,
            ),
          ),
          // Un peu plus haut que l'image, pour couvrir aussi son bord.
          Container(
            height: height * .48 + 2,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  AppColors.ebony.withValues(alpha: 0),
                  AppColors.ebony.withValues(alpha: 0),
                  AppColors.ebony,
                ],
                stops: const [0, .72, .98],
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: LayoutBuilder(
                  builder: (context, box) => SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: box.maxHeight - 24,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(height: height * .3),
                          Text(
                            'Écoute ta voix, suis les paroles.',
                            style: title(36),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Soprano, alto, ténor ou basse : les chants de '
                            'l’Église, réunis au même endroit.',
                            style: body(16, 400, AppColors.textSoft),
                          ),
                          const SizedBox(height: 28),
                          AppButton(
                            'Créer mon compte',
                            onPressed: () => context.push('/signup'),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: AppButton(
                                  'Se connecter',
                                  secondary: true,
                                  onPressed: () => context.push('/login'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: AppButton(
                                  'Visiter sans compte',
                                  secondary: true,
                                  onPressed: visit,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
