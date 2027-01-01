"""国の 3D 都市モデル（PLATEAU）の建物データの場所を、app/web/scene/plateau.json にまとめる。

市区町村ごとに、屋根の形のあるもの（LOD2、写真なし）を優先し、なければ箱の形（LOD1）を使う。
出力は [西, 南, 東, 北, URL] の並び。配信元の URL は更新で変わるので、ときどき作り直す。
"""
import concurrent.futures
import json
import math
import pathlib
import urllib.request

CATALOG = "https://api.plateauview.mlit.go.jp/datacatalog/plateau-datasets"
OUT = pathlib.Path(__file__).resolve().parent.parent / "app/web/scene/plateau.json"


def fetch(url):
    for _ in range(4):
        try:
            return json.load(urllib.request.urlopen(url, timeout=90))
        except Exception as e:
            error = e
    raise error


def rank(d):
    # 写真なしの LOD2、写真つきの LOD2、LOD1 の順。新しいものを先に
    return ({("2", False): 0, ("2", True): 1}.get((d["lod"], d["texture"]), 2
             if d["lod"] == "1" else 9), -d["year"])


best = {}
for d in fetch(CATALOG)["datasets"]:
    if d["type_en"] != "bldg" or d["format"] != "3D Tiles":
        continue
    key = d["ward_code"] or d["city_code"]
    if key not in best or rank(d) < rank(best[key]):
        best[key] = d


def area(d):
    w, s, e, n = fetch(d["url"])["root"]["boundingVolume"]["region"][:4]
    return [*(round(math.degrees(v), 5) for v in (w, s, e, n)), d["url"]]


with concurrent.futures.ThreadPoolExecutor(12) as pool:
    rows = list(pool.map(area, [best[k] for k in sorted(best)]))
OUT.write_text(json.dumps({
    "source": "国土交通省 Project PLATEAU",
    "tiles": rows}, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
print(len(rows), "市区町村", OUT.stat().st_size, "バイト")
