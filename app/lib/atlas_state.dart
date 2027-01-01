import 'dart:convert';

import 'package:atlas_core/atlas_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'atlas_data.dart';

enum MapLayer {
  tracks('今ある鉄道', '国土数値情報の線路の形'),
  stations('今ある駅', '丸が大きいほど乗降客が多い'),
  population('人口', '2020 年の国勢調査、1 km ごと'),
  jobs('働く人', '2021 年の経済センサス、1 km ごと'),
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

/// 「見る」のときに押した場所。まだ路線には入れていない。
class Spot {
  const Spot(this.stop, this.station, this.section);
  final Stop stop;
  final Station? station;
  final int? section; // 路線の線を押したときの、区間の番号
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
  bool drawing = true; // 地図を押すと停留所が増えるか
  Spot? spot;
  Scenario? _base; // 差を見せるときの、変更前の路線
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
    drawing = _now.stops.length < 2;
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
      _base = _now;
    }
    spot = null;
    _now = next;
    _write();
    notifyListeners();
  }

  /// つまみを動かし始めたときに、いまの状態を取り消し先として残す。
  void checkpoint() {
    _undo.add(_now);
    _redo.clear();
    _base = _now;
  }

  /// 直前の変更の前の結果。交通機関ごと変えたときや、開き直したときは null。
  Result? get before {
    final b = _base;
    return b == null || b.mode != _now.mode ? null : resultOf(b);
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(_now);
    _now = _undo.removeLast();
    placing = const Append();
    _base = spot = null;
    _write();
    notifyListeners();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(_now);
    _now = _redo.removeLast();
    placing = const Append();
    _base = spot = null;
    _write();
    notifyListeners();
  }

  void open(Scenario s) {
    placing = const Append();
    drawing = s.stops.length < 2;
    edit(s);
    _base = null;
  }

  void setDrawing(bool on) {
    drawing = on;
    spot = null;
    placing = const Append();
    notifyListeners();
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
        follow: true,
      ));

  void setMode(Mode mode) => edit(Scenario.initial(mode,
      stops: mode == Mode.air || _now.mode == Mode.air
          ? const []
          : [
              for (final s in _now.stops) s.copyWith(structure: () => null)
            ],
      name: _now.name));

  void setPlacing(Placing p) {
    placing = p;
    spot = null;
    notifyListeners();
  }

  void setLayer(MapLayer layer, bool on) {
    on ? layers.add(layer) : layers.remove(layer);
    // 人口と働く人は同じ区画を塗るので、どちらか一方だけにする
    if (on && layer == MapLayer.jobs) layers.remove(MapLayer.population);
    if (on && layer == MapLayer.population) layers.remove(MapLayer.jobs);
    notifyListeners();
  }

  /// 地図を押したとき。[section] は、路線の線を押したときの区間の番号。
  void press(LatLon at, double snapKm, int? section) {
    if (drawing || placing is! Append) {
      if (section != null && placing is Append) {
        placing = InsertAfter(section);
      }
      place(at, snapKm);
      return;
    }
    spot = spot == null
        ? Spot(_stopAt(at, snapKm), data.stationNear(at, snapKm), section)
        : null;
    notifyListeners();
  }

  /// 見ている場所を路線に入れる。
  void addSpot({required bool between}) {
    final s = spot;
    if (s == null) return;
    addStop(s.stop, after: between ? s.section : null);
  }

  /// [after] 番目の次に入れる。null なら終点の先。
  void addStop(Stop stop, {int? after}) {
    final stops = [..._now.stops];
    if (stops.length >= Scenario.maxStops) return;
    final i = after == null ? stops.length : after + 1;
    // 隣と同じ場所には置かない
    for (final near in [i - 1, i]) {
      if (near >= 0 &&
          near < stops.length &&
          stops[near].at.kmTo(stop.at) < 0.01) {
        return;
      }
    }
    placing = const Append();
    if (after != null && after < stops.length - 1) {
      // 途中に足すときは、曲がり角を前後の区間に分ける
      final from = stops[after];
      final k = legOf(after, stop.at);
      stops[after] = from.copyWith(via: from.via.sublist(0, k));
      stop = stop.copyWith(
          via: from.via.sublist(k), structure: () => from.structure);
    }
    _setStops(stops..insert(i, stop));
  }

  void _setStops(List<Stop> stops, {bool merge = false}) =>
      edit(_now.copyWith(stops: Scenario.tidy(stops)), merge: merge);

  /// [section] 番目の区間の折れ線のうち、[at] にいちばん近い辺の番号。
  int legOf(int section, LatLon at) {
    final line = [
      _now.stops[section].at,
      ..._now.stops[section].via,
      _now.stops[section + 1].at,
    ];
    var best = 0;
    var least = double.infinity;
    for (var k = 0; k < line.length - 1; k++) {
      // その辺に寄り道したときに、どれだけ長くなるか
      final more =
          line[k].kmTo(at) + at.kmTo(line[k + 1]) - line[k].kmTo(line[k + 1]);
      if (more < least) {
        least = more;
        best = k;
      }
    }
    return best;
  }

  // ---- 曲がり角と、区間ごとの造り ----

  void _setVia(int section, List<LatLon> via) {
    final stops = [..._now.stops];
    stops[section] = stops[section].copyWith(via: via);
    _setStops(stops);
  }

  /// [slot] 番目に曲がり角を足す。null なら、いちばん近い辺に入れる。
  void addBend(int section, LatLon at, {int? slot}) {
    final via = _now.stops[section].via;
    if (via.length >= Scenario.maxVia) return;
    _setVia(section, [...via]..insert(slot ?? legOf(section, at), at));
  }

  void moveBend(int section, int index, LatLon at) =>
      _setVia(section, [..._now.stops[section].via]..[index] = at);

  void removeBend(int section, int index) =>
      _setVia(section, [..._now.stops[section].via]..removeAt(index));

  /// 曲がり角を停留所にする。
  void bendToStop(int section, int index, double snapKm) {
    final at = _now.stops[section].via[index];
    final stop = _stopAt(at, snapKm);
    final stops = [..._now.stops];
    if (stops.length >= Scenario.maxStops) return;
    final from = stops[section];
    stops[section] = from.copyWith(via: from.via.sublist(0, index));
    stops.insert(
        section + 1,
        stop.copyWith(
            via: from.via.sublist(index + 1),
            structure: () => from.structure));
    _setStops(stops);
  }

  /// 区間の造り。null なら路線全体と同じ。
  void setSectionStructure(int section, Structure? structure) {
    final stops = [..._now.stops];
    stops[section] = stops[section].copyWith(structure: () => structure);
    _setStops(stops);
  }

  /// 地図を押した場所を停留所にする。[snapKm] 以内に駅があれば、その駅に置く。
  void place(LatLon at, double snapKm) {
    final stop = _stopAt(at, snapKm);
    switch (placing) {
      case Append():
        addStop(stop);
      case InsertAfter(:final index):
        addStop(stop, after: index);
      case Move(:final index):
        placing = const Append();
        _setStops([..._now.stops]
          ..[index] =
              _now.stops[index].copyWith(name: stop.name, at: stop.at));
    }
    placing = const Append();
    notifyListeners();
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
    final station = data.stationNear(at, snapKm);
    if (station != null) return Stop(station.name, station.at);
    var n = 1;
    while (_now.stops.any((s) => s.name == '新しい停留所 $n')) {
      n++;
    }
    return Stop('新しい停留所 $n', at);
  }

  void renameStop(int i, String name) {
    final stops = [..._now.stops];
    stops[i] = stops[i].copyWith(name: name);
    _setStops(stops);
  }

  void removeStop(int i) {
    final stops = [..._now.stops];
    final gone = stops.removeAt(i);
    if (i > 0) {
      // 前の区間とつながるので、曲がり角も引き継ぐ
      stops[i - 1] = stops[i - 1].copyWith(
          via: [...stops[i - 1].via, ...gone.via]
              .take(Scenario.maxVia)
              .toList());
    }
    _setStops(stops);
  }

  void shiftStop(int i, int by) {
    final stops = [..._now.stops];
    stops.insert(i + by, stops.removeAt(i));
    // 隣が変わる区間の曲がり角は、意味がなくなるので消す
    final first = i < i + by ? i : i + by;
    for (var k = first - 1; k <= first + 1; k++) {
      if (k >= 0 && k < stops.length) stops[k] = stops[k].copyWith(via: const []);
    }
    _setStops(stops);
  }

  // ---- 計算（同じ条件は使い回す） ----

  final _sites = <String, Site>{};
  final _results = <String, Result>{};

  Site _siteOf(Scenario s) {
    final key = '${s.mode.name}/${s.line}/'
        '${s.stops.map((p) => '${p.at.lat},${p.at.lon}'
            '${s.mode == Mode.bus ? p.via.map((v) => '>${v.lat},${v.lon}').join() : ''}').join(' ')}';
    if (_sites.length > 50) _sites.clear();
    return _sites[key] ??=
        Site.of(data.model, s.mode, s.stops, exclude: s.line);
  }

  Result? resultOf(Scenario s) {
    if (s.stops.length < 2) return null;
    if (_results.length > 300) _results.clear();
    return _results[s.toLink()] ??=
        simulate(data.model,
            s.serviceOn([for (final p in pathsOf(s)) p?.km]),
            site: _siteOf(s));
  }

  final _paths = <String, SectionPath?>{};

  /// 区間ごとの道すじ。自分で付けた曲がり角を、今ある線路より優先する。直線で結ぶ区間は null。
  List<SectionPath?> pathsOf(Scenario s) => [
        for (var i = 0; i < s.stops.length - 1; i++)
          s.stops[i].via.isNotEmpty
              ? SectionPath(
                  [s.stops[i].at, ...s.stops[i].via, s.stops[i + 1].at],
                  sectionLength(s.mode, s.stops[i], s.stops[i + 1].at))
          : s.follow && s.mode == Mode.rail
              ? _path(s.stops[i].at, s.stops[i + 1].at)
              : null
      ];

  SectionPath? _path(LatLon a, LatLon b) {
    if (_paths.length > 2000) _paths.clear();
    return _paths.putIfAbsent('${a.lat},${a.lon},${b.lat},${b.lon}', () {
      SectionPath? best;
      for (final line in data.linesAt(a).intersection(data.linesAt(b))) {
        final p = data.router.along(line, a, b);
        if (p != null && (best == null || p.km < best.km)) best = p;
      }
      return best;
    });
  }

  Result? get result => resultOf(_now);

  /// 停留所の組ごとの 1 日の乗車人数（両方向の合計）。
  List<List<double>> pairsOf(Scenario s, Result r) =>
      pairRiders(_siteOf(s), s.service, r);

  /// もとにした実在の路線。駅を動かしていなければ、実績と比べられる。
  ExistingLine? get source => _now.line == null
      ? null
      : data.existing.where((l) => l.name == _now.line).firstOrNull;

  bool get sameAsSource {
    final l = source;
    if (l == null || l.stops.length != _now.stops.length) return false;
    if (_now.stops.any((s) => s.via.isNotEmpty)) return false;
    for (var i = 0; i < l.stops.length; i++) {
      if (l.stops[i].at.kmTo(_now.stops[i].at) > 0.02) return false;
    }
    return true;
  }
}
