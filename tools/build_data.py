"""公開データをアプリ用に変換する。使い方: python3 -I tools/build_data.py <ダウンロード先>

<ダウンロード先> の中身
  mesh/*.zip          e-Stat 国勢調査2020 1kmメッシュ (T001140)
  jobs/*.zip          e-Stat 令和3年経済センサス‐活動調査 1kmメッシュ (T001146)
  ksj/S12-25_GML.zip  国土数値情報 駅別乗降客数
  ksj/C28-21_GML.zip  国土数値情報 空港
  air/r07.xlsx        令和7年 空港管理状況調書
"""
import csv
import io
import json
import pathlib
import struct
import sys
import unicodedata
import zipfile

import openpyxl

CENSUS_TOTAL = 126_146_099  # 2020年国勢調査の総人口


def mesh_sum(folder, column, out):
    """1 km メッシュの統計の 1 列を、メッシュ番号と値の組にして書き出す。"""
    cells = {}
    for path in sorted(folder.glob("*.zip")):
        with zipfile.ZipFile(path) as z:
            text = z.read(z.namelist()[0]).decode("cp932")
        rows = csv.reader(io.StringIO(text))
        header = next(rows)
        key, pop = header.index("KEY_CODE"), header.index(column)
        next(rows)  # 日本語の見出し
        for row in rows:
            if row[pop].isdigit() and int(row[pop]) > 0:
                code = int(row[key])
                cells[code] = cells.get(code, 0) + int(row[pop])
    with open(out, "wb") as f:
        for code, n in sorted(cells.items()):
            f.write(struct.pack("<II", code, n))
    return len(cells), sum(cells.values())


def read_json(src, zip_name, member):
    """配布元はフォルダ名と中の文字コードが揃わないので、両方を試す。"""
    with zipfile.ZipFile(src / "ksj" / zip_name) as z:
        names = sorted((n for n in z.namelist() if n.endswith(member)),
                       key=lambda n: "UTF-8" not in n)
        raw = z.read(names[0])
    try:
        text = raw.decode("utf-8-sig")
    except UnicodeDecodeError:
        text = raw.decode("cp932")
    return json.loads(text)["features"]


def points(geometry):
    c = geometry["coordinates"]
    while isinstance(c[0][0], list):
        c = c[0]
    return c


def center(pts):
    return (round(sum(p[1] for p in pts) / len(pts), 5),
            round(sum(p[0] for p in pts) / len(pts), 5))


def stations(src, out):
    """同じ駅（駅グループ）をまとめ、2024年度の乗降客数を合計する。"""
    groups = {}
    for f in read_json(src, "S12-25_GML.zip", "NumberOfPassengers.geojson"):
        p = f["properties"]
        gid = p["S12_001g"] or f"{p['S12_002']}{p['S12_003']}"
        g = groups.setdefault((gid, p["S12_001"]),
                              {"pts": [], "riders": None, "lines": set()})
        g["pts"] += points(f["geometry"])
        g["lines"].add(f'{p["S12_002"]} {p["S12_003"]}')
        # S12_058..061 = 2024年度の 重複・有無・備考・乗降客数
        if p["S12_059"] == 1 and p["S12_061"]:
            g["riders"] = (g["riders"] or 0) + p["S12_061"]
    result = []
    for (_, name), g in sorted(groups.items()):
        lat, lon = center(g["pts"])
        result.append({"name": name, "lat": lat, "lon": lon,
                       "daily": g["riders"], "lines": sorted(g["lines"])})
    write_json(out / "stations.json", result)
    return result


def key(name):
    s = unicodedata.normalize("NFKC", name).split("(")[0]
    for word in (" ", "国際", "空港", "飛行場"):
        s = s.replace(word, "")
    return s


# 位置データと調書で名前が違う空港
ALIASES = {"新石垣": "石垣"}


def airports(src, out):
    """乗降客数は暦年2025年の合計（国際＋国内）。"""
    ws = openpyxl.load_workbook(src / "air" / "r07.xlsx", read_only=True,
                                data_only=True)["空港管理状況調書"]
    passengers, current = {}, None
    for r in ws.iter_rows(values_only=True):
        if r[2] == "空港名 ：":
            current = key(str(r[3]))
        elif current and str(r[2]).replace(" ", "") == "暦年計":
            passengers.setdefault(current, (r[13], r[12]))  # 合計, 国内線
    result, seen = [], set()
    for f in read_json(src, "C28-21_GML.zip", "C28-21_Airport.geojson"):
        name = f["properties"]["C28_005"]
        if name in seen or "（" in name or f["properties"]["C28_004"] != "供用中":
            continue
        seen.add(name)
        lat, lon = center(points(f["geometry"]))
        yearly, domestic = passengers.get(ALIASES.get(key(name), key(name)),
                                          (None, None))
        result.append({"name": name, "lat": lat, "lon": lon,
                       "yearly": yearly if isinstance(yearly, int) else None,
                       "domestic": domestic if isinstance(domestic, int) else None})
    write_json(out / "airports.json", result)
    return result


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, separators=(",", ":")),
                    encoding="utf-8")


if __name__ == "__main__":
    src = pathlib.Path(sys.argv[1])
    out = pathlib.Path(__file__).resolve().parent.parent / "data"
    out.mkdir(exist_ok=True)
    cells, total = mesh_sum(src / "mesh", "T001140001", out / "population.bin")
    print(f"人口: {cells} 区画, {total:,} 人 (国勢調査との差 {total - CENSUS_TOTAL:+,})")
    cells, total = mesh_sum(src / "jobs", "T001146022", out / "jobs.bin")
    print(f"従業者: {cells} 区画, {total:,} 人 (公表は国・地方公共団体を含めて 6,243 万人)")
    st = stations(src, out)
    print(f"駅: {len(st)}, 乗降客数あり {sum(1 for s in st if s['daily'])}")
    print([(s["name"], s["daily"]) for s in sorted(st, key=lambda s: -(s["daily"] or 0))[:6]])
    ap = airports(src, out)
    print(f"空港: {len(ap)}, 乗降客数あり {sum(1 for a in ap if a['yearly'])}")
    print([(a["name"], a["yearly"]) for a in sorted(ap, key=lambda a: -(a["yearly"] or 0))[:6]])
    print("乗降客数なし:", [a["name"] for a in ap if not a["yearly"]])
