import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';

typedef LyricsAction = ({
  String label,
  String done,
  Future<void> Function(String text, String translation) save,
});

/// Page pour corriger des paroles. `actions` : une façon d'enregistrer par
/// bouton, la principale d'abord.
Future<void> editLyrics(
  BuildContext context, {
  required String song,
  required String text,
  required String translation,
  required List<LyricsAction> actions,
  required String note,
  String title = 'Corriger les paroles',
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        _LyricsEditor(title, song, text, translation, actions, note),
  ),
);

class _LyricsEditor extends ConsumerStatefulWidget {
  const _LyricsEditor(
    this.title,
    this.song,
    this.text,
    this.translation,
    this.actions,
    this.note,
  );

  final String title;
  final String song;
  final String text;
  final String translation;
  final List<LyricsAction> actions;
  final String note;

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
    final long = 'Trop long : 20 000 lettres au plus.';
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
      showMessage(context, action.done);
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
          'Laisse une ligne vide entre deux strophes.',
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
        AppField(
          'Traduction (facultative)',
          _translation,
          lines: 3,
          capitalization: TextCapitalization.sentences,
          error: fieldError('translation'),
        ),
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
        Text(widget.note, style: body(13, 400, AppColors.textSoft)),
      ],
    ),
  );
}
