# 負荷試験シナリオ（自己試験の見本）

## 上限

| 項目 | 上限 | 出所 |
|---|---|---|
| 同時数 | 5 | 見本 |
| 時間 | 1 分 | 見本 |
| 総リクエスト数 | 100 | 見本 |

## シナリオ

| ID | 要件 | SLI | 操作 | 負荷 | 計測の NRQL | 件数の NRQL | 合格の条件 |
|---|---|---|---|---|---|---|---|
| TST-3 | NFR-1 | SLI-1 | API-1 | constant-arrival-rate、5 回/秒、2 秒、2 VU | `SELECT percentile(duration, 95) FROM Transaction WHERE appName = 'sample-be'` | `SELECT count(*) FROM Transaction WHERE appName = 'sample-be'` | `<= 0.5` |
| TST-4 | NFR-2 | SLI-2 | API-1 | shared-iterations、3 反復、1 VU、maxDuration 40 秒 + gracefulStop 5 秒。ブラウザ（chromium）で FE の画面を開く | `SELECT max(duration) FROM PageView WHERE appName = 'sample-fe'` | `SELECT count(*) FROM PageView WHERE appName = 'sample-fe'` | `<= 3` |

## リソース使用量

| 項目 | 計測の NRQL |
|---|---|
| BE の CPU | `SELECT average(cpuPercent) FROM SystemSample WHERE hostname = 'sample-host'` |
