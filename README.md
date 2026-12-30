# 路線アトラス

架空の鉄道・バス・航空路線を、日本全国の実データで試算するアプリ。2026-12-30 からゼロベースで作り直し中。

公開版: https://kami2news.github.io/route-atlas/ （見本の路線は `?demo=1`）

## 構成

| 場所 | 中身 |
|---|---|
| `packages/atlas_core` | 需要・収支の計算（画面に依存しない Dart） |
| `app` | Flutter アプリ（スマホと PC、デザインは KM1） |
| `tools` | 公開データをアプリ用に変換する処理 |
| `docs/design.md` | 設計と決めたこと |
