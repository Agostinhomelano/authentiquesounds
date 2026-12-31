import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'icon_paths.dart';
import 'theme.dart';
import 'wide.dart';

class AppIcon extends StatelessWidget {
  const AppIcon(
    this.name, {
    super.key,
    this.size = 22,
    this.color = AppColors.text,
  });

  final String name;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final filled = filledIcons[name];
    final paint = filled != null
        ? 'fill="#fff"'
        : 'fill="none" stroke="#fff" stroke-width="${name == 'dots' ? 3 : 1.8}" '
              'stroke-linecap="round" stroke-linejoin="round"';
    return SvgPicture.string(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" $paint>'
      '${filled ?? strokeIcons[name]}</svg>',
      width: size,
      height: size,
      excludeFromSemantics: true,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}

/// Bouton rond avec une icône. Toujours un nom, lu par les lecteurs d'écran.
class RoundButton extends StatelessWidget {
  const RoundButton(
    this.icon,
    this.label,
    this.onPressed, {
    super.key,
    this.background,
    this.color = AppColors.text,
    this.size = 44,
    this.iconSize = 22,
  });

  final String icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? background;
  final Color color;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    tooltip: label,
    padding: EdgeInsets.zero,
    constraints: BoxConstraints.tightFor(width: size, height: size),
    style: IconButton.styleFrom(
      backgroundColor: background,
      minimumSize: Size.square(size),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: AppIcon(icon, size: iconSize, color: color),
  );
}

class AppButton extends StatelessWidget {
  const AppButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon,
    this.secondary = false,
    this.busy = false,
    this.fill,
    this.ink,
  });

  final String label;
  final VoidCallback? onPressed;
  final String? icon;
  final bool secondary;
  final bool busy;

  /// Couleurs du fond et du texte, pour un état particulier.
  final Color? fill;
  final Color? ink;

  @override
  Widget build(BuildContext context) {
    final color = ink ?? (secondary ? AppColors.text : AppColors.ebony);
    return FilledButton(
      onPressed: busy ? null : onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(50),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        backgroundColor:
            fill ?? (secondary ? AppColors.surfaceHigh : AppColors.amber),
        disabledBackgroundColor: secondary
            ? AppColors.surface
            : AppColors.copper,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      child: busy
          ? SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: color),
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  AppIcon(icon!, size: 19, color: color),
                  const SizedBox(width: 9),
                ],
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: body(15, 700, color),
                  ),
                ),
              ],
            ),
    );
  }
}

class LinkButton extends StatelessWidget {
  const LinkButton(this.label, this.onPressed, {super.key});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.symmetric(horizontal: 6),
    ),
    child: Text(
      label,
      style: body(
        14.5,
        600,
        onPressed == null ? AppColors.textSoft : AppColors.amber,
      ),
    ),
  );
}

/// Champ avec son nom au-dessus, et son aide ou son erreur en dessous.
class _FieldFrame extends StatelessWidget {
  const _FieldFrame({
    required this.label,
    required this.child,
    this.icon,
    this.hint,
    this.error,
    this.trailing,
  });

  final String label;
  final Widget child;
  final String? icon;
  final String? hint;
  final String? error;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ExcludeSemantics(
        child: Text(label, style: body(13, 600, AppColors.textSoft)),
      ),
      const SizedBox(height: 6),
      Container(
        constraints: const BoxConstraints(minHeight: 51),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: error != null ? AppColors.error : AppColors.line,
            width: 1.5,
          ),
        ),
        child: Row(
          children: [
            if (icon != null) ...[
              AppIcon(icon!, size: 19, color: AppColors.textSoft),
              const SizedBox(width: 10),
            ],
            Expanded(child: child),
            ?trailing,
          ],
        ),
      ),
      if ((error ?? hint) != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            error ?? hint!,
            style: body(
              12.5,
              500,
              error != null ? AppColors.error : AppColors.textSoft,
            ),
          ),
        ),
    ],
  );
}

class AppField extends StatefulWidget {
  const AppField(
    this.label,
    this.controller, {
    super.key,
    this.icon,
    this.placeholder,
    this.hint,
    this.error,
    this.password = false,
    this.keyboard,
    this.autofill,
    this.capitalization = TextCapitalization.none,
    this.onSubmitted,
    this.lines = 1,
  });

  final String label;
  final TextEditingController controller;

  /// Hauteur de départ. À partir de deux, le champ grandit avec le texte.
  final int lines;
  final String? icon;
  final String? placeholder;
  final String? hint;
  final String? error;
  final bool password;
  final TextInputType? keyboard;
  final String? autofill;
  final TextCapitalization capitalization;
  final VoidCallback? onSubmitted;

  @override
  State<AppField> createState() => _AppFieldState();
}

class _AppFieldState extends State<AppField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) => _FieldFrame(
    label: widget.label,
    icon: widget.icon,
    hint: widget.hint,
    error: widget.error,
    trailing: widget.password
        ? RoundButton(
            _hidden ? 'hide' : 'check',
            _hidden ? 'Afficher le mot de passe' : 'Masquer le mot de passe',
            () => setState(() => _hidden = !_hidden),
            color: AppColors.textSoft,
            iconSize: 19,
          )
        : null,
    child: Semantics(
      label: widget.label,
      child: TextField(
        controller: widget.controller,
        obscureText: widget.password && _hidden,
        minLines: widget.lines,
        maxLines: widget.lines == 1 ? 1 : null,
        keyboardType: widget.lines > 1
            ? TextInputType.multiline
            : widget.keyboard,
        textCapitalization: widget.capitalization,
        autocorrect: false,
        autofillHints: widget.autofill == null ? null : [widget.autofill!],
        textInputAction: widget.lines > 1
            ? TextInputAction.newline
            : widget.onSubmitted == null
            ? TextInputAction.next
            : TextInputAction.done,
        onSubmitted: (_) => widget.onSubmitted?.call(),
        style: body(16),
        decoration: InputDecoration(
          border: InputBorder.none,
          hintText: widget.placeholder,
          hintStyle: body(16, 400, AppColors.textSoft),
        ),
      ),
    ),
  );
}

/// Un choix dans une liste, ouverte en bas de l'écran.
class SelectField<T> extends StatelessWidget {
  const SelectField(
    this.label, {
    super.key,
    required this.value,
    required this.options,
    required this.textOf,
    required this.onChanged,
    this.placeholder = 'Choisir',
    this.noneLabel,
    this.hint,
    this.error,
  });

  final String label;
  final T? value;

  /// Vide tant que le choix précédent n'est pas fait.
  final List<T>? options;
  final String Function(T) textOf;
  final ValueChanged<T?> onChanged;
  final String placeholder;

  /// Ajoute une première ligne « aucun choix ».
  final String? noneLabel;
  final String? hint;
  final String? error;

  Future<void> _open(BuildContext context) async {
    final choice = await showModalBottomSheet<(T?,)>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .7,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Text(label, style: title(22)),
              ),
              if (noneLabel != null)
                _row(context, noneLabel!, value == null, (null,)),
              for (final option in options!)
                _row(context, textOf(option), option == value, (option,)),
              if (options!.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'Aucun choix disponible.',
                    style: body(15, 400, AppColors.textSoft),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (choice != null) onChanged(choice.$1);
  }

  Widget _row(BuildContext context, String text, bool on, (T?,) result) =>
      ListTile(
        title: Text(text, style: body(16, on ? 700 : 400)),
        trailing: on ? const AppIcon('check', color: AppColors.amber) : null,
        onTap: () => Navigator.pop(context, result),
      );

  @override
  Widget build(BuildContext context) {
    final text = value != null ? textOf(value as T) : null;
    return Semantics(
      button: true,
      enabled: options != null,
      label: label,
      value: text ?? noneLabel ?? placeholder,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: options == null ? null : () => _open(context),
        child: _FieldFrame(
          label: label,
          hint: hint,
          error: error,
          trailing: const AppIcon('down', size: 18, color: AppColors.textSoft),
          child: ExcludeSemantics(
            child: Text(
              text ?? noneLabel ?? placeholder,
              style: body(
                16,
                400,
                text != null ? AppColors.text : AppColors.textSoft,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Une date, choisie dans le calendrier du téléphone. Rien à taper.
class DateField extends StatelessWidget {
  const DateField(
    this.label, {
    super.key,
    required this.value,
    required this.textOf,
    required this.onChanged,
    this.error,
  });

  final String label;
  final DateTime? value;
  final String Function(DateTime) textOf;

  /// Reçoit le jour choisi, ou rien quand on l'efface.
  final ValueChanged<DateTime?> onChanged;
  final String? error;

  Future<void> _open(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final today = DateUtils.dateOnly(DateTime.now());
    final start = DateTime(today.year - 1);
    final day = await showDatePicker(
      context: context,
      initialDate: value ?? today,
      firstDate: value != null && value!.isBefore(start) ? value! : start,
      lastDate: DateTime(today.year + 5, 12, 31),
      initialEntryMode: DatePickerEntryMode.calendarOnly,
      helpText: 'Choisis le jour',
      confirmText: 'Choisir',
      cancelText: 'Annuler',
    );
    if (day != null) onChanged(day);
  }

  @override
  Widget build(BuildContext context) {
    final text = value == null ? null : textOf(value!);
    return _FieldFrame(
      label: label,
      icon: 'calendar',
      error: error,
      trailing: value == null
          ? null
          : RoundButton(
              'x',
              'Effacer la date',
              () => onChanged(null),
              color: AppColors.textSoft,
              iconSize: 18,
            ),
      child: Semantics(
        button: true,
        label: label,
        value: text,
        excludeSemantics: true,
        onTap: () => _open(context),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _open(context),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.centerLeft,
            child: Text(
              text ?? 'Choisir un jour',
              style: body(
                16,
                400,
                text != null ? AppColors.text : AppColors.textSoft,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Un nombre sur fond rouge : ce qui est nouveau ou attend une réponse.
class CountPill extends StatelessWidget {
  const CountPill(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
    label: count == 1 ? '1 nouveauté' : '$count nouveautés',
    excludeSemantics: true,
    child: Container(
      constraints: const BoxConstraints(minWidth: 18),
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.alert,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textScaler: TextScaler.noScaling,
        style: body(11, 700, Colors.white).copyWith(height: 1),
      ),
    ),
  );
}

/// La pastille au coin d'une icône. Rien à zéro.
class Badged extends StatelessWidget {
  const Badged(this.count, this.child, {super.key});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      child,
      if (count > 0)
        Positioned(
          left: 13,
          top: -6,
          child: UnconstrainedBox(child: CountPill(count)),
        ),
    ],
  );
}

/// « Nouveau », à côté d'un chant ou d'un événement pas encore ouvert.
class NewMark extends StatelessWidget {
  const NewMark({super.key});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 5,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: const BoxDecoration(
          color: AppColors.alert,
          shape: BoxShape.circle,
        ),
      ),
      Text('Nouveau', style: body(12.5, 700)),
    ],
  );
}

class ChoiceButton extends StatelessWidget {
  const ChoiceButton(
    this.label,
    this.selected,
    this.onTap, {
    super.key,
    this.count = 0,
  });

  /// Ce qui est nouveau derrière ce choix.
  final int count;

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: Material(
      color: selected ? AppColors.amber : AppColors.surfaceHigh,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 7,
            children: [
              Flexible(
                child: Text(
                  label,
                  style: body(
                    13,
                    selected ? 700 : 500,
                    selected ? AppColors.ebony : AppColors.text,
                  ),
                ),
              ),
              if (count > 0) CountPill(count),
            ],
          ),
        ),
      ),
    ),
  );
}

class Pill extends StatelessWidget {
  const Pill(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: AppColors.surfaceHigh,
      borderRadius: BorderRadius.circular(9),
    ),
    child: Text(label, style: body(12, 600, AppColors.textSoft)),
  );
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );
}

class InfoPanel extends StatelessWidget {
  const InfoPanel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Panel(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppIcon('info', size: 20, color: AppColors.honey),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: body(13.5, 400, AppColors.textSoft))),
      ],
    ),
  );
}

/// Une erreur, avec la possibilité de réessayer.
class ErrorPanel extends StatelessWidget {
  const ErrorPanel(this.message, {super.key, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF3A1A12),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const AppIcon('warn', size: 20, color: AppColors.error),
          const SizedBox(width: 12),
          Expanded(child: Text(message, style: body(14, 500))),
          if (onRetry != null) LinkButton('Réessayer', onRetry),
        ],
      ),
    ),
  );
}

class BackHeader extends StatelessWidget {
  const BackHeader(this.text, {super.key, required this.onBack, this.subtitle});

  final String text;
  final String? subtitle;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Transform.translate(
        offset: const Offset(-12, 0),
        child: RoundButton('back', 'Retour', onBack),
      ),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(header: true, child: Text(text, style: title(22))),
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  subtitle!,
                  style: body(13, 500, AppColors.textSoft),
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

/// Pochette dessinée, toujours la même pour un chant donné.
class Cover extends StatelessWidget {
  const Cover(this.id, {super.key, this.size = 56, this.radius = 12});

  final String id;
  final double size;
  final double radius;

  static const _names = [
    'croix',
    'partition',
    'choeur',
    'violon',
    'vagues',
    'livre',
  ];

  static String assetOf(String id) {
    final index = id.codeUnits.fold(0, (sum, c) => sum + c) % _names.length;
    return 'assets/art/${_names[index]}.svg';
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: SvgPicture.asset(
      assetOf(id),
      width: size,
      height: size,
      excludeFromSemantics: true,
    ),
  );
}

class Emblem extends StatelessWidget {
  const Emblem(this.size, {super.key});

  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/art/embleme.svg',
    width: size,
    height: size,
    semanticsLabel: 'Emblème de l’Église',
  );
}

/// Le logo de l'application, le même que son icône sur le téléphone.
class AppLogo extends StatelessWidget {
  const AppLogo(this.size, {super.key});

  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/icon/icone.svg',
    width: size,
    height: size,
    excludeFromSemantics: true,
  );
}

class Wordmark extends StatelessWidget {
  const Wordmark(this.size, {super.key});

  final double size;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      text: 'Authentic\n',
      children: [
        TextSpan(
          text: 'Sounds',
          style: const TextStyle(color: AppColors.amber),
        ),
      ],
    ),
    textAlign: TextAlign.center,
    style: title(size).copyWith(height: .98),
  );
}

/// Page qui défile, centrée sur les grands écrans, avec le dégradé de bois en option.
class AppPage extends StatelessWidget {
  const AppPage({
    super.key,
    required this.children,
    this.wood = 0,
    this.onRefresh,
    this.bottom,
    this.broad = false,
  });

  final List<Widget> children;

  /// Une page de chants profite d'un grand écran. Un formulaire reste étroit.
  final bool broad;
  final double wood;
  final Future<void> Function()? onRefresh;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    final wide = WideScreen.of(context);
    final side = wide ? 32.0 : 20.0;
    final limit = BoxConstraints(
      maxWidth: !wide
          ? 600
          : broad
          ? 1180
          : 700,
    );
    // Tout reste construit : un long formulaire garde son état en défilant.
    // Il défile sur toute la largeur, même avec la souris sur le côté.
    final list = SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(side, 16, side, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: limit,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
    return Scaffold(
      body: Stack(
        children: [
          if (wood > 0)
            Container(
              height: wood,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [AppColors.copper, AppColors.brown, AppColors.ebony],
                  stops: [0, .55, 1],
                ),
              ),
            ),
          SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: onRefresh == null
                      ? list
                      : RefreshIndicator(onRefresh: onRefresh!, child: list),
                ),
                if (bottom != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(side, 8, side, 16),
                    child: Center(
                      heightFactor: 1,
                      child: ConstrainedBox(constraints: limit, child: bottom),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

void showMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
