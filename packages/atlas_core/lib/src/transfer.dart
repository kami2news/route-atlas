import 'dart:math' as math;

import 'assumptions.dart';
import 'geo.dart';

/// 停留所を使う人のうち、乗り継ぐ人の割合。
/// 鉄道→バス：首都圏の通勤定期の、駅まで 9.8 %・駅から 6.5 %（2015 年）の平均。
/// 航空→鉄道：新千歳と福岡の 51 %（2011 年度）。航空→バス：同じ資料の 11〜21 % の中ほど。
/// バス→鉄道は資料が見つからず、半分と仮定。空港の停留所を使う人は、全員が乗り継ぐとみなす。
double transferShare(Mode from, Mode to) => switch ((from, to)) {
      (Mode.rail, Mode.bus) => 0.08,
      (Mode.bus, Mode.rail) => 0.5,
      (Mode.air, Mode.rail) => 0.5,
      (Mode.air, Mode.bus) => 0.15,
      (_, Mode.air) => 1,
      _ => 0, // 同じ交通機関どうし
    };

/// 乗り継ぐ人のうち、つながりがなければ乗らなかった人の割合（仮定）。
/// 近くに今の駅があれば、もともと行き来できるので少ない。
const newRiders = 0.5, newRidersServed = 0.1;

/// 乗り継げる距離（km）。空港は敷地が広い。
double transferKm(Mode a, Mode b) =>
    a == Mode.air || b == Mode.air ? 1.5 : 0.5;

/// 1 路線の停留所と、乗り継ぎを数える前の乗降人数。
class StopUse {
  const StopUse(this.mode, this.at, this.use);
  final Mode mode;
  final List<LatLon> at;
  final List<double> use;
}

/// 乗り継ぎで増える、停留所ごとの乗降人数。[served] は、近くに今の駅があるか。
List<double> transferGains(StopUse line, Iterable<StopUse> others,
    bool Function(LatLon at, double km) served) {
  final gain = List.filled(line.at.length, 0.0);
  for (final (p, at) in line.at.indexed) {
    for (final mode in Mode.values) {
      if (mode == line.mode) continue;
      final reach = transferKm(line.mode, mode);
      var come = 0.0; // 相手の路線から乗り継いでくる人
      for (final o in others) {
        if (o.mode != mode) continue;
        // 同じ路線の停留所が近くに 2 つあっても、多いほうだけを数える
        var most = 0.0;
        for (final (q, t) in o.at.indexed) {
          if ((t.lat - at.lat).abs() < 0.02 && at.kmTo(t) <= reach) {
            most = math.max(most, o.use[q]);
          }
        }
        come += most * transferShare(mode, line.mode);
      }
      if (come <= 0) continue;
      final go = line.use[p] * transferShare(line.mode, mode);
      // 鉄道の推計は、今ある空港の旅客をもう数えている
      final counted =
          line.mode == Mode.rail && mode == Mode.air || served(at, reach);
      gain[p] += math.min(go, come) * (counted ? newRidersServed : newRiders);
    }
  }
  return gain;
}
