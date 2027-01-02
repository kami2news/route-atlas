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

/// 走っている 1 路線。地図の車両と、会社の合計に使う。
class Operating {
  Operating(this.index, this.line, this.scenario, this.result, this.shapes,
      Company company)
      : rate = company.ridersRate(line),
        money = company.moneyOf(line, result);
  final int index; // 会社の中の番号
  final CompanyLine line;
  final Scenario scenario;
  final Result result;
  final List<Shape> shapes; // 区間ごとの道すじ
  final double rate; // 推計のうち、いま実際に乗る割合
  final (double, double, double) money; // 1 日の収入・費用・補填

  double get riders => result.riders * rate;
  double get balancePerYear => (money.$1 + money.$3 - money.$2) * 365;

  late final _trips = result.timetable.sharesOf(scenario.mode);
  late final _demand = result.timetable.demandOf(scenario.mode);

  /// 1 本の乗車率。[minutes] は 0 時からの分、[place] は [Run.placeAt] の値。
  double loadAt(double minutes, double place) {
    final h = ((minutes / 60).floor() - firstHour).clamp(0, _trips.length - 1);
    final trips = result.timetable.trips * _trips[h];
    if (trips <= 0 || result.sectionRiders.isEmpty) return 0;
    final i = place.floor().clamp(0, result.sectionRiders.length - 1);
    return result.sectionRiders[i] / 2 * rate * _demand[h] /
        (trips * scenario.seats);
  }
}

/// 区間の折れ線。長さの割合から場所を引く。
class Shape {
  Shape(this.points) {
    for (var i = 1; i < points.length; i++) {
      _at.add(_at.last + points[i - 1].kmTo(points[i]));
    }
  }
  final List<LatLon> points;
  final _at = [0.0];

  LatLon at(double part) {
    final want = part.clamp(0.0, 1.0) * _at.last;
    for (var i = 1; i < points.length; i++) {
      if (want <= _at[i]) {
        final len = _at[i] - _at[i - 1];
        final t = len <= 0 ? 0.0 : (want - _at[i - 1]) / len;
        final a = points[i - 1], b = points[i];
        return LatLon(
            a.lat + (b.lat - a.lat) * t, a.lon + (b.lon - a.lon) * t);
      }
    }
    return points.last;
  }
}

/// 地図の上の時計。描き直しを地図の車両だけにするため、[AtlasState] と分けてある。
class Clock extends ChangeNotifier {
  static const first = 300.0, last = 1500.0; // 5 時から 25 時まで
  static const speeds = [1, 5, 15]; // 実際の 1 秒で進む分

  double minutes = 8 * 60;
  bool playing = false;
  int speed = 1;

  void set(double v) {
    minutes = v.clamp(first, last);
    notifyListeners();
  }

  void toggle() {
    playing = !playing;
    notifyListeners();
  }

  void setSpeed(int v) {
    speed = v;
    notifyListeners();
  }

  void tick(double seconds) {
    minutes += seconds * speed;
    while (minutes >= last) {
      minutes -= last - first;
    }
    notifyListeners();
  }
}

/// 画面の状態。会社と、路線案の編集・取り消し・保存を受け持つ。
class AtlasState extends ChangeNotifier {
  AtlasState(this.data);

  final clock = Clock();
  Company company =
      Company(lines: [CompanyLine(draft: Scenario.initial(Mode.rail))]);
  int current = 0; // 編集している路線
  bool atCompany = false; // 列に、会社の画面を出しているか
  String? companyError; // 読めなかったときの説明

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

  Future<void> restore({Scenario? opened, Company? company}) async {
    try {
      final store = _store = await SharedPreferences.getInstance();
      for (final text in store.getStringList('saved') ?? const <String>[]) {
        final s = Scenario.fromLink(text);
        if (s != null) saved.add(s);
      }
      final text = store.getString('company');
      if (text != null) {
        try {
          _take(Company.fromJson(jsonDecode(text) as Map<String, dynamic>),
              store.getInt('current') ?? 0);
        } catch (_) {
          // 読めない記録は、消さずに別の名前で残す
          await store.setString('company-broken', text);
          companyError = '前回の会社を読み込めませんでした。新しい会社で始めています。';
        }
      } else {
        // 0.5 までの、描きかけの 1 路線
        final draft = store.getString('draft');
        final old = draft == null ? null : Scenario.fromLink(draft);
        if (old != null) _take(Company(lines: [CompanyLine(draft: old)]), 0);
      }
    } catch (_) {
      storageFailed = true; // 保存できない環境でも、試算は使える
    }
    if (company != null) {
      atCompany = true;
      if (hasOwn) {
        companyError = '見本の会社は開いていません。作った会社が残っているためです。'
            '入れ替えるときは、下の「見本の会社を開く」を押してください。';
      } else {
        _take(company, 0);
      }
    }
    if (opened != null) _add(opened);
    drawing = _now.stops.length < 2;
    notifyListeners();
  }

  void _take(Company c, int index) {
    company = c.lines.isEmpty
        ? c.copyWith(lines: [CompanyLine(draft: Scenario.initial(Mode.rail))])
        : c;
    current = index.clamp(0, company.lines.length - 1);
    _now = company.lines[current].draft;
    _undo.clear();
    _redo.clear();
    _base = spot = null;
    placing = const Append();
  }

  void _write() {
    company = company.withLine(
        current, company.lines[current].copyWith(draft: _now));
    _store?.setString('company', jsonEncode(company.toJson()));
    _store?.setInt('current', current);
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

  String exportCompany() => const JsonEncoder.withIndent('  ').convert({
        'app': 'route-atlas',
        'version': 1,
        'company': company.toJson(),
      });

  /// 会社のファイルなら、その会社を返す。路線のファイルなら null。
  static Company? companyIn(String text) {
    final root = jsonDecode(text);
    if (root is! Map || root['company'] is! Map) return null;
    try {
      return Company.fromJson(
          (root['company'] as Map).cast<String, dynamic>());
    } catch (_) {
      throw const FormatException('会社の内容を読み取れません');
    }
  }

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
    return b == null || b.mode != _now.mode
        ? null
        : resultOf(b, as: current);
  }

  /// 急行の本数。通過する停留所がまだなければ、乗り降りの少ない所を通過にする。
  void setExpress(int trips, {bool merge = false}) {
    var next = _now.copyWith(express: trips);
    final r = result;
    final n = next.stops.length;
    if (trips > 0 && r != null && n > 2 && !next.stops.any((p) => p.local)) {
      final inner = [for (var i = 1; i < n - 1; i++) r.stopUse[i]]..sort();
      final middle = inner[(inner.length - 1) ~/ 2];
      next = next.copyWith(stops: [
        for (final (i, p) in next.stops.indexed)
          i > 0 && i < n - 1 && r.stopUse[i] <= middle
              ? p.copyWith(local: true)
              : p
      ]);
    }
    edit(next, merge: merge);
  }

  void setLocal(int i, bool local) =>
      _setStops([..._now.stops]..[i] = _now.stops[i].copyWith(local: local));

  void setSiding(int i, bool on) =>
      _setStops([..._now.stops]..[i] = _now.stops[i].copyWith(siding: on));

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

  /// 路線を開く。いまの路線が空ならそこに入れ、そうでなければ会社に足す。
  void open(Scenario s) {
    atCompany = false;
    _add(s);
    _base = null;
    drawing = _now.stops.length < 2;
    _write();
    notifyListeners();
  }

  void _add(Scenario s) {
    // 同じ路線が既にあれば、それを選ぶ
    final text = s.toLink();
    final same = company.lines.indexWhere((l) => l.draft.toLink() == text);
    if (same >= 0) {
      _choose(same);
      return;
    }
    final line = company.lines[current];
    if (_now.stops.length >= 2 || line.open != null) {
      if (company.lines.length >= Company.maxLines) return;
      company =
          company.copyWith(lines: [...company.lines, CompanyLine(draft: s)]);
      _choose(company.lines.length - 1);
    } else {
      _undo.add(_now);
      _redo.clear();
      _now = s;
      placing = const Append();
      spot = null;
      company = company.withLine(current, line.copyWith(draft: s));
    }
  }

  // ---- 会社 ----

  void _choose(int i) {
    current = i;
    _now = company.lines[i].draft;
    _undo.clear();
    _redo.clear();
    _base = spot = null;
    placing = const Append();
    drawing = _now.stops.length < 2;
  }

  /// 消えると困る会社があるか。
  bool get hasOwn =>
      company.managed || company.lines.any((l) => l.draft.stops.length > 1);

  bool get full => company.lines.length >= Company.maxLines;

  /// 路線を選んで、その画面を開く。
  void select(int i) {
    _choose(i);
    atCompany = false;
    _write();
    notifyListeners();
  }

  void showCompany(bool on) {
    atCompany = on;
    spot = null;
    placing = const Append();
    notifyListeners();
  }

  void addLine() {
    if (full) return;
    final empty =
        company.lines.indexWhere((l) => l.draft.stops.isEmpty && l.open == null);
    if (empty < 0) {
      company = company.copyWith(lines: [
        ...company.lines,
        CompanyLine(draft: Scenario.initial(Mode.rail)),
      ]);
    }
    select(empty < 0 ? company.lines.length - 1 : empty);
  }

  void removeLine(int i) {
    final lines = [...company.lines]..removeAt(i);
    _take(company.copyWith(lines: lines), i < current ? current - 1 : current);
    _write();
    notifyListeners();
  }

  void renameCompany(String name) {
    company = company.copyWith(name: name);
    _write();
    notifyListeners();
  }

  void openCompany(Company c) {
    _take(c, 0);
    atCompany = true;
    companyError = null;
    _write();
    notifyListeners();
  }

  /// 経営を始める。引いてある路線は、まだ着工していない計画として持ち越す。
  void startManaging(
      {required double cash,
      required double publicShare,
      Difficulty difficulty = Difficulty.normal,
      int? seed}) {
    final lines = [
      for (final l in company.lines) CompanyLine(draft: l.draft),
    ];
    _take(
        Company(
            name: company.name, managed: true, cash: cash,
            publicShare: publicShare, lines: lines,
            difficulty: difficulty, startCash: cash,
            seed: seed ?? DateTime.now().millisecondsSinceEpoch % 1000000)
            .identified(),
        current);
    _write();
    notifyListeners();
  }

  void stopManaging() {
    _take(Company(name: company.name, lines: company.lines), current);
    _write();
    notifyListeners();
  }

  /// 編集中の路線を着工する、または変更を反映するときのお金。
  Quote? get quote {
    final line = company.lines[current];
    final now = result;
    if (!company.managed || now == null) return null;
    return quoteFor(company, line, now,
        line.open == null ? null : resultOf(line.open!, as: current));
  }

  void build() {
    final q = quote;
    if (q == null) return;
    if (!company.canPay(q.total) || cutsPromise) return;
    company = company.build(current, q);
    _undo.clear();
    _redo.clear();
    _base = null;
    _write();
    notifyListeners();
  }

  /// 走っている路線の内容に戻す。
  void discardChanges() {
    final open = company.lines[current].open;
    if (open != null) edit(open);
  }

  /// 支援を受けている間に、約束した便数より減らそうとしているか。
  bool get cutsPromise {
    final l = company.lines[current];
    return company.hasSupport(l) && _now.trips < l.support!.trips;
  }

  void talk(int i, SupportKind kind) {
    company = company.talk(i, kind);
    _write();
    notifyListeners();
  }

  void resolve(int choice) {
    company = company.resolve(choice);
    _write();
    notifyListeners();
  }

  /// 選ぶ出来事が起きたら、そこで止まる。
  void advance(int months) {
    if (!company.managed) return;
    for (var k = 0;
        k < months && company.pending == null && !company.bankrupt;
        k++) {
      _operating = null; // この月に開業した路線を数え直す
      _linkedResults.clear();
      final by = {for (final o in operating) o.index: o.result};
      company = company.advance(
          [for (var i = 0; i < company.lines.length; i++) by[i]]);
    }
    _write();
    notifyListeners();
  }

  List<Operating>? _operating;

  @override
  void notifyListeners() {
    _operating = null;
    _linkedResults.clear();
    super.notifyListeners();
  }

  /// 走っている路線。
  List<Operating> get operating => _operating ??= [
        for (final (i, l) in company.lines.indexed)
          if (company.runs(l))
            if (company.running(l) case final s?)
              Operating(
                  i, l, s, resultOf(s, as: i)!,
                  [
                    for (final (k, p) in pathsOf(s).indexed)
                      Shape(p?.points ?? [s.stops[k].at, s.stops[k + 1].at])
                  ],
                  company),
      ];

  /// [index] 番の路線から見た、自分のほかの鉄道の駅。走っている路線だけを数える。
  List<OwnStation> _linked(int index) => [
        for (final (i, l) in company.lines.indexed)
          if (i != index && company.runs(l))
            if (company.running(l) case final s? when s.mode == Mode.rail)
              for (final (k, daily) in _siteOf(s).use.indexed)
                OwnStation(s.stops[k].at, daily, '自分の路線 $i'),
      ];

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
  /// [line] は、ほかの路線の線を押したときの、会社の中の番号。
  void press(LatLon at, double snapKm, int? section, {int? line}) {
    if (atCompany) {
      if (line != null) select(line);
      return;
    }
    if (!drawing && placing is Append && section == null && line != null) {
      select(line);
      return;
    }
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

  Site _siteOf(Scenario s, [List<OwnStation> linked = const []]) {
    final key = '${s.mode.name}/${s.line}/'
        '${s.stops.map((p) => '${p.at.lat},${p.at.lon}'
            '${s.mode == Mode.bus ? p.via.map((v) => '>${v.lat},${v.lon}').join() : ''}').join(' ')}'
        '/${linked.map((o) => '${o.at.lat},${o.at.lon},${o.daily.round()}').join(' ')}';
    if (_sites.length > 300) _sites.clear();
    return _sites[key] ??=
        Site.of(data.model, s.mode, s.stops,
            exclude: s.line, linked: linked);
  }

  final _tables = <String, Timetable>{};
  final _siteIds = Expando<int>();
  var _nextSite = 0;

  /// [as] は、会社の何番の路線とみなすか。渡すと、自分のほかの路線とのつながりを数える。
  Result? resultOf(Scenario s, {int? as}) {
    if (s.stops.length < 2) return null;
    if (as == null) return _run(s, _siteOf(s));
    return _linkedResults['$as/${s.toLink()}'] ??= _run(s, _siteFor(s, as));
  }

  // 自分のほかの路線とのつながりを数えた結果。会社が変わるたびに捨てる
  final _linkedResults = <String, Result>{};

  /// [index] 番の路線の場所の計算に、自分の鉄道の駅とのつながりと、乗り継ぎを入れる。
  Site _siteFor(Scenario s, int index) {
    final site = _siteOf(s, s.mode == Mode.rail ? _linked(index) : const []);
    final others = [
      for (final (i, l) in company.lines.indexed)
        if (i != index && company.runs(l))
          if (company.running(l) case final o? when o.mode != s.mode)
            StopUse(
                o.mode, [for (final p in o.stops) p.at],
                [
                  for (final u in _run(o, _siteOf(o)).stopUse)
                    u * company.ridersRate(l)
                ]),
    ];
    if (others.isEmpty) return site;
    final at = [for (final p in s.stops) p.at];
    final use = _run(s, site).stopUse;
    final gains = [
      for (final g in transferGains(StopUse(s.mode, at, use), others,
          (at, km) => data.stationNear(at, km) != null))
        g.roundToDouble()
    ];
    if (gains.every((g) => g == 0)) return site;
    return _sites['${_siteIds[site]}+${gains.join(',')}'] ??=
        site.withGains(gains, use);
  }

  Result _run(Scenario s, Site site) {
    if (_results.length > 600) _results.clear();
    if (_tables.length > 300) _tables.clear();
    final id = _siteIds[site] ??= _nextSite++;
    return _results['${s.toLink()}/$id'] ??= () {
      final service = s.serviceOn([for (final p in pathsOf(s)) p?.km]);
      // 時刻は運賃や定員で変わらないので、使い回す
      final plain = s.copyWith(
          name: '', fare: 0, farePerKm: 0, seats: 1, okuPerKm: () => null,
          structure: Scenario.structuresOf(s.mode).first);
      return simulate(data.model, service,
          site: site,
          timetable: _tables[plain.toLink()] ??= buildTimetable(service, [
            for (var i = 0; i < s.stops.length - 1; i++)
              service.sectionKm![i] ??
                  sectionLength(s.mode, s.stops[i], s.stops[i + 1].at)
          ]));
    }();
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

  Result? get result => resultOf(_now, as: current);

  /// 停留所の組ごとの 1 日の乗車人数（両方向の合計）。
  List<List<double>> pairsOf(Scenario s, Result r) =>
      pairRiders(
          _siteFor(s, current),
          s.service, r);

  List<Voice> voicesFor(Scenario s, Result r, {double rate = 1}) =>
      voicesOf(s, r,
          rate: rate,
          stationNear: (at) => data.stationNear(at, 0.5)?.name);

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
