enum Mode { rail, bus, air }

/// 交通機関ごとの仮定値。どれも実測ではなく、画面で利用者が変えられる。
class Assumptions {
  const Assumptions({
    required this.catchmentKm,
    required this.decayKm,
    required this.detour,
    required this.accessSpeedKmh,
    required this.fixedMinutes,
    required this.tripsPerPersonDay,
    required this.destinationKm,
    required this.destinationRadiusKm,
    required this.peakShare,
    required this.costPerVehicleKm,
    required this.costPerVehicleHour,
    this.otherSpeedKmh = 25,
    this.otherFixedMinutes = 5,
    this.otherYenPerKm = 20,
    this.valueOfTimeYenPerMin = 40,
    this.logitScaleMinutes = 10,
    this.turnaroundMinutes = 8,
  });

  final double catchmentKm; // 停留所を使う人が住む範囲
  final double decayKm; // 距離で利用が減る速さ
  final double detour; // 直線距離に対する道のり
  final double accessSpeedKmh; // 停留所までの速さ
  final double fixedMinutes; // 乗り場での手続き
  final double tripsPerPersonDay; // 対象になる移動の回数
  final double destinationKm; // 行き先の遠さの目安
  final double destinationRadiusKm; // 行き先を探す範囲
  final double peakShare; // 1 日のうちピーク 1 時間の割合
  final double costPerVehicleKm;
  final double costPerVehicleHour;
  final double otherSpeedKmh; // 競合（車など）の速さ
  final double otherFixedMinutes;
  final double otherYenPerKm;
  final double valueOfTimeYenPerMin;
  final double logitScaleMinutes;
  final double turnaroundMinutes;

  static const bus = Assumptions(
    catchmentKm: 0.8, decayKm: 0.4, detour: 1.25, accessSpeedKmh: 4.8,
    fixedMinutes: 1, tripsPerPersonDay: 2.0, destinationKm: 5,
    destinationRadiusKm: 25, peakShare: 0.12,
    costPerVehicleKm: 250, costPerVehicleHour: 4500,
  );

  static const rail = Assumptions(
    catchmentKm: 2.5, decayKm: 1.0, detour: 1.13, accessSpeedKmh: 8,
    fixedMinutes: 3, tripsPerPersonDay: 2.0, destinationKm: 12,
    destinationRadiusKm: 60, peakShare: 0.15,
    costPerVehicleKm: 900, costPerVehicleHour: 15000,
  );

  static const air = Assumptions(
    catchmentKm: 80, decayKm: 40, detour: 1.06, accessSpeedKmh: 40,
    fixedMinutes: 60, tripsPerPersonDay: 0.01, destinationKm: 800,
    destinationRadiusKm: 3000, peakShare: 0.15,
    costPerVehicleKm: 1800, costPerVehicleHour: 350000,
    otherSpeedKmh: 120, otherFixedMinutes: 40, otherYenPerKm: 22,
    logitScaleMinutes: 30, turnaroundMinutes: 45,
  );

  static Assumptions of(Mode m) => switch (m) {
        Mode.rail => rail,
        Mode.bus => bus,
        Mode.air => air,
      };
}
