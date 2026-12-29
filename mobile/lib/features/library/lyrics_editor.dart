import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';

typedef LyricsAction = ({
  String label,

  /// Dit une fois enregistré ; rien si la page suivante le montre.
  String? done,
  Future<void> Function(String text, String translation) save,
});

/// Pour demander aussi la langue du texte et celle de la traduction.
typedef Languages = ({
  TextEditingController text,
  TextEditingController translation,
});

/// Page pour corriger des paroles. `actions` : une façon d'enregistrer par
/// bouton, la principale d'abord.
Future<void> editLyrics(
  BuildContext context, {
  required String song,
  required String text,
  required String translation,
  required List<LyricsAction> actions,
  String title = 'Corriger les paroles',
  Languages? languages,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        _LyricsEditor(title, song, text, translation, actions, languages),
  ),
);

class _LyricsEditor extends ConsumerStatefulWidget {
  const _LyricsEditor(
    this.title,
    this.song,
    this.text,
    this.translation,
    this.actions,
    this.languages,
  );

  final String title;
  final String song;
  final String text;
  final String translation;
  final List<LyricsAction> actions;
  final Languages? languages;

  @override
  ConsumerState<_LyricsEditor> createState() => _LyricsEditorState();
}

class _LyricsEditorState extends ConsumerState<_LyricsEditor> with FormSending {
  late final _text = TextEditingController(text: widget.text);
  late final _translation = TextEditingController(text: widget.translation);
  int _chosen = 0;

  bool get _changed =>
      _text.text != widget.text || _translation.text != widget.translation;

  @override
  void dispose() {
    _text.dispose();
    _translation.dispose();
    super.dispose();
  }

  void _save(int index) {
    _chosen = index;
    final (text, translation) = (_text.text.trim(), _translation.text.trim());
    final long = 'Texte trop long (20 000 caractères maximum).';
    if (text.isEmpty || text.length > 20000 || translation.length > 20000) {
      refuse({
        if (text.isEmpty) 'text': 'À remplir.',
        if (text.length > 20000) 'text': long,
        if (translation.length > 20000) 'translation': long,
      });
      return;
    }
    submit(() async {
      final action = widget.actions[index];
      await action.save(text, translation);
      if (!mounted) return;
      if (action.done case final done?) showMessage(context, done);
      Navigator.pop(context);
    });
  }

  Future<void> _leave() async {
    if (busy) return;
    if (_changed) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('Quitter sans enregistrer ?', style: title(21)),
          actions: [
            LinkButton('Continuer', () => Navigator.pop(context, false)),
            LinkButton('Quitter', () => Navigator.pop(context, true)),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) _leave();
    },
    child: AppPage(
      children: [
        BackHeader(widget.title, subtitle: widget.song, onBack: _leave),
        const SizedBox(height: 18),
        Text(
          'Sépare les strophes par une ligne vide.',
          style: body(14, 400, AppColors.textSoft),
        ),
        const SizedBox(height: 14),
        AppField(
          'Paroles',
          _text,
          lines: 8,
          capitalization: TextCapitalization.sentences,
          error: fieldError('text'),
        ),
        const SizedBox(height: 14),
        if (widget.languages case final languages?) ...[
          AppField(
            'Langue (facultative)',
            languages.text,
            placeholder: 'Lingala',
            capitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: 14),
        ],
        AppField(
          'Traduction (facultative)',
          _translation,
          lines: 3,
          capitalization: TextCapitalization.sentences,
          error: fieldError('translation'),
        ),
        if (widget.languages case final languages?) ...[
          const SizedBox(height: 14),
          AppField(
            'Langue de la traduction (facultative)',
            languages.translation,
            placeholder: 'Français',
            capitalization: TextCapitalization.sentences,
          ),
        ],
        const SizedBox(height: 18),
        if (error != null && error!.fields.isEmpty) ...[
          ErrorPanel(error!.message),
          const SizedBox(height: 14),
        ],
        for (final (index, action) in widget.actions.indexed) ...[
          AppButton(
            action.label,
            secondary: index > 0,
            busy: busy && _chosen == index,
            onPressed: busy ? null : () => _save(index),
          ),
          const SizedBox(height: 10),
        ],
      ],
    ),
  );
}
