#!/usr/bin/env bash
# newrelic-nrql の、応答の JSON から値を取り出して合格の条件と比べる部分の自己試験（ネットワークに出ない）
# 使い方: リポジトリのルートで bash test/newrelic-nrql/assert.sh
set -euo pipefail

dir=test/newrelic-nrql
nrql=newrelic-nrql/nrql.sh
errors=0

check() { # $1 名前、$2 期待する出力、$3 期待する終了コード、$4… コマンド
  local name="$1" want="$2" want_rc="$3" out rc=0
  shift 3
  out="$("$@" 2>&1)" || rc=$?
  if [ "$rc" -ne "$want_rc" ] || { [ -n "$want" ] && [ "$out" != "$want" ]; }; then
    echo "::error::$name: 出力「$out」終了コード $rc（期待: 「$want」終了コード $want_rc）"
    errors=$((errors + 1))
  else
    echo "$name: 「$out」終了コード $rc"
  fi
}

check 件数 120 0 bash "$nrql" value "$dir/count.json"
check 百分位 0.234 0 bash "$nrql" value "$dir/percentile.json"
check 値なし null 0 bash "$nrql" value "$dir/no-value.json"
check "FACET の行が 2 つ" "" 1 bash "$nrql" value "$dir/facet.json"
check "数値が 2 つ" "" 1 bash "$nrql" value "$dir/two-values.json"
check "errors の応答" "" 1 bash "$nrql" value "$dir/errors.json"

check 以下で合格 true 0 bash "$nrql" compare 0.234 "<= 0.5"
check 以下で不合格 false 0 bash "$nrql" compare 0.6 "<= 0.5"
check 未満の境界 false 0 bash "$nrql" compare 0.5 "< 0.5"
check 以上で合格 true 0 bash "$nrql" compare 99.9 ">= 99.5"
check より大きいの境界 false 0 bash "$nrql" compare 99.5 ">99.5"
check インラインコードの条件 true 0 bash "$nrql" compare 1 '`<= 1`'
check 負の数 true 0 bash "$nrql" compare -2 "< -1"
check 形の違う条件 "" 2 bash "$nrql" compare 1 "== 1"
check 単位付きの条件 "" 2 bash "$nrql" compare 1 "<= 1ms"

# errors[].message だけを出し、アカウント ID を伏せる
check "errors の伏せ字" "Account *** is not authorized for this request
NRQL Syntax Error: Error at line 1 position 8" 0 env NEW_RELIC_ACCOUNT_ID=1234567 bash "$nrql" errors "$dir/errors.json"

[ "$errors" -eq 0 ] || { echo "不一致: $errors 件"; exit 1; }
echo "newrelic-nrql の値の取り出しと比較: 期待どおり"
