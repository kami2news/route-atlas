"""路線の形・実在路線の駅の並び・見本を作る。

使い方: python3 -I tools/build_lines.py <ダウンロード先>
  ksj/N02-24_GML.zip  国土数値情報 鉄道（2024年度）
  ksj/S12-25_GML.zip  国土数値情報 駅別乗降客数
"""
import collections
import importlib.util
import json
import math
import pathlib
import sys
import zipfile

HERE = pathlib.Path(__file__).resolve().parent
DATA = HERE.parent / "data"


def module(name):
    spec = importlib.util.spec_from_file_location(name, HERE / f"{name}.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def simplify(pts, tolerance_m):
    """ダグラス・ポイカー法。形を保ったまま点を減らす。"""
    kx = 111320 * math.cos(math.radians(pts[0][1]))
    xy = [(p[0] * kx, p[1] * 110940) for p in pts]
    keep, stack = {0, len(pts) - 1}, [(0, len(pts) - 1)]
    while stack:
        a, b = stack.pop()
        (ax, ay), (bx, by) = xy[a], xy[b]
        dx, dy = bx - ax, by - ay
        length2 = dx * dx + dy * dy
        far, at = 0.0, None
        for i in range(a + 1, b):
            px, py = xy[i][0] - ax, xy[i][1] - ay
            t = 0 if not length2 else max(0, min(1, (px * dx + py * dy) / length2))
            d = math.hypot(px - t * dx, py - t * dy)
            if d > far:
                far, at = d, i
        if far > tolerance_m:
            keep.add(at)
            stack += [(a, at), (at, b)]
    return [pts[i] for i in sorted(keep)]


def join(segments):
    """端が一致する線分をつないで、長い線にまとめる。"""
    segments = [[tuple(p) for p in s] for s in segments]
    ends = collections.defaultdict(set)
    for i, s in enumerate(segments):
        ends[s[0]].add(i)
        ends[s[-1]].add(i)
    used, out = set(), []
    for i in range(len(segments)):
        if i in used:
            continue
        used.add(i)
        line = list(segments[i])
        for _ in range(2):
            while True:
                nxt = [j for j in ends[line[-1]] if j not in used]
                if len(ends[line[-1]]) != 2 or not nxt:
                    break
                used.add(nxt[0])
                s = segments[nxt[0]]
                line += (s if s[0] == line[-1] else s[::-1])[1:]
            line.reverse()
        out.append(line)
    return out


def shapes(src, read_json):
    groups = collections.defaultdict(list)
    for f in read_json(src, "N02-24_GML.zip", "RailroadSection.geojson"):
        p = f["properties"]
        # N02_002: 1=新幹線 2=JR在来線 3=公営 4=民営 5=第三セクター
        groups[(p["N02_004"], p["N02_003"], int(p["N02_002"]))].append(
            f["geometry"]["coordinates"])
    out, before, after = [], 0, 0
    for (operator, line, kind), segments in sorted(groups.items()):
        paths = []
        for path in join(segments):
            before += len(path)
            path = simplify(path, 25)
            after += len(path)
            flat, last = [], (0, 0)
            for lon, lat in path:
                now = (round(lat * 1e5), round(lon * 1e5))
                flat += [now[0] - last[0], now[1] - last[1]]
                last = now
            paths.append(flat)
        out.append([f"{operator} {line}", kind, paths])
    print(f"路線の形: {len(out)} 路線, 点 {before:,} → {after:,}")
    return out


def existing(cal, src):
    """実在の路線を、駅の並びと実績（人／日）つきで書き出す。"""
    _, lines, combined = cal.load(src)
    out = []
    for line, m in sorted(lines.items()):
        if "新幹線" in line[1] or len(m) < 3:
            continue
        names, items = list(m), list(m.values())
        order = cal.chain([it[0] for it in items])
        stops = []
        for i in order:
            pos, daily, gid = items[i]
            # 他の路線の分も足されている駅の値は、比較に使わない
            ok = daily > 0 and (gid, line[0]) not in combined
            stops.append([names[i], round(pos[0], 5), round(pos[1], 5),
                          daily if ok else None])
        if any(s[3] for s in stops):
            out.append([" ".join(line), stops])
    print(f"実在路線: {len(out)}")
    return out


# 見本。文字列は実在の駅名（目安の位置に最も近いもの）、組は名前と位置（およその位置）
SAMPLES = [
    ("大阪・梅田から天王寺", "rail", "tunnel", (34.68, 135.50),
     ["大阪", "本町", "難波", "大国町", "天王寺"], {}),
    ("東京・豊洲から住吉", "rail", "tunnel", (35.67, 139.80),
     ["豊洲", "東陽町", "住吉"], {}),
    ("東京・環八ぞい（赤羽から田園調布）", "rail", "tunnel", (35.70, 139.65),
     ["赤羽", "ときわ台", "練馬春日町", "練馬高野台", "井荻", "荻窪", "八幡山",
      "千歳船橋", "二子玉川", "田園調布"], {}),
    ("横浜・中山から根岸", "rail", "tunnel", (35.45, 139.57),
     ["中山", "二俣川", "東戸塚", "上大岡", "根岸"], {}),
    ("札幌・福住から北広島", "rail", "elevated", (42.99, 141.45),
     ["福住", ("清田", 42.9995, 141.4440), ("大曲", 42.9620, 141.4700), "北広島"], {}),
    ("名古屋・金山から名古屋港の先へ", "rail", "elevated", (35.12, 136.89),
     ["金山", "東海通", "名古屋港", "金城ふ頭"], {}),
    ("沖縄・那覇から名護", "rail", "elevated", (26.21, 127.68),
     ["旭橋", ("浦添", 26.2460, 127.7220), ("宜野湾", 26.2816, 127.7786),
      ("沖縄市", 26.3344, 127.8056), ("うるま", 26.3792, 127.8575),
      ("恩納", 26.4975, 127.8536), ("名護", 26.5915, 127.9773)],
     {"speed": 60, "fare": 600}),
    ("路面電車・岡山駅から岡山大学", "rail", "lrt", (34.67, 133.93),
     ["岡山", "法界院", ("岡山大学", 34.6890, 133.9220)],
     {"seats": 160, "trips": 100, "speed": 18, "fare": 200}),
    ("バス・吉祥寺から調布", "bus", "road", (35.68, 139.56),
     ["吉祥寺", "三鷹", ("三鷹市役所", 35.6835, 139.5596), "調布"], {}),
    ("航空・羽田から新千歳", "air", "air", None,
     ["東京国際空港", "新千歳空港"], {"trips": 50, "seats": 300}),
    ("航空・神戸から那覇", "air", "air", None, ["神戸空港", "那覇空港"], {}),
]


def samples(cal):
    stations = json.loads((DATA / "stations.json").read_text(encoding="utf-8"))
    airports = json.loads((DATA / "airports.json").read_text(encoding="utf-8"))
    out = []
    for title, mode, structure, near, stops, extra in SAMPLES:
        placed = []
        for s in stops:
            if isinstance(s, tuple):
                placed.append(list(s))
                continue
            pool = airports if mode == "air" else stations
            hits = [p for p in pool if p["name"] == s]
            if not hits:
                raise SystemExit(f"{title}: 「{s}」が見つからない")
            hit = min(hits, key=lambda p: 0 if near is None else
                      cal.km(near, (p["lat"], p["lon"])))
            placed.append([s, hit["lat"], hit["lon"]])
        legs = [round(cal.km(a[1:], b[1:]), 1) for a, b in zip(placed, placed[1:])]
        print(f"  {title}: 区間 {legs} km")
        out.append({"name": title, "mode": mode, "structure": structure,
                    "stops": placed, **extra})
    return out


if __name__ == "__main__":
    src = pathlib.Path(sys.argv[1])
    build, cal = module("build_data"), module("calibrate")
    build.write_json(DATA / "lines.json", shapes(src, build.read_json))
    build.write_json(DATA / "existing.json", existing(cal, src))
    build.write_json(DATA / "samples.json", samples(cal))
