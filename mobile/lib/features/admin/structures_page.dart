import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/loading.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';

typedef _Row = Map<String, dynamic>;

/// Une adresse de l'API, relue après chaque ajout ou changement.
final _structureProvider = FutureProvider.autoDispose.family<Object?, String>((
  ref,
  path,
) async {
  final uri = Uri.parse(path);
  return ref.watch(apiProvider).get(uri.path, uri.queryParameters);
});

/// `json` : le nom du champ à envoyer au serveur.
typedef _Place = ({String label, String json, String id});

enum _Kind {
  field('fields', 'Champs apostoliques', 'Nouveau champ apostolique'),
  district('districts', 'Districts', 'Nouveau district'),
  flock('flocks', 'Bergeries', 'Nouvelle bergerie'),
  community('communities', 'Communautés', 'Nouvelle communauté');

  const _Kind(this.path, this.plural, this.create);

  final String path;
  final String plural;
  final String create;
}

/// Champs, puis districts d'un champ, puis bergeries et communautés d'un
/// district. Rien ne se supprime : on archive, et le passé reste lisible.
class StructuresPage extends ConsumerWidget {
  const StructuresPage({super.key, this.field, this.district});

  final String? field;
  final String? district;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final parentPath = district != null
        ? 'districts/$district/'
        : field != null
        ? 'fields/$field/'
        : null;
    final parent = parentPath == null
        ? null
        : ref.watch(_structureProvider(parentPath)).value as _Row?;
    final kinds = district != null
        ? [_Kind.flock, _Kind.community]
        : [field != null ? _Kind.district : _Kind.field];
    return AppPage(
      children: [
        BackHeader(
          parentPath == null
              ? 'Structures de l’Église'
              : parent?['name'] as String? ?? '…',
          subtitle: switch ((field, district)) {
            (_, String()) => 'District',
            (String(), _) => 'Champ apostolique',
            _ => 'Ces listes sont proposées à l’inscription.',
          },
          onBack: () => goBack(context, '/structures'),
        ),
        for (final kind in kinds) ...[
          const SizedBox(height: 24),
          _Section(
            kind,
            parentName: district != null ? 'district' : 'field',
            parentId: district ?? field,
          ),
        ],
      ],
    );
  }
}

class _Section extends ConsumerWidget {
  const _Section(this.kind, {required this.parentName, this.parentId});

  final _Kind kind;
  final String parentName;
  final String? parentId;

  String get _parent => parentId == null ? '' : '&$parentName=$parentId';
  String get _path => '${kind.path}/?archived=true$_parent';

  Future<void> _edit(BuildContext context, [_Row? row]) =>
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: AppColors.surface,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => _StructureForm(
          kind,
          row: row,
          parent: {if (parentId != null) parentName: parentId},
        ),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(_structureProvider(_path));
    final rows = (list.value as List?)?.cast<_Row>();
    final flocks = kind != _Kind.community
        ? null
        : (ref.watch(_structureProvider('flocks/?archived=true$_parent')).value
                  as List?)
              ?.cast<_Row>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(kind.plural, style: body(17, 700)),
        const SizedBox(height: 12),
        if (rows == null && list.hasError)
          ErrorPanel(
            '${list.error}',
            onRetry: () => ref.invalidate(_structureProvider(_path)),
          )
        else if (rows == null)
          const LoadingRows()
        else ...[
          if (rows.isEmpty)
            Text(
              'Rien pour le moment.',
              style: body(15, 400, AppColors.textSoft),
            ),
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _line(context, row, flocks),
            ),
        ],
        const SizedBox(height: 8),
        AppButton(
          kind.create,
          icon: 'plus',
          secondary: true,
          onPressed: () => _edit(context),
        ),
      ],
    );
  }

  Widget _line(BuildContext context, _Row row, List<_Row>? flocks) {
    final archived = row['is_archived'] as bool;
    // Communauté : on montre sa bergerie, si elle en a une.
    final flock =
        flocks
                ?.where((flock) => flock['id'] == row['flock'])
                .firstOrNull?['name']
            as String?;
    final next = switch (kind) {
      _Kind.field => '/structures/field/${row['id']}',
      _Kind.district => '/structures/district/${row['id']}',
      _ => null,
    };
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () =>
            next == null ? _edit(context, row) : openPage(context, next),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  row['name'] as String,
                  style: body(
                    15.5,
                    500,
                    archived ? AppColors.textSoft : AppColors.text,
                  ),
                ),
              ),
              if (flock != null) Flexible(child: Pill(flock)),
              if (archived) const Pill('Archivé'),
              RoundButton(
                'edit',
                'Modifier ${row['name']}',
                () => _edit(context, row),
                color: AppColors.textSoft,
                iconSize: 19,
              ),
              if (next != null) const AppIcon('right', size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ajout ou modification. Après un ajout, le formulaire reste ouvert :
/// on peut écrire une longue liste d'un coup.
class _StructureForm extends ConsumerStatefulWidget {
  const _StructureForm(this.kind, {required this.parent, this.row});

  final _Kind kind;
  final Map<String, dynamic> parent;
  final _Row? row;

  @override
  ConsumerState<_StructureForm> createState() => _StructureFormState();
}

class _StructureFormState extends ConsumerState<_StructureForm>
    with FormSending {
  late final _name = TextEditingController(
    text: widget.row?['name'] as String?,
  );
  late var _place =
      (widget.row?['flock'] ??
              widget.row?['district'] ??
              widget.row?['field'] ??
              widget.parent['district'])
          as String?;

  /// Ce qu'il faut envoyer quand la place change.
  Map<String, dynamic>? _moved;
  String? _added;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _send(Map<String, dynamic> json, String done, {bool close = true}) =>
      submit(() async {
        final api = ref.read(apiProvider);
        final path = '${widget.kind.path}/';
        final row = widget.row;
        if (row == null) {
          await api.post(path, json);
        } else {
          await api.patch('$path${row['id']}/', json);
        }
        ref.invalidate(_structureProvider);
        if (!mounted) return;
        if (close) {
          showMessage(context, done);
          Navigator.pop(context);
        } else {
          setState(() {
            _added = done;
            _name.clear();
          });
        }
      });

  void _save() {
    final name = _name.text.trim();
    setState(() => _added = null);
    if (name.isEmpty) {
      refuse({'name': 'À remplir.'});
      return;
    }
    _send(
      {
        if (_moved != null)
          ..._moved!
        else if (widget.row == null)
          ...widget.parent,
        'name': name,
      },
      widget.row == null
          ? '« $name » est ajouté.'
          : 'Modification enregistrée.',
      close: widget.row != null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final archived = row?['is_archived'] as bool? ?? false;
    final message = error == null
        ? null
        : fieldError('name') ??
              fieldError('flock') ??
              fieldError('district') ??
              fieldError('__all__') ??
              error!.message;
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
              row == null ? widget.kind.create : 'Modifier',
              style: title(22),
            ),
            const SizedBox(height: 16),
            AppField(
              'Nom',
              _name,
              capitalization: TextCapitalization.words,
              error: message,
              hint: _added,
              onSubmitted: _save,
            ),
            if (widget.kind == _Kind.community ||
                row != null && widget.kind != _Kind.field) ...[
              const SizedBox(height: 14),
              _placeField(),
            ],
            const SizedBox(height: 18),
            AppButton(
              row == null ? 'Ajouter' : 'Enregistrer',
              busy: busy,
              onPressed: _save,
            ),
            const SizedBox(height: 10),
            if (row == null)
              AppButton(
                'Terminé',
                secondary: true,
                onPressed: () => Navigator.pop(context),
              )
            else
              AppButton(
                archived ? 'Remettre dans la liste' : 'Archiver',
                secondary: true,
                onPressed: busy
                    ? null
                    : () => _send(
                        {'is_archived': !archived},
                        archived
                            ? '« ${row['name']} » est de nouveau proposé.'
                            : '« ${row['name']} » n’est plus proposé.',
                      ),
              ),
          ],
        ),
      ),
    );
  }

  /// Tous les endroits possibles, sur une seule liste : une bergerie et un
  /// district choisis à part pourraient se contredire.
  List<_Place>? _places() {
    List<_Row>? read(String path) =>
        (ref.watch(_structureProvider('$path/?archived=true')).value as List?)
            ?.cast<_Row>();
    final row = widget.row;
    final fields = read('fields');
    if (fields == null) return null;
    bool usable(_Row place, String key) =>
        place['is_archived'] == false || place['id'] == row?[key];
    if (widget.kind == _Kind.district) {
      return [
        for (final field in fields)
          if (usable(field, 'field'))
            (
              label: field['name'] as String,
              json: 'field',
              id: field['id'] as String,
            ),
      ];
    }
    final districts = read('districts');
    if (districts == null) return null;
    final flocks = widget.kind == _Kind.community ? read('flocks') : <_Row>[];
    if (flocks == null) return null;
    final only = row == null ? widget.parent['district'] : null;
    return [
      for (final field in fields)
        for (final district in districts)
          if (district['field'] == field['id'] &&
              (only == null || district['id'] == only)) ...[
            if (usable(district, 'district'))
              (
                label: only != null
                    ? 'Directement dans le district'
                    : '${field['name']} › ${district['name']}',
                json: 'district',
                id: district['id'] as String,
              ),
            for (final flock in flocks)
              if (flock['district'] == district['id'] && usable(flock, 'flock'))
                (
                  label: only != null
                      ? flock['name'] as String
                      : '${field['name']} › ${district['name']} › '
                            '${flock['name']}',
                  json: 'flock',
                  id: flock['id'] as String,
                ),
          ],
    ];
  }

  Widget _placeField() {
    final places = _places();
    return SelectField<_Place>(
      switch (widget.kind) {
        _Kind.district => 'Champ apostolique',
        _Kind.flock => 'District',
        _ => 'Rattachée à',
      },
      value: places?.where((place) => place.id == _place).firstOrNull,
      options: places,
      textOf: (place) => place.label,
      onChanged: (place) => setState(() {
        _place = place!.id;
        _moved = switch (place.json) {
          'district' when widget.kind == _Kind.community => {
            'district': place.id,
            'flock': null,
          },
          final key => {key: place.id},
        };
      }),
      hint: widget.kind == _Kind.flock ? 'Ses communautés la suivent.' : null,
    );
  }
}
