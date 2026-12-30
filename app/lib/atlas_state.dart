import 'dart:convert';

import 'package:atlas_core/atlas_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'atlas_data.dart';

enum MapLayer {
  tracks('今ある鉄道', '国土数値情報の線路の形'),
  stations('今ある駅', '丸が大きいほど乗降客が多い'),
  population('人口', '2020 年の国勢調査、1 km ごと'),
  reach('停留所から 1 km', '鉄道の推計で近くとみなす範囲');

  const MapLayer(this.label, this.description);
  final String label, description;
}

/// 次に地図を押したときの働き。
sealed class Placing {
  const Placing();
}

class Append extends Placing {
  const Append();
}

class InsertAfter extends Placing {
  const InsertAfter(this.index);
  final int index;
}

class Move extends Placing {
  const Move(this.index);
  final int index;
}

/// 画面の状態。路線案の編集・取り消し・保存を受け持つ。
class AtlasState extends ChangeNotifier {
  AtlasState(this.data);

  final AtlasData data;
  Scenario _now = Scenario.initial(Mode.rail);
  final _undo = <Scenario>[], _redo = <Scenario>[];
  final saved = <Scenario>[];
  final compared = <String>{}; // 比べる路線の名前
  final layers = {MapLayer.tracks, MapLayer.stations};
  Placing placing = const Append();
  bool storageFailed = false;
  SharedPreferences? _store;

  Scenario get now => _now;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  // ---- 起動・保存 ----

  Future<void> restore({Scenario? opened}) async {
    try {
      final store = _store = await SharedPreferences.getInstance();
      for (final text in store.getStringList('saved') ?? const <String>[]) {
        final s = Scenario.fromLink(text);
        if (s != null) saved.add(s);
      }
      final draft = store.getString('draft');
      if (draft != null) _now = Scenario.fromLink(draft) ?? _now;
    } catch (_) {
      storageFailed = true; // 保存できない環境でも、試算は使える
    }
    if (opened != null) _now = opened;
    notifyListeners();
  }

  void _write() {
    _store?.setString('draft', _now.toLink());
    _store?.setStringList('saved', [for (final s in saved) s.toLink()]);
  }

  /// 同じ名前があれば上書きする。
  void save(String name) {
    _now = _now.copyWith(name: name);
    final i = saved.indexWhere((s) => s.name == name);
    i < 0 ? saved.add(_now) : saved[i] = _now;
    _write();
    notifyListeners();
  }

  void deleteSaved(Scenario s) {
    saved.remove(s);
    compared.remove(s.name);
    _write();
    notifyListeners();
  }

  void toggleCompared(String name, bool on) {
    on ? compared.add(name) : compared.remove(name);
    notifyListeners();
  }

  String exportJson() => const JsonEncoder.withIndent('  ').convert({
        'app': 'route-atlas',
        'version': 1,
        'routes': [for (final s in _exported) s.toJson()],
      });

  String exportCsv() => toCsv([
        for (final s in _exported)
          if (s.stops.length > 1) (s, resultOf(s)!)
      ]);

  List<Scenario> get _exported => saved.isEmpty ? [_now] : saved;

  /// 読み込んだ路線の数を返す。形式が違えば [FormatException]。
  int importJson(String text) {
    final root = jsonDecode(text);
    if (root is! Map || root['routes'] is! List) {
      throw const FormatException('路線アトラスのファイルではありません');
    }
    final routes = <Scenario>[];
    for (final r in root['routes'] as List) {
      try {
        routes.add(Scenario.fromJson(r as Map<String, dynamic>));
      } catch (_) {
        throw const FormatException('路線の内容を読み取れません');
      }
    }
    for (final s in routes) {
      var name = s.name.isEmpty ? '読み込んだ路線' : s.name;
      for (var i = 2; saved.any((o) => o.name == name); i++) {
        name = '${s.name}（$i）';
      }
      saved.add(s.copyWith(name: name));
    }
    _write();
    notifyListeners();
    return routes.length;
  }

  // ---- 編集 ----

  /// [merge] は、つまみを動かしている途中など、取り消しの区切りを作らないとき。
  void edit(Scenario next, {bool merge = false}) {
    if (!merge) {
      _undo.add(_now);
      if (_undo.length > 100) _undo.removeAt(0);
      _redo.clear();
    }
    _now = next;
    _write();
    notifyListeners();
  }

  /// つまみを動かし始めたときに、いまの状態を取り消し先として残す。
  void checkpoint() {
    _undo.add(_now);
    _redo.clear();
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(_now);
    _now = _undo.removeLast();
    placing = const Append();
    _write();
    notifyListeners();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(_now);
    _now = _redo.removeLast();
    placing = const Append();
    _write();
    notifyListeners();
  }

  void open(Scenario s) {
    placing = const Append();
    edit(s);
  }

  void openExisting(ExistingLine l) => open(Scenario(
        name: l.name,
        mode: Mode.rail,
        structure: Structure.elevated,
        stops: l.stops,
        trips: 100,
        seats: 900,
        fare: 250,
        farePerKm: 0,
        speed: 35,
        line: l.name,
      ));

  void setMode(Mode mode) => edit(Scenario.initial(mode,
      stops: mode == Mode.air || _now.mode == Mode.air ? const [] : _now.stops,
      name: _now.name));

  void setPlacing(Placing p) {
    placing = p;
    notifyListeners();
  }

  void setLayer(MapLayer layer, bool on) {
    on ? layers.add(layer) : layers.remove(layer);
    notifyListeners();
  }

  /// 地図を押した場所を停留所にする。[snapKm] 以内に駅があれば、その駅に置く。
  void place(LatLon at, double snapKm) {
    final stops = [..._now.stops];
    if (stops.length >= Scenario.maxStops && placing is! Move) return;
    final stop = _stopAt(at, snapKm);
    switch (placing) {
      case Append():
        if (stops.isNotEmpty && stops.last.at.kmTo(stop.at) < 0.01) return;
        stops.add(stop);
      case InsertAfter(:final index):
        stops.insert(index + 1, stop);
      case Move(:final index):
        stops[index] = stop;
    }
    placing = const Append();
    edit(_now.copyWith(stops: stops));
  }

  void moveStop(int index, LatLon at, double snapKm) {
    placing = Move(index);
    place(at, snapKm);
  }

  Stop _stopAt(LatLon at, double snapKm) {
    if (_now.mode == Mode.air) {
      final a = data.model.nearestAirport(at);
      return Stop(a.name, a.at);
    }
    Station? best;
    var gap = snapKm;
    for (final s in data.stations) {
      if ((s.at.lat - at.lat).abs() > 0.1) continue;
      final d = s.at.kmTo(at);
      // 同じ場所の駅は、利用者の多いほうを選ぶ
      if (d < gap || (d < gap + 0.05 && (s.daily ?? 0) > (best?.daily ?? 0))) {
        best = s;
        gap = d;
      }
    }
    if (best != null) return Stop(best.name, best.at);
    var n = 1;
    while (_now.stops.any((s) => s.name == '新しい停留所 $n')) {
      n++;
    }
    return Stop('新しい停留所 $n', at);
  }

  void renameStop(int i, String name) {
    final stops = [..._now.stops];
    stops[i] = Stop(name, stops[i].at);
    edit(_now.copyWith(stops: stops));
  }

  void removeStop(int i) =>
      edit(_now.copyWith(stops: [..._now.stops]..removeAt(i)));

  void shiftStop(int i, int by) {
    final stops = [..._now.stops];
    stops.insert(i + by, stops.removeAt(i));
    edit(_now.copyWith(stops: stops));
  }

  // ---- 計算（同じ条件は使い回す） ----

  final _sites = <String, Site>{};
  final _results = <String, Result>{};

  Site _siteOf(Scenario s) {
    final key = '${s.mode.name}/${s.line}/'
        '${s.stops.map((p) => '${p.at.lat},${p.at.lon}').join(' ')}';
    if (_sites.length > 50) _sites.clear();
    return _sites[key] ??=
        Site.of(data.model, s.mode, s.stops, exclude: s.line);
  }

  Result? resultOf(Scenario s) {
    if (s.stops.length < 2) return null;
    if (_results.length > 300) _results.clear();
    return _results[s.toLink()] ??=
        simulate(data.model, s.service, site: _siteOf(s));
  }

  Result? get result => resultOf(_now);

  /// もとにした実在の路線。駅を動かしていなければ、実績と比べられる。
  ExistingLine? get source => _now.line == null
      ? null
      : data.existing.where((l) => l.name == _now.line).firstOrNull;

  bool get sameAsSource {
    final l = source;
    if (l == null || l.stops.length != _now.stops.length) return false;
    for (var i = 0; i < l.stops.length; i++) {
      if (l.stops[i].at.kmTo(_now.stops[i].at) > 0.02) return false;
    }
    return true;
  }
}
