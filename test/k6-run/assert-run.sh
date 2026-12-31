#!/usr/bin/env bash
# k6-run の実行のモードの自己試験の判定（.github/workflows/ci.yml の self-test-k6-run から呼ぶ）
# 環境変数: INTEGRATION、FAILING、FAILING_OUTCOME、LOAD、BROWSER（各実行の出力 result-line）、LOAD_REQUESTS、LOAD_START、LOAD_END、
#   NRQL_QUERY、NRQL_COUNT_QUERY、NRQL_CONDITION、NRQL_RESOURCES、BROWSER_OUTCOME、BROWSER_REQUESTS
set -euo pipefail

FE=1111111111111111111111111111111111111111
BE=2222222222222222222222222222222222222222

expect() {
  local name="$1" line="$2" filter="$3"
  if ! jq -e --arg fe "$FE" --arg be "$BE" "$filter" <<< "$line" > /dev/null; then
    echo "::error::$name: 期待と違う: $filter"
    echo "$line"
    exit 1
  fi
  echo "$name: $filter"
}

common='.part == "k6-run" and .fe == $fe and .be == $be and (.ref | test("^[0-9a-f]{40}$")) and .startMs < .endMs and (.startMs | tostring | length) == 13'

expect 合格する外部結合試験 "$INTEGRATION" "$common"
expect 合格する外部結合試験 "$INTEGRATION" '.test == "integration" and .scenario == null and .result == "pass" and .exitCode == 0 and .failedThresholds == []'
expect 合格する外部結合試験 "$INTEGRATION" '[.scenarios[].tst] == ["TST-1", "TST-2"] and all(.scenarios[]; .result == "pass" and .checks.fails == 0 and .failedChecks == [] and .failedRate == 0 and (.p95Ms | type) == "number" and .maxMs >= .p95Ms)'
expect 合格する外部結合試験 "$INTEGRATION" '(.scenarios[] | select(.tst == "TST-1") | .requests == 2 and .checks.passes == 2) and (.scenarios[] | select(.tst == "TST-2") | .requests == 1 and .checks.passes == 1)'

[ "$FAILING_OUTCOME" = failure ] || { echo "::error::不合格の見本で k6-run が失敗しない"; exit 1; }
expect 不合格の外部結合試験 "$FAILING" "$common"
expect 不合格の外部結合試験 "$FAILING" '.result == "fail" and .exitCode == 99'
expect 不合格の外部結合試験 "$FAILING" '.failedThresholds == [{"metric": "checks{tst:TST-2}", "threshold": "rate==1"}]'
expect 不合格の外部結合試験 "$FAILING" '(.scenarios[] | select(.tst == "TST-1") | .result == "pass") and (.scenarios[] | select(.tst == "TST-2") | .result == "fail" and .checks.fails == 1 and .failedChecks == ["TST-2 BE が状態を返す"] and .failedRate == 1)'

expect 負荷試験 "$LOAD" "$common"
expect 負荷試験 "$LOAD" '.test == "load" and .scenario == "TST-3" and .result == "pass" and .exitCode == 0 and ([.scenarios[].tst] == ["TST-3"])'
expect 負荷試験 "$LOAD" '.scenarios[0] | .requests >= 5 and .requests <= 100 and .checks.fails == 0'
[ "$LOAD_REQUESTS" = "$(jq -r '.scenarios[0].requests' <<< "$LOAD")" ] || { echo "::error::出力 requests が結果の行と違う"; exit 1; }
[ "$LOAD_START" = "$(jq -r '.startMs' <<< "$LOAD")" ] && [ "$LOAD_END" = "$(jq -r '.endMs' <<< "$LOAD")" ] || { echo "::error::出力 start-ms・end-ms が結果の行と違う"; exit 1; }
[ "$NRQL_QUERY" = "SELECT percentile(duration, 95) FROM Transaction WHERE appName = 'sample-be'" ] || { echo "::error::出力 nrql-query が違う: $NRQL_QUERY"; exit 1; }
[ "$NRQL_COUNT_QUERY" = "SELECT count(*) FROM Transaction WHERE appName = 'sample-be'" ] || { echo "::error::出力 nrql-count-query が違う"; exit 1; }
[ "$NRQL_CONDITION" = "<=0.5" ] || { echo "::error::出力 nrql-condition が違う: $NRQL_CONDITION"; exit 1; }
jq -e '. == [{"name": "BE の CPU", "query": "SELECT average(cpuPercent) FROM SystemSample WHERE hostname = '"'"'sample-host'"'"'"}]' <<< "$NRQL_RESOURCES" > /dev/null \
  || { echo "::error::出力 nrql-resources が違う: $NRQL_RESOURCES"; exit 1; }

# ブラウザの負荷試験（TST-4。3 反復で、反復ごとに画面を開いて目印の要求を 1 回送る）
echo "ブラウザの負荷試験: outcome ${BROWSER_OUTCOME:-—}、requests ${BROWSER_REQUESTS:-—}"
[ -n "$BROWSER" ] || { echo "::error::ブラウザの負荷試験: 結果の行が無い（k6 を実行する前に止まった）"; exit 1; }
expect ブラウザの負荷試験 "$BROWSER" "$common"
expect ブラウザの負荷試験 "$BROWSER" '.test == "load" and .scenario == "TST-4" and .result == "pass" and .exitCode == 0 and ([.scenarios[].tst] == ["TST-4"])'
expect ブラウザの負荷試験 "$BROWSER" '.scenarios[0] | .checks.fails == 0 and .checks.passes > 0 and .requests == 3'
[ "$BROWSER_OUTCOME" = success ] || { echo "::error::ブラウザの負荷試験の k6-run が失敗した"; exit 1; }
[ "$BROWSER_REQUESTS" = 3 ] || { echo "::error::ブラウザの負荷試験の出力 requests が 3 でない: $BROWSER_REQUESTS"; exit 1; }
echo "k6-run の実行のモード: 期待どおり"
