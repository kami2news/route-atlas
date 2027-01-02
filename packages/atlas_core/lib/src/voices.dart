import 'dart:math' as math;

import 'assumptions.dart';
import 'design.dart';
import 'geo.dart';
import 'model.dart';
import 'scenario.dart';
import 'timetable.dart';

/// 乗客の声。計算の結果から作った、ゲームの中の声で、実在の人の声ではない。
class Voice {
  const Voice(this.who, this.text, this.people, {this.hint});
  final String who, text;
  final double people; // 同じ思いの人（1 日・推計から）
  final String? hint; // 直し方の手がかり。null なら、ほめる声

  bool get happy => hint == null;
}

String _yen(double v) => v.round().toString().replaceAllMapped(
    RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => ',');
String _clock(double t) => '${t ~/ 60}:${(t.floor() % 60).toString().padLeft(2, '0')}';

/// [rate] は、推計のうち実際に乗っている割合。[stationNear] は、近くの今ある駅の名前。
/// 困っている声を、人数の多い順に。ほめる声は、そのあとに続く。
List<Voice> voicesOf(Scenario s, Result r,
    {double rate = 1, String? Function(LatLon at)? stationNear}) {
  final t = r.timetable, out = <Voice>[];
  if (t.runs.isEmpty || s.stops.length < 2) return out;
  final n = s.stops.length, riders = r.riders * rate;
  final name = switch (s.mode) {
    Mode.rail => '電車', Mode.bus => 'バス', Mode.air => '便' };
  final share = t.sharesOf(s.mode), demand = t.demandOf(s.mode);

  // いちばん混む区間と時間
  var most = 0;
  for (var i = 1; i < r.sectionRiders.length; i++) {
    if (r.sectionRiders[i] > r.sectionRiders[most]) most = i;
  }
  var top = 0, load = 0.0;
  for (var h = 0; h < share.length; h++) {
    if (share[h] <= 0) continue;
    final v = r.sectionRiders[most] / 2 * rate * demand[h] /
        (math.max(0.5, t.trips) * share[h] * s.seats);
    if (v > load) (top, load) = (h, v);
  }
  final regular = s.mode == Mode.air ? '出張の人' : '通勤で使う人';
  final a = s.stops[most].name, b = s.stops[most + 1].name;
  if (load > 1.3) {
    out.add(Voice(
        regular,
        '$aから$bまで、身動きが取れない。${firstHour + top} 時台は乗車率 ${(load * 100).round()} %だって。',
        r.sectionRiders[most] * rate * demand[top],
        hint: 'その時間の本数を増やすか、1 本の定員を増やす'));
  } else if (load < 0.45 && load > 0) {
    out.add(Voice(regular, 'いちばん混む時間でも座れることが多くて助かる。', riders * demand[top]));
  }
  if (r.demand > r.riders * 1.02) {
    out.add(Voice('乗れなかった人', '満員で見送った。次も、その次も満員だった。',
        (r.demand - r.riders) * rate,
        hint: '本数か定員を増やす'));
  }

  // 間隔
  final gap = 18 * 60 / math.max(0.5, t.trips);
  final noon = [
    for (final v in t.runs)
      if (v.down && v.start >= 600 && v.start < 960) v.start
  ];
  var wide = 0.0, from = 0.0;
  for (var i = 1; i < noon.length; i++) {
    if (noon[i] - noon[i - 1] > wide) {
      (wide, from) = (noon[i] - noon[i - 1], noon[i - 1]);
    }
  }
  if (s.mode != Mode.air && wide >= 40) {
    out.add(Voice('買い物の帰り',
        '昼に ${wide.round()} 分も待った。${_clock(from)} の次が ${_clock(from + wide)} なんて。',
        riders * 0.2,
        hint: '10 時から 16 時の間に、スジを足す'));
  } else if (s.mode != Mode.air && gap <= 8) {
    out.add(Voice('学生', '時刻表を見なくても、すぐ来る。', riders * 0.3));
  }

  // 終電と始発
  if (s.mode != Mode.air) {
    final last = [for (final v in t.runs) if (v.down) v.start];
    if (last.isNotEmpty && last.reduce(math.max) < 21 * 60) {
      out.add(Voice('夜に働く人',
          '最後の$nameが ${_clock(last.reduce(math.max))}。仕事が終わる前に終わってしまう。',
          riders * 0.06,
          hint: '夜のスジを足す'));
    }
    if (last.isNotEmpty && last.reduce(math.min) > 7 * 60) {
      out.add(Voice('早番の人', '始発が ${_clock(last.reduce(math.min))}。朝の仕事に間に合わない。',
          riders * 0.05,
          hint: '朝のスジを足す'));
    }
  }

  // 待ち合わせ
  if (t.waitMinutes >= 2) {
    final at = <int, double>{};
    for (final v in t.runs) {
      if (v.wait > 0) at.update(v.waitAt, (x) => x + v.wait, ifAbsent: () => v.wait);
    }
    if (at.isNotEmpty) {
      final i = at.keys.reduce((x, y) => at[x]! > at[y]! ? x : y);
      out.add(Voice('毎日乗る人',
          '${s.stops[i].name}でいつも止まったまま。1 本あたり平均 ${t.waitMinutes.toStringAsFixed(1)} 分も待っている。',
          riders * 0.5,
          hint: s.single ? '待避できる停留所を増やすか、スジをずらす' : '急行とのすき間を空ける'));
    }
  }

  // 運賃
  // 途中の停留所がなければ、全員が端から端まで乗る
  final half = n == 2 ? r.lengthKm : r.lengthKm / 2;
  final reach = n == 2 ? '端から端まで' : '半分の道のりで';
  final pay = s.service.fareFor(half), usual = Assumptions.refFare(s.mode, half);
  if (pay > usual * 1.35) {
    out.add(Voice('家族づれ',
        '$reach ${_yen(pay)} 円。同じくらいの長さなら、ふつうは ${_yen(usual)} 円ほどなのに。',
        riders * 0.35,
        hint: '運賃を下げる'));
  } else if (pay < usual * 0.75) {
    out.add(Voice('家族づれ', 'この長さで ${_yen(pay)} 円は安い。出かける回数が増えた。', riders * 0.25));
  }

  // 座席
  final ride = t.runs.fold(0.0, (x, v) => x + v.end - v.start) / t.runs.length;
  final seat = s.design?.seat ?? Seat.long;
  if (s.mode != Mode.air && ride > 50 && seat == Seat.long) {
    out.add(Voice('旅行の人', '端まで ${ride.round()} 分。横向きの席だと、景色が見えにくくて長く感じる。',
        riders * 0.1,
        hint: '車両をつくる画面で、クロスシートにする'));
  } else if (seat == Seat.recline) {
    out.add(Voice('旅行の人', '倒せる座席でゆっくりできた。また乗りたい。', riders * 0.2));
  }
  if (s.mode == Mode.rail && (s.design?.doors ?? 4) <= 2 && load > 1) {
    out.add(Voice('降りられなかった人', '扉が少なくて、混むと降りるだけで一苦労。', riders * 0.08,
        hint: '車両の扉を増やす'));
  }

  // 使う人の少ない停留所
  if (n > 3) {
    var least = 1;
    for (var i = 2; i < n - 1; i++) {
      if (r.stopUse[i] < r.stopUse[least]) least = i;
    }
    if (s.stops[least].local && s.express > 0) {
      out.add(Voice('${s.stops[least].name}の近くの人', '急行が通り過ぎていくのを、いつも見送っている。',
          r.stopUse[least] * rate,
          hint: '急行の停車駅に加えるか、各駅停車を増やす'));
    } else if (r.stopUse[least] * rate < 100) {
      out.add(Voice('${s.stops[least].name}で降りる人',
          '${s.stops[least].name}で降りる人、1 日に ${(r.stopUse[least] * rate / 2).round()} 人くらいらしい。静かで好き。',
          r.stopUse[least] * rate));
    }
  }

  // 近くの駅とのつながり
  if (s.mode != Mode.air && stationNear != null) {
    final ends = [s.stops.first, s.stops.last];
    final linked = ends.where((p) => stationNear(p.at) != null).length;
    if (linked == 0) {
      out.add(Voice('乗り換える人', '両方の端とも、ほかの鉄道の駅まで遠い。もう少し延びていれば。',
          riders * 0.3,
          hint: '今ある駅まで延ばす'));
    } else if (linked == 2) {
      out.add(Voice('乗り換える人', '両端でほかの路線に乗り換えられるのが便利。', riders * 0.25));
    }
  }
  if (out.isEmpty) {
    out.add(Voice(regular, 'いつもの時間に来て、いつもの時間に着く。それがいちばん助かる。', riders * 0.2));
  }
  out.sort((x, y) => x.happy != y.happy
      ? (x.happy ? 1 : -1)
      : y.people.compareTo(x.people));
  return out;
}
