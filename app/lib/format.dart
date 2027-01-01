/// 画面に出す数の書き方。数と単位の間は、改行しない空白にする。
const nbsp = '\u00A0';

String comma(num v) {
  final text = v.abs().round().toString().replaceAllMapped(
      RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => ',');
  return v.round() < 0 ? '−$text' : text;
}

/// 推計の幅など、細かい桁に意味がない数。上から 2 桁で丸める。
String rough(double v) {
  if (v < 10) return comma(v);
  var unit = 1.0;
  while (v / unit >= 100) {
    unit *= 10;
  }
  return comma((v / unit).round() * unit);
}

/// 円を「兆円」「億円」「万円」にする。1,000 億円からは億の小数を省き、10 兆円からは兆にする。
(String, String) yen(double v) {
  final sign = v < 0 ? '−' : '';
  return switch (v.abs()) {
    >= 1e13 => ('$sign${(v.abs() / 1e12).toStringAsFixed(1)}', '兆円'),
    >= 1e11 => (comma(v / 1e8), '億円'),
    >= 1e8 => ('$sign${(v.abs() / 1e8).toStringAsFixed(1)}', '億円'),
    _ => (comma(v / 1e4), '万円'),
  };
}

String yenText(double v) {
  final (n, unit) = yen(v);
  return '$n$nbsp$unit';
}

/// 0 時からの分を「8:05」にする。24 時からは「24:10」のように続ける。
String clockText(double minutes) {
  final m = minutes.floor();
  return '${m ~/ 60}:${'${m % 60}'.padLeft(2, '0')}';
}
