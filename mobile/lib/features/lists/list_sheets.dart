import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../auth/session.dart';
import '../library/models.dart';
import '../library/work_widgets.dart';
import 'lists.dart';

Future<T?> _open<T>(BuildContext context, Widget sheet) =>
    showModalBottomSheet<T>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => sheet,
    );

/// Fait un changement, et dit pourquoi s'il est refusé.
Future<void> tryChange(
  BuildContext context,
  Future<void> Function() change,
) async {
  try {
    await change();
  } on ApiException catch (error) {
    if (context.mounted) showMessage(context, error.message);
  }
}

/// Crée une liste, ou change son nom, sa date et qui la voit.
Future<SongList?> openListForm(
  BuildContext context, {
  SongList? list,
  bool activity = false,
  Work? work,
}) => _open<SongList>(context, _ListForm(list, activity, work));

/// Range un chant dans ses listes. Il faut un compte.
void addToList(BuildContext context, WidgetRef ref, Work work) {
  if (ref.read(sessionProvider).member == null) {
    showMessage(context, 'Connecte-toi pour créer des playlists.');
    openPage(context, '/login');
    return;
  }
  ref.read(listsProvider.notifier).refreshQuietly();
  _open<void>(context, _ChooseLists(work));
}

class _ChooseLists extends ConsumerWidget {
  const _ChooseLists(this.work);

  final Work work;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(listsProvider);
    final mine = lists.value?.where((list) => list.mine);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text('Ajouter à une liste', style: title(22)),
            const SizedBox(height: 4),
            Text(work.title, style: body(14, 500, AppColors.textSoft)),
            const SizedBox(height: 12),
            if (mine == null)
              lists.hasError
                  ? ErrorPanel(
                      '${lists.error}',
                      onRetry: () => ref.invalidate(listsProvider),
                    )
                  : const Center(child: CircularProgressIndicator())
            else if (mine.isEmpty)
              Text(
                'Aucune liste pour le moment.',
                style: body(15, 400, AppColors.textSoft),
              )
            else
              for (final list in mine) _line(context, ref, list),
            const SizedBox(height: 14),
            AppButton(
              'Nouvelle liste',
              icon: 'plus',
              onPressed: () async {
                final made = await openListForm(context, work: work);
                if (made == null || !context.mounted) return;
                showMessage(context, 'Ajouté à « ${made.title} ».');
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _line(BuildContext context, WidgetRef ref, SongList list) {
    final present = list.works.contains(work.id);
    return MergeSemantics(
      child: Semantics(
        checked: present,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => tryChange(
            context,
            () => ref
                .read(listsProvider.notifier)
                .put(list, work.id, present: !present),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(list.title, style: body(15.5, 600)),
                      Text(
                        [
                          list.isActivity ? 'Événement' : 'Playlist',
                          ?list.day,
                        ].join(' · '),
                        style: body(13, 400, AppColors.textSoft),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                SongMark(present),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Coché : le chant est dans la liste.
class SongMark extends StatelessWidget {
  const SongMark(this.present, {super.key});

  final bool present;

  @override
  Widget build(BuildContext context) => Container(
    width: 34,
    height: 34,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: present ? AppColors.amber : null,
      border: present ? null : Border.all(color: AppColors.line, width: 1.5),
    ),
    child: AppIcon(
      present ? 'check' : 'plus',
      size: 18,
      color: present ? AppColors.ebony : AppColors.text,
    ),
  );
}

/// Le jour tel que le serveur l'attend : « 2027-01-03 ».
String dayCode(DateTime day) =>
    '${day.year}-${'${day.month}'.padLeft(2, '0')}-'
    '${'${day.day}'.padLeft(2, '0')}';

class _ListForm extends ConsumerStatefulWidget {
  const _ListForm(this.list, this.activity, this.work);

  final SongList? list;
  final bool activity;
  final Work? work;

  @override
  ConsumerState<_ListForm> createState() => _ListFormState();
}

class _ListFormState extends ConsumerState<_ListForm> with FormSending {
  late final _name = TextEditingController(text: widget.list?.title);
  late var _date = widget.list?.date;
  late var _activity = widget.list?.isActivity ?? widget.activity;
  late var _shared = widget.list?.shared ?? false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save(bool canShare) {
    final name = _name.text.trim();
    if (name.isEmpty) {
      refuse({'title': 'À remplir.'});
      return;
    }
    submit(() async {
      final lists = ref.read(listsProvider.notifier);
      final list = widget.list;
      final json = {
        'title': name,
        if (_activity) ...{
          'date': _date == null ? null : dayCode(_date!),
          if (canShare) 'is_shared': _shared,
        },
      };
      SongList? made;
      if (list == null) {
        made = await lists.create({
          'kind': _activity ? 'ACTIVITY' : 'PLAYLIST',
          'works': [?widget.work?.id],
          ...json,
        });
      } else {
        await lists.edit(list, json);
      }
      if (mounted) Navigator.pop(context, made);
    });
  }

  Future<void> _delete(SongList list) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Supprimer « ${list.title} » ?', style: title(21)),
        content: Text(
          'Les chants resteront dans la bibliothèque.',
          style: body(14.5, 400, AppColors.textSoft),
        ),
        actions: [
          LinkButton('Garder', () => Navigator.pop(context, false)),
          LinkButton('Supprimer', () => Navigator.pop(context, true)),
        ],
      ),
    );
    if (sure != true) return;
    await submit(() async {
      await ref.read(listsProvider.notifier).delete(list);
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.list;
    final canShare = ref.watch(sessionProvider).member?.canPublish ?? false;
    final problem = fieldError('title') ?? fieldError('date');
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              list == null ? 'Nouvelle liste' : 'Modifier la liste',
              style: title(22),
            ),
            const SizedBox(height: 14),
            if (list == null) ...[
              ChoiceStrip([
                ChoiceButton(
                  'Ma playlist',
                  !_activity,
                  () => setState(() => _activity = false),
                ),
                ChoiceButton(
                  'Un événement',
                  _activity,
                  () => setState(() => _activity = true),
                ),
              ]),
              const SizedBox(height: 8),
              Text(
                _activity
                    ? 'Les chants d’un concert, d’une répétition ou d’un culte.'
                    : 'Les chants que tu écoutes ou que tu prépares.',
                style: body(13.5, 400, AppColors.textSoft),
              ),
              const SizedBox(height: 14),
            ],
            if (error != null && problem == null) ...[
              ErrorPanel(error!.message),
              const SizedBox(height: 14),
            ],
            AppField(
              'Nom',
              _name,
              placeholder: _activity ? 'Concert de janvier' : 'Je prépare',
              capitalization: TextCapitalization.sentences,
              error: fieldError('title'),
              onSubmitted: _activity ? null : () => _save(canShare),
            ),
            if (_activity) ...[
              const SizedBox(height: 14),
              DateField(
                'Date (facultative)',
                value: _date,
                textOf: writeDay,
                error: fieldError('date'),
                onChanged: (day) => setState(() => _date = day),
              ),
              if (canShare) ...[
                const SizedBox(height: 14),
                MergeSemantics(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Partager avec tous les membres',
                              style: body(15.5, 600),
                            ),
                            Text(
                              'Visible par tous, modifiable par toi.',
                              style: body(13, 400, AppColors.textSoft),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Switch(
                        value: _shared,
                        onChanged: (value) => setState(() => _shared = value),
                      ),
                    ],
                  ),
                ),
              ],
            ],
            const SizedBox(height: 18),
            AppButton(
              list == null ? 'Créer' : 'Enregistrer',
              busy: busy,
              onPressed: () => _save(canShare),
            ),
            if (list != null) ...[
              const SizedBox(height: 10),
              AppButton(
                'Supprimer la liste',
                icon: 'trash',
                secondary: true,
                onPressed: busy ? null : () => _delete(list),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
