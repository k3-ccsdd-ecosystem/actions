# 負荷試験シナリオ（違反の見本: 時間の上限が未決定）

## 上限

| 項目 | 上限 | 出所 |
|---|---|---|
| 同時数 | 5 | 見本 |
| 時間 | 未決定（無い値） | — |
| 総リクエスト数 | 100 | 見本 |

## シナリオ

| ID | 要件 | SLI | 操作 | 負荷 | 計測の NRQL | 件数の NRQL | 合格の条件 |
|---|---|---|---|---|---|---|---|
| TST-3 | NFR-1 | SLI-1 | API-1 | constant-arrival-rate、5 回/秒、2 秒、2 VU | `SELECT percentile(duration, 95) FROM Transaction WHERE appName = 'sample-be'` | `SELECT count(*) FROM Transaction WHERE appName = 'sample-be'` | `<= 0.5` |
