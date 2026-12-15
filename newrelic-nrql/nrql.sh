#!/usr/bin/env bash
# newrelic-nrql の処理（action.yml から呼ぶ。curl と jq だけを使う）。サブコマンド:
#   run              NRQL を NerdGraph で実行し、件数を待ってから計測の値を合格の条件と比べ、結果の行（ccsdd-result）を出す
#   value <応答>     NerdGraph の応答の JSON から NRQL の結果の 1 つの数値を出す（値が無ければ null。数値が 1 つでなければ終了コード 1）
#   compare <値> <条件>  値が合格の条件（<、<=、>、>= と数値）を満たせば true、満たさなければ false を出す（条件の形が違えば終了コード 2）
#   errors <応答>    応答の errors[].message を、アカウント ID（環境変数 NEW_RELIC_ACCOUNT_ID）を伏せて 1 行ずつ出す
# run の環境変数: NEW_RELIC_API_KEY、NEW_RELIC_ACCOUNT_ID、REGION、QUERY、COUNT_QUERY、CONDITION、START_MS、END_MS、REQUESTS、RESOURCES、
#   DELAY_SECONDS、ATTEMPTS、INTERVAL_SECONDS
# 問い合わせの本文（アカウント ID を含む）、キー、curl の詳細な出力はログに出さない
set +x
set -euo pipefail

die() {
  echo "::error::$*"
  exit 1
}

value_of() {
  local out rc=0
  out="$(jq '
    (.data.actor.account.nrql.results // null) as $r
    | if ($r | type) != "array" then error("応答に NRQL の結果（results）が無い")
      elif ($r | length) != 1 then error("NRQL の結果の行が 1 つでない（\($r | length) 行）。FACET と TIMESERIES を使わない")
      else
        [$r[0] | .. | numbers] as $n
        | if ($n | length) == 1 then $n[0]
          elif ($n | length) == 0 and ([$r[0] | .. | select(. == null)] | length) > 0 then null
          else error("NRQL の結果が 1 つの数値でない（数値 \($n | length) 個）。集計の関数を 1 つだけ SELECT する")
          end
      end' "$1" 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then
    printf '%s\n' "$out" | sed -E 's/^jq: error \(at [^)]*\): //'
    return 1
  fi
  printf '%s\n' "$out"
}

compare() {
  local cond="${2//\`/}" re='^(<=|>=|<|>)(-?(0|[1-9][0-9]*)(\.[0-9]+)?)$'
  cond="${cond//[[:space:]]/}"
  if [[ ! "$cond" =~ $re ]]; then
    echo "合格の条件の形が違う（$2）。<、<=、>、>= と数値にする（例 <= 1）" >&2
    return 2
  fi
  jq -n --argjson v "$1" --arg op "${BASH_REMATCH[1]}" --argjson n "${BASH_REMATCH[2]}" \
    'if $op == "<" then $v < $n elif $op == "<=" then $v <= $n elif $op == ">" then $v > $n else $v >= $n end'
}

errors_of() {
  jq -r --arg id "${NEW_RELIC_ACCOUNT_ID:-}" '
    [(.errors // [])[] | (.message // "") | tostring | if $id == "" then . else gsub($id; "***") end] | .[]' "$1" 2> /dev/null \
    || echo "（応答が JSON でない）"
}

# NRQL を 1 回実行し、応答を $2 に書く。0: 成功、1: 一時的な失敗（再試行する）、2: 恒久的な失敗
nrql_query() {
  local body code rc=0
  body="$(mktemp -p "$WORK")"
  # NRQL とアカウント ID は GraphQL の変数にし、jq で JSON の文字列と数値にする（アカウント ID はコマンドの引数に置かない）
  jq -n --arg q "$1" \
    '{query: "query($id: Int!, $nrql: Nrql!) { actor { account(id: $id) { nrql(query: $nrql) { results } } } }",
      variables: {id: (env.NEW_RELIC_ACCOUNT_ID | tonumber), nrql: $q}}' > "$body"
  code="$(curl -s -o "$2" -w '%{http_code}' --max-time 60 -H @"$HEADER" -H 'Content-Type: application/json' --data-binary @"$body" "$ENDPOINT")" || rc=$?
  rm -f "$body"
  if [ "$rc" -ne 0 ]; then
    echo "::warning::NerdGraph に届かなかった（curl の終了コード $rc）"
    return 1
  fi
  if [ "$code" != 200 ]; then
    echo "::warning::NerdGraph の応答の HTTP の状態が $code"
    errors_of "$2" | sed 's/^/  errors[].message: /'
    case "$code" in
      429 | 5??) return 1 ;;
      *) return 2 ;;
    esac
  fi
  if jq -e '(.errors // []) | length > 0' "$2" > /dev/null 2>&1; then
    echo "::warning::NerdGraph の応答に errors がある（HTTP の状態 $code）"
    errors_of "$2" | sed 's/^/  errors[].message: /'
    return 2
  fi
  return 0
}

emit() {
  local line
  line="$(jq -c -n --arg result "$1" --arg reason "$2" --argjson value "$3" --argjson count "$4" --argjson attempts "$5" \
    --arg condition "$CONDITION" --argjson requests "$REQUESTS" --argjson start "$START_MS" --argjson end "$END_MS" --argjson resources "$6" \
    '{part: "newrelic-nrql", result: $result, reason: (if $reason == "" then null else $reason end), value: $value, condition: $condition,
      count: $count, requests: $requests, attempts: $attempts, startMs: $start, endMs: $end, resources: $resources}')"
  echo "ccsdd-result $line"
  {
    echo "result=$1"
    echo "value=$(jq -r '.value // ""' <<< "$line")"
    echo "count=$(jq -r '.count // ""' <<< "$line")"
    echo "result-line=$line"
  } >> "$GITHUB_OUTPUT"
}

cmd_run() {
  case "$REGION" in
    US | us) ENDPOINT=https://api.newrelic.com/graphql ;;
    EU | eu) ENDPOINT=https://api.eu.newrelic.com/graphql ;;
    *) die "region は US か EU にする（${REGION:-空}）" ;;
  esac
  [ -n "${NEW_RELIC_API_KEY:-}" ] || die "環境変数 NEW_RELIC_API_KEY（User キー）が無い。ssm-parameter-env で入れる"
  [[ "$NEW_RELIC_API_KEY" != *$'\n'* && "$NEW_RELIC_API_KEY" != *$'\r'* ]] || die "NEW_RELIC_API_KEY が複数行"
  [[ "${NEW_RELIC_ACCOUNT_ID:-}" =~ ^[1-9][0-9]{0,17}$ ]] || die "環境変数 NEW_RELIC_ACCOUNT_ID（数字のアカウント ID）が無いか形が違う"
  echo "::add-mask::$NEW_RELIC_ACCOUNT_ID"
  local q
  for q in "$QUERY" "$COUNT_QUERY"; do
    [ -n "$q" ] || die "query と count-query を渡す"
  done
  if grep -qiwE 'SINCE|UNTIL' <<< "$QUERY $COUNT_QUERY"; then
    die "NRQL に SINCE か UNTIL がある（部品が start-ms と end-ms で足す）"
  fi
  compare 0 "$CONDITION" > /dev/null 2>&1 || die "condition の形が違う（${CONDITION:-空}）。<、<=、>、>= と数値にする（例 <= 1）"
  [[ "$START_MS" =~ ^[0-9]{13}$ && "$END_MS" =~ ^[0-9]{13}$ ]] || die "start-ms と end-ms はミリ秒の Unix 時刻（13 桁）にする"
  [ "$START_MS" -lt "$END_MS" ] || die "start-ms が end-ms より前でない"
  [[ "$REQUESTS" =~ ^[1-9][0-9]*$ ]] || die "requests は 1 以上の整数にする（k6 が要求を送っていなければ測れない）: ${REQUESTS:-空}"
  jq -e 'type == "array" and all(.[]; (.name | type) == "string" and (.query | type) == "string" and .query != "")' <<< "$RESOURCES" > /dev/null \
    || die "resources は [{\"name\": …, \"query\": …}] の JSON の配列にする"
  if jq -r '.[].query' <<< "$RESOURCES" | grep -qiwE 'SINCE|UNTIL'; then
    die "リソース使用量の NRQL に SINCE か UNTIL がある"
  fi
  [[ "$DELAY_SECONDS" =~ ^[0-9]+$ && "$ATTEMPTS" =~ ^[1-9][0-9]*$ && "$INTERVAL_SECONDS" =~ ^[0-9]+$ ]] \
    || die "delay-seconds と interval-seconds は 0 以上、attempts は 1 以上の整数にする"

  WORK="$(mktemp -d -p "${RUNNER_TEMP:-/tmp}" nrql.XXXXXX)"
  HEADER="$WORK/header"
  trap 'rm -rf "$WORK"' EXIT
  (umask 077 && printf 'API-Key: %s\n' "$NEW_RELIC_API_KEY" > "$HEADER")
  local range="SINCE $START_MS UNTIL $END_MS" resp="$WORK/response.json" now wait i rc count="null" value="null" reached=false ok resources='[]'

  now="$(date +%s%3N)"
  wait=$(((END_MS + DELAY_SECONDS * 1000 - now + 999) / 1000))
  if [ "$wait" -gt 0 ]; then
    echo "取り込みを待つ: 終了の $DELAY_SECONDS 秒後まで $wait 秒"
    sleep "$wait"
  fi
  for ((i = 1; i <= ATTEMPTS; i++)); do
    rc=0
    nrql_query "$COUNT_QUERY $range" "$resp" || rc=$?
    if [ "$rc" -eq 2 ]; then
      emit error "件数の NRQL を実行できない（NerdGraph のエラー）" null null "$i" '[]'
      return
    fi
    if [ "$rc" -eq 0 ]; then
      if ! count="$(value_of "$resp")"; then
        emit error "件数の NRQL の結果を読めない: $count" null null "$i" '[]'
        return
      fi
      [ "$count" = null ] && count=0
      echo "件数 $count / k6 が送った要求の数 $REQUESTS（$i 回目）"
      if jq -e -n --argjson c "$count" --argjson r "$REQUESTS" '$c >= $r' > /dev/null; then
        reached=true
        break
      fi
    else
      count=null
    fi
    if [ "$i" -lt "$ATTEMPTS" ]; then sleep "$INTERVAL_SECONDS"; fi
  done
  [ "$i" -gt "$ATTEMPTS" ] && i="$ATTEMPTS"

  for q in $(jq -r 'keys[]' <<< "$RESOURCES"); do
    local name rq rv
    name="$(jq -r --argjson k "$q" '.[$k].name' <<< "$RESOURCES")"
    rq="$(jq -r --argjson k "$q" '.[$k].query' <<< "$RESOURCES")"
    rc=0
    nrql_query "$rq $range" "$resp" || rc=$?
    if [ "$rc" -eq 0 ] && rv="$(value_of "$resp")"; then
      resources="$(jq -c --arg n "$name" --argjson v "$rv" '. + [{name: $n, value: $v}]' <<< "$resources")"
    else
      echo "::warning::リソース使用量「$name」を読めなかった"
      resources="$(jq -c --arg n "$name" '. + [{name: $n, value: null}]' <<< "$resources")"
    fi
  done

  if ! $reached; then
    emit unmeasured "件数が $ATTEMPTS 回の問い合わせで k6 が送った要求の数に届かなかった" null "$count" "$i" "$resources"
    return
  fi
  rc=0
  nrql_query "$QUERY $range" "$resp" || rc=$?
  if [ "$rc" -ne 0 ]; then
    emit error "計測の NRQL を実行できない" null "$count" "$i" "$resources"
    return
  fi
  if ! value="$(value_of "$resp")"; then
    emit error "計測の NRQL の結果を読めない: $value" null "$count" "$i" "$resources"
    return
  fi
  if [ "$value" = null ]; then
    emit unmeasured "計測の NRQL の値が無い" null "$count" "$i" "$resources"
    return
  fi
  ok="$(compare "$value" "$CONDITION")"
  if [ "$ok" = true ]; then
    emit pass "" "$value" "$count" "$i" "$resources"
  else
    emit fail "" "$value" "$count" "$i" "$resources"
  fi
}

case "${1:-}" in
  run) cmd_run ;;
  value) value_of "$2" ;;
  compare) compare "$2" "$3" ;;
  errors) errors_of "$2" ;;
  *) die "使い方: nrql.sh run | value <応答> | compare <値> <条件> | errors <応答>" ;;
esac
