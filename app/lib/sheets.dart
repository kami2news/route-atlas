import 'package:atlas_core/atlas_core.dart';
import 'package:km1/km1.dart';
import 'package:material_ui/material_ui.dart';

import 'atlas_data.dart';
import 'atlas_state.dart';
import 'charts.dart';
import 'format.dart';

/// 見本と実在の路線から 1 つ選ぶ。選んだら true。
Future<bool> showRoutePicker(BuildContext context, AtlasState state) async =>
    await showKm1BottomSheet<bool>(
      context: context,
      title: '路線を選ぶ',
      builder: (_) => _RoutePicker(state),
    ) ??
    false;

/// 駅の名前で場所を探す。2 つ目の値は、停留所に足すかどうか。
Future<(Station, bool)?> showStationSearch(
        BuildContext context, AtlasState state) =>
    showKm1BottomSheet<(Station, bool)>(
      context: context,
      title: '駅を探す',
      builder: (_) => _StationSearch(state.data,
          canAdd: state.now.mode != Mode.air),
    );

Future<void> showLayers(BuildContext context, AtlasState state) =>
    showKm1BottomSheet<void>(
      context: context,
      title: '地図に重ねるもの',
      builder: (_) => ListenableBuilder(
        listenable: state,
        builder: (_, _) => Column(children: [
          for (final l in MapLayer.values)
            Km1SettingRow(
              title: l.label,
              description: l.description,
              switchValue: state.layers.contains(l),
              onSwitch: (v) => state.setLayer(l, v),
            ),
        ]),
      ),
    );

Future<void> showStop(BuildContext context, AtlasState state, int index) =>
    showKm1BottomSheet<void>(
      context: context,
      title: '停留所 ${index + 1}',
      builder: (_) => _StopEditor(state, index),
    );

/// 曲がり角を押したとき。
Future<void> showBend(
        BuildContext context, AtlasState state, int section, int index) =>
    showKm1BottomSheet<void>(
      context: context,
      title: '曲がり角',
      builder: (context) {
        Widget action(Km1BIconName icon, String label, VoidCallback run) =>
            Km1ListItem(
                leading: Km1BIcon(icon),
                title: label,
                onTap: () {
                  Navigator.of(context).pop();
                  run();
                });
        final s = state.now;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Km1Space.sm),
            child: Text(
                '${s.stops[section].name} から ${s.stops[section + 1].name} までの途中。'
                '四角を動かすと、線の形が変わります。',
                style: Km1Text.body1
                    .copyWith(color: context.km1.inkSecondary)),
          ),
          action(Km1BIconName.location, 'ここを停留所にする',
              () => state.bendToStop(section, index, 0.15)),
          action(Km1BIconName.delete, '曲がり角をなくす',
              () => state.removeBend(section, index)),
        ]);
      },
    );

/// 区間ごとに造りを選ぶ。
Future<void> showSections(BuildContext context, AtlasState state) =>
    showKm1BottomSheet<void>(
      context: context,
      title: '区間ごとの造り',
      builder: (_) => ListenableBuilder(
          listenable: state, builder: (_, _) => _Sections(state)),
    );

class _Sections extends StatelessWidget {
  const _Sections(this.state);
  final AtlasState state;

  @override
  Widget build(BuildContext context) {
    final s = state.now, c = context.km1;
    final r = state.result;
    if (r == null) return const SizedBox();
    final same = '路線と同じ（${s.structure.label}）';
    // 選ぶ欄は null を「選んでいない」とみなすので、先頭の「路線と同じ」は 0 番にする
    final types = Scenario.structuresOf(s.mode);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.symmetric(vertical: Km1Space.sm),
        child: Text(
            '建設費 ${comma(r.constructionOku)}$nbsp億円。'
            '地図では、地下を破線、既存線を中の白い線で描きます。',
            style: Km1Text.body1.copyWith(color: c.inkSecondary)),
      ),
      for (var i = 0; i < s.stops.length - 1; i++)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Km1Space.sm),
          child: Km1Field(
            label: '${s.stops[i].name} 〜 ${s.stops[i + 1].name}'
                '　${r.sectionKm[i].toStringAsFixed(1)}${nbsp}km・'
                '${comma(r.sectionKm[i] * s.service.okuPerKmOf(i))}$nbsp億円',
            child: Align(
              alignment: Alignment.centerLeft,
              child: Km1Select<int>(
                key: ValueKey((i, s.stops[i].structure, s.structure)),
                width: 240,
                semanticLabel: '${s.stops[i].name} からの造り',
                items: [for (var k = 0; k <= types.length; k++) k],
                labelOf: (k) => k == 0 ? same : types[k - 1].label,
                value: s.stops[i].structure == null
                    ? 0
                    : types.indexOf(s.stops[i].structure!) + 1,
                onChanged: (k) =>
                    state.setSectionStructure(i, k == 0 ? null : types[k - 1]),
              ),
            ),
          ),
        ),
    ]);
  }
}

/// どの停留所の間に何人乗るかの、三角の表。
Future<void> showPairs(BuildContext context, AtlasState state) =>
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(Km1Space.lg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: PairTable(
              stops: [for (final s in state.now.stops) s.name],
              pairs: state.pairsOf(state.now, state.result!)),
        ),
      ),
    );

class _SearchField extends StatelessWidget {
  const _SearchField(
      {required this.label,
      required this.hint,
      required this.onChanged,
      this.autofocus = false});
  final bool autofocus;
  final String label, hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Km1Space.sm),
        child: Km1Field(
          label: label,
          hint: hint,
          child: TextField(autofocus: autofocus, onChanged: onChanged),
        ),
      );
}

class _RoutePicker extends StatefulWidget {
  const _RoutePicker(this.state);
  final AtlasState state;

  @override
  State<_RoutePicker> createState() => _RoutePickerState();
}

class _RoutePickerState extends State<_RoutePicker> {
  var _query = '';

  void _open(VoidCallback action) {
    action();
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.state.data;
    final samples = [
      for (final s in data.samples)
        if (s.name.contains(_query)) s
    ];
    final lines = [
      for (final l in data.existing)
        if (l.name.contains(_query) ||
            (_query.isNotEmpty && l.stops.any((s) => s.name == _query)))
          l
    ];
    const most = 40;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: Km1Space.sm),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton(
          onPressed: () => _open(() => widget.state
              .open(Scenario.initial(widget.state.now.mode))),
          child: const Text('新しい路線を引く'),
        ),
      ),
      _SearchField(
        label: '路線名か駅名',
        hint: '例：山手線、上大岡',
        onChanged: (v) => setState(() => _query = v.trim()),
      ),
      if (samples.isNotEmpty) ...[
        Km1ListSectionHeader(title: '架空の路線の見本', count: samples.length),
        for (final s in samples)
          Km1ListItem(
            title: s.name,
            description: '${s.mode.label}・停留所 ${s.stops.length} か所',
            onTap: () => _open(() => widget.state.open(s)),
          ),
      ],
      const SizedBox(height: Km1Space.lg),
      Km1ListSectionHeader(title: '実在の鉄道', count: lines.length),
      for (final l in lines.take(most))
        Km1ListItem(
          title: l.name,
          description: '${l.stops.first.name} 〜 ${l.stops.last.name}・'
              '${l.stops.length} 駅・約 ${l.lengthKm.round()} km',
          onTap: () => _open(() => widget.state.openExisting(l)),
        ),
      if (lines.length > most)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Km1Space.sm),
          child: Text('ほかに ${lines.length - most} 路線あります。名前を入れると絞り込めます。',
              style: Km1Text.caption1),
        ),
      if (samples.isEmpty && lines.isEmpty)
        Km1EmptyState(title: '「$_query」に合う路線はありません'),
    ]);
  }
}

class _StationSearch extends StatefulWidget {
  const _StationSearch(this.data, {required this.canAdd});
  final AtlasData data;
  final bool canAdd;

  @override
  State<_StationSearch> createState() => _StationSearchState();
}

class _StationSearchState extends State<_StationSearch> {
  var _query = '';

  @override
  Widget build(BuildContext context) {
    final hits = _query.isEmpty
        ? const <Station>[]
        : ([
            for (final s in widget.data.stations)
              if (s.name.contains(_query)) s
          ]..sort((a, b) {
            // 名前が完全に同じ駅を先に、その中は利用者の多い順
            final exact = (b.name == _query ? 1 : 0) - (a.name == _query ? 1 : 0);
            return exact != 0 ? exact : (b.daily ?? 0).compareTo(a.daily ?? 0);
          }));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _SearchField(
        label: '駅名',
        autofocus: true,
        hint: widget.canAdd ? '押すとその場所へ移動し、＋で路線に足します' : '例：新大阪',
        onChanged: (v) =>
            setState(() => _query = v.trim().replaceAll(RegExp(r'駅$'), '')),
      ),
      for (final s in hits.take(30))
        Km1ListItem(
          title: s.name,
          description: s.lines.join('、'),
          meta: s.daily == null ? null : '${comma(s.daily!)}$nbsp人/日',
          onTap: () => Navigator.of(context).pop((s, false)),
          trailing: widget.canAdd
              ? IconButton(
                  tooltip: '${s.name} を終点の次に足す',
                  onPressed: () => Navigator.of(context).pop((s, true)),
                  icon: const Km1BIcon(Km1BIconName.add, inherit: true),
                )
              : null,
        ),
      if (_query.isNotEmpty && hits.isEmpty)
        Km1EmptyState(title: '「$_query」という駅はありません'),
    ]);
  }
}

class _StopEditor extends StatefulWidget {
  const _StopEditor(this.state, this.index);
  final AtlasState state;
  final int index;

  @override
  State<_StopEditor> createState() => _StopEditorState();
}

class _StopEditorState extends State<_StopEditor> {
  late final _name = TextEditingController(
      text: widget.state.now.stops[widget.index].name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _do(VoidCallback action) {
    Navigator.of(context).pop();
    action();
  }

  void _rename() {
    final text = _name.text.trim();
    _do(() {
      if (text.isNotEmpty) widget.state.renameStop(widget.index, text);
    });
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.index;
    final last = widget.state.now.stops.length - 1;
    Widget action(Km1BIconName icon, String label, VoidCallback run) =>
        Km1ListItem(
            leading: Km1BIcon(icon), title: label, onTap: () => _do(run));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SizedBox(height: Km1Space.sm),
      Km1Field(
        label: '名前',
        child: Row(children: [
          Expanded(
              child: TextField(
                  controller: _name, onSubmitted: (_) => _rename())),
          const SizedBox(width: Km1Space.sm),
          FilledButton(onPressed: _rename, child: const Text('名前を変更')),
        ]),
      ),
      const SizedBox(height: Km1Space.lg),
      action(Km1BIconName.location, '地図を押して場所を変える',
          () => widget.state.setPlacing(Move(i))),
      if (i < last)
        action(Km1BIconName.add, 'この次に停留所を足す',
            () => widget.state.setPlacing(InsertAfter(i))),
      if (i > 0)
        action(Km1BIconName.arrowUp, '順番を 1 つ前にする',
            () => widget.state.shiftStop(i, -1)),
      if (i < last)
        action(Km1BIconName.arrowDown, '順番を 1 つ後にする',
            () => widget.state.shiftStop(i, 1)),
      action(Km1BIconName.delete, '停留所を削除',
          () => widget.state.removeStop(i)),
    ]);
  }
}
