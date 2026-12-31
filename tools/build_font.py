"""アプリに入れる Noto Sans JP を、使う字だけに絞って作る。

使い方: python3 -I tools/build_font.py <400 の ttf> <600 の ttf>
        python3 -I tools/build_font.py --check   （足りない字がないか確かめる）
入れる字: 画面の文言とデータ（駅名・路線名など）の字、かな・記号・JIS 第 1 水準の漢字。
"""
import pathlib
import sys

from fontTools import subset
from fontTools.ttLib import TTFont

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "app" / "fonts"


def used():
    """画面に出る字。"""
    files = [*ROOT.glob("app/lib/*.dart"),
             *ROOT.glob("packages/atlas_core/lib/src/*.dart"),
             *(ROOT / "data" / f"{n}.json"
               for n in ("stations", "existing", "airports", "samples", "lines"))]
    text = "".join(f.read_text(encoding="utf-8") for f in files)
    return {c for c in text if c.isprintable() and c != "\ufeff"}


def common():
    """利用者が打ちそうな字（英数・記号・かな・JIS 第 1 水準）。"""
    out = {chr(c) for c in range(0x20, 0x7F)} | {"\u00a0", "−"}
    for row in range(0x21, 0x50):
        for col in range(0x21, 0x7F):
            try:
                out.add(bytes([row | 0x80, col | 0x80]).decode("euc_jp"))
            except UnicodeDecodeError:
                pass
    return out


def covered(path):
    return {chr(c) for c in TTFont(path).getBestCmap()}


if __name__ == "__main__":
    targets = {w: OUT / f"NotoSansJP-{w}.ttf" for w in (400, 600)}
    if sys.argv[1] != "--check":
        chars = used() | common()
        for source, path in zip(sys.argv[1:3], targets.values()):
            font = TTFont(source)
            options = subset.Options()
            options.layout_features = ["kern", "tnum", "palt", "ccmp", "locl"]
            options.hinting = False
            tool = subset.Subsetter(options)
            tool.populate(text="".join(chars))
            tool.subset(font)
            font.save(path)
    for path in targets.values():
        missing = used() - covered(path)
        print(path.name, f"{path.stat().st_size:,} バイト", "足りない字:",
              "".join(sorted(missing)) or "なし")
        if missing:
            sys.exit(1)
