#!/usr/bin/env bash
# k6-run の処理（action.yml から呼ぶ）。サブコマンド:
#   source  入力を確かめ、試験のファイル（directory）を取り出す
#   check   k6 のバイナリを確かめ、スクリプトの決まりと負荷の上限を検査する（違反があれば失敗し、run に進まない）
#   run     k6 で試験を実行し、結果の行（ccsdd-result）を出す
# 環境変数（action.yml が渡す）: ACTION_DIR、MODE、TEST、SCENARIO、ROOT、DIRECTORY、STAGE_BRANCH、REF、FE_URL_IN、BE_URL_IN、RUN_ID_IN、
#   FE_INPUT_ID、BE_INPUT_ID、K6_VERSION、K6_SHA256、WORK、SRC_REF、SCRIPT
set -euo pipefail

die() {
  echo "::error::$*"
  exit 1
}

jqk() {
  jq -L "$ACTION_DIR" "$@"
}

# 文書 $1 の、見出し $2（番号の接頭辞は無視）の後の最初の表を、行ごとのオブジェクト（列の名前がキー）の JSON の配列にする
# セルの \| は | に戻す。表が無ければ []
table_json() {
  awk -v heading="$2" '
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    BEGIN { sep = "\037" }
    /^#/ {
      if (found) exit
      h = $0; sub(/^#+[ \t]+/, "", h); sub(/^[0-9]+(\.[0-9]+)*\.?[ \t]+/, "", h)
      in_sec = (trim(h) == heading); next
    }
    in_sec && /^\|/ {
      found = 1
      if ($0 ~ /^[ \t|:-]+$/) next
      line = $0; gsub(/\\\|/, sep, line)
      n = split(line, c, "|"); out = ""
      for (i = 2; i < n; i++) { v = trim(c[i]); gsub(sep, "|", v); gsub(/\t/, " ", v); out = out (i > 2 ? "\t" : "") v }
      print out; next
    }
    in_sec && found && !/^\|/ { exit }
  ' "$1" | jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t"))
    | if length == 0 then [] else .[0] as $h | .[1:] | map(. as $r | reduce range(0; $h | length) as $i ({}; .[$h[$i]] = ($r[$i] // ""))) end'
}

# k6/browser のシナリオで使うブラウザ: runner のイメージの Google Chrome（deb）。
# k6 が PATH から先に選ぶ /usr/bin/chromium は Chromium の snapshot で、Ubuntu の AppArmor の user namespace の制限でサンドボックスを作れないことがある
CHROME=/opt/google/chrome/chrome
# k6 に渡すブラウザの環境変数（cmd_run が、ブラウザのシナリオのときだけ入れる）と、使うブラウザの実行ファイル
BROWSER_ENV=()
BROWSER_EXE=""

# k6 を、K6_ の環境変数とシステムの環境変数を渡さずに動かす。スクリプトに渡すのは FE_URL、BE_URL、RUN_ID だけ。
# k6 のプロセスに渡す K6_ の環境変数は、ここに書いたものと BROWSER_ENV だけ
run_k6() {
  local sub="$1"
  shift
  env -i "PATH=$PATH" "HOME=$HOME" "TMPDIR=${RUNNER_TEMP:-/tmp}" K6_NO_USAGE_REPORT=true K6_AUTO_EXTENSION_RESOLUTION=false "${BROWSER_ENV[@]}" \
    "$K6" "$sub" --include-system-env-vars=false -e "FE_URL=$FE_URL_IN" -e "BE_URL=$BE_URL_IN" -e "RUN_ID=$RUN_ID_IN" "$@"
}

# 外から来た文（ブラウザの stderr）をログに出す前に、行頭の :: と ##[ を崩し、runner がコマンドとして読まないようにする
neutralize() {
  sed -E -e 's/^([[:space:]]*)::/\1: :/' -e 's/^([[:space:]]*)##\[/\1# #[/'
}

# k6 の検査（k6 inspect --execution-requirements）の出力で、scenario の options に browser の type があれば真
is_browser_scenario() {
  jq -e '[(.scenarios // {})[] | .options.browser.type? // empty] | length > 0' "$1" > /dev/null 2>&1
}

# ブラウザのシナリオの、--out json の点の数を、指標とタグ tst の有無ごとに出す（ブラウザの要求が http_reqs に入るかを、ログで読めるようにする）
browser_counts() {
  [ -s "$1" ] || return 0
  echo "ブラウザのシナリオの計測値の点の数（--out json。数、指標、タグ tst の有無）:"
  gzip -dc "$1" | jq -r 'select(.type == "Point" and (.metric == "http_reqs" or (.metric | startswith("browser_http_req"))))
    | "\(.metric) tst=\(if (.data.tags.tst // "") != "" then "あり" else "なし" end)"' | sort | uniq -c \
    || echo "::warning::計測値の点を数えられなかった"
}

# ブラウザのシナリオが合格しなかったときに、k6 が使ったはずのブラウザを about:blank で直接起動し、stderr の末尾を出す。
# k6 は、ブラウザが起動の途中で終わると stderr の :ERROR: を含む最初の行だけを返し、FATAL の行を出さないため。製品のページは開かない
probe_browser() {
  local exe="$BROWSER_EXE" name rc=0
  if [ -z "$exe" ]; then
    for name in headless_shell chromium chromium-browser google-chrome google-chrome-stable; do
      exe="$(command -v "$name" || true)"
      [ -z "$exe" ] || break
    done
  fi
  if [ -z "$exe" ]; then
    echo "ブラウザの起動の確かめ: ブラウザの実行ファイルが見つからない"
    return 0
  fi
  echo "ブラウザの起動の確かめ（$exe --headless --dump-dom about:blank の stderr の末尾 40 行。行頭の :: と ##[ は崩して出す）:"
  env -i "PATH=$PATH" "HOME=$HOME" "TMPDIR=${RUNNER_TEMP:-/tmp}" timeout 30 "$exe" --headless --dump-dom about:blank \
    > /dev/null 2> "$WORK/browser-probe.err" || rc=$?
  tail -n 40 "$WORK/browser-probe.err" | neutralize
  echo "ブラウザの起動の確かめの終了コード: $rc"
}

# setup-k6-action は取得したバイナリを検証しないため、PATH の k6 の SHA-256 を k6-sha256 と比べる
verify_k6() {
  if [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ]; then
    die "Linux の x86_64 の runner（ubuntu-latest）で呼ぶ（k6-sha256 は linux-amd64 のバイナリの値）"
  fi
  [[ "$K6_SHA256" =~ ^[0-9a-f]{64}$ ]] || die "k6-sha256 は 64 桁の 16 進数（小文字）にする"
  local path actual
  path="$(command -v k6)" || die "k6 が無い"
  K6="$(readlink -f "$path")"
  actual="$(sha256sum "$K6" | cut -d ' ' -f 1)"
  if [ "$actual" != "$K6_SHA256" ]; then
    die "k6 のバイナリの SHA-256（$actual）が k6-sha256 と違う。k6-version を変えたときは、その版の linux-amd64 のバイナリの SHA-256 を k6-sha256 に渡す"
  fi
  echo "k6 $K6_VERSION のバイナリの SHA-256 が k6-sha256 と一致した"
}

# スクリプトの静的な検査。違反を「<コード><TAB><説明>」の行で出す。jq が失敗すれば step を失敗にする（検査を飛ばさない）
static_check() {
  jqk -R -s -r 'include "k6-run"; static_violations[] | .code + "\t" + .message' "$1"
}

cmd_source() {
  [[ "$MODE" == check || "$MODE" == run ]] || die "mode は check か run にする（${MODE:-空}）"
  [[ "$TEST" == integration || "$TEST" == load ]] || die "test は integration か load にする（${TEST:-空}）"
  if [ "$TEST" = load ]; then
    [[ "$SCENARIO" =~ ^TST-[1-9][0-9]*$ ]] || die "test が load のときは、scenario に TST の ID を渡す（例 TST-3）: ${SCENARIO:-空}"
  elif [ -n "$SCENARIO" ]; then
    die "test が integration のときは、scenario を渡さない: $SCENARIO"
  fi
  if [[ ! "$DIRECTORY" =~ ^[A-Za-z0-9_][A-Za-z0-9_./-]*$ ]] || [[ "$DIRECTORY" == *..* ]]; then
    die "directory は root からの相対パスにする: $DIRECTORY"
  fi
  if [ -n "$STAGE_BRANCH" ] && [[ ! "$STAGE_BRANCH" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ ]]; then
    die "stage-branch の形が違う: $STAGE_BRANCH"
  fi
  [[ "$RUN_ID_IN" =~ ^[A-Za-z0-9._-]{1,64}$ ]] || die "run-id は英数字・.・_・- の 64 文字以内にする: $RUN_ID_IN"
  local name value url_re='^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~%/-]*)?$'
  for name in fe-url be-url; do
    if [ "$name" = fe-url ]; then value="$FE_URL_IN"; else value="$BE_URL_IN"; fi
    if [ -z "$value" ]; then
      [ "$MODE" = check ] || die "mode が run のときは、$name を渡す"
    elif [[ ! "$value" =~ $url_re ]]; then
      die "$name の形が違う（http か https の URL。クエリと空白を含めない）: $value"
    fi
  done

  cd "$ROOT"
  local head commit rc work src prefix path top script
  head="$(git rev-parse HEAD)" || die "root（$ROOT）が git のリポジトリの中に無い"
  if [ -n "$REF" ]; then
    [[ "$REF" =~ ^[0-9a-f]{40}$ ]] || die "ref は 40 桁のコミット SHA にする: $REF"
    commit="$REF"
    if [ "$commit" != "$head" ] && ! git cat-file -e "$commit^{commit}" 2> /dev/null; then
      git fetch --quiet --no-tags --depth=1 origin "$commit" || die "コミット $commit を取り出せない"
    fi
    echo "試験のファイルは ref のコミット（$commit）から読む"
  elif [ -n "$STAGE_BRANCH" ]; then
    rc=0
    git ls-remote --exit-code --heads origin "refs/heads/$STAGE_BRANCH" > /dev/null || rc=$?
    if [ "$rc" -eq 0 ]; then
      git fetch --quiet --no-tags --depth=1 origin "refs/heads/$STAGE_BRANCH"
      commit="$(git rev-parse FETCH_HEAD)"
      echo "試験のファイルは $STAGE_BRANCH の先端（$commit）から読む"
    elif [ "$rc" -eq 2 ]; then
      commit="$head"
      echo "リモートに $STAGE_BRANCH が無いため、試験のファイルは取り出したコミット（$commit）から読む"
    else
      die "リモートの $STAGE_BRANCH の有無を確かめられない（git ls-remote の終了コード $rc）"
    fi
  else
    commit="$head"
    echo "試験のファイルは取り出したコミット（$commit）から読む"
  fi

  work="$(mktemp -d -p "${RUNNER_TEMP:-/tmp}" k6-run.XXXXXX)"
  src="$work/src"
  if [ "$commit" = "$head" ]; then
    [ -d "$DIRECTORY" ] || die "$DIRECTORY が無い"
    mkdir -p "$src"
    cp -R "$DIRECTORY/." "$src/"
  else
    prefix="$(git rev-parse --show-prefix)"
    path="${prefix}${DIRECTORY%/}"
    top="$(git rev-parse --show-toplevel)"
    mkdir -p "$work/tree"
    git -C "$top" archive --format=tar "$commit" -- "$path" | tar -x -C "$work/tree" || die "コミット $commit に $DIRECTORY が無い"
    [ -d "$work/tree/$path" ] || die "コミット $commit に $DIRECTORY が無い"
    mv "$work/tree/$path" "$src"
  fi

  if [ "$TEST" = load ]; then script="load/$SCENARIO.js"; else script="integration.js"; fi
  [ -f "$src/$script" ] || die "$DIRECTORY/$script が無い（$commit）"
  [ "$TEST" = integration ] || [ -f "$src/load.md" ] || die "$DIRECTORY/load.md が無い（$commit）"
  [ "$MODE" = check ] || [ -f "$src/inputs.md" ] || die "$DIRECTORY/inputs.md（10-1 の入力記録）が無い（$commit）"
  {
    echo "ref=$commit"
    echo "work=$work"
    echo "script=$script"
  } >> "$GITHUB_OUTPUT"
}

cmd_check() {
  verify_k6
  cd "$WORK/src"
  local violations="$WORK/violations" static limits='{}' nrql='{}' rows rc result
  : > "$violations"
  static="$(static_check "$SCRIPT")"
  if [ "$TEST" = load ]; then
    rows="$(table_json load.md 上限)"
    limits="$(jqk -c -n --argjson rows "$rows" 'include "k6-run"; limits($rows)')"
    echo "上限（load.md）: $(jq -r '"同時数 \(.vus // "—")、時間 \(.seconds // "—") 秒、総リクエスト数 \(.requests // "—")"' <<< "$limits")"
    nrql="$(jqk -c -n --argjson rows "$(table_json load.md シナリオ)" --argjson res "$(table_json load.md リソース使用量)" --arg id "$SCENARIO" \
      'include "k6-run"; load_nrql($rows; $res; $id)')"
  fi
  {
    if [ -n "$static" ]; then printf '%s\n' "$static"; fi
    jq -r '(.errors // [])[] | "limits\t" + .' <<< "$limits"
    jq -r '(.errors // [])[] | "nrql\t" + .' <<< "$nrql"
  } >> "$violations"

  # 静的な違反があれば k6 inspect を動かさない（URL のモジュールは inspect でも取得されて実行される）
  if [ -z "$static" ]; then
    rc=0
    run_k6 inspect --execution-requirements "$SCRIPT" > "$WORK/inspect.json" 2> "$WORK/inspect.err" || rc=$?
    if [ "$rc" -ne 0 ] || ! jq -e 'type == "object"' "$WORK/inspect.json" > /dev/null 2>&1; then
      cat "$WORK/inspect.err"
      printf 'inspect\tk6 inspect が失敗した（終了コード %s）。スクリプトの構文と options を確かめる\n' "$rc" >> "$violations"
    else
      echo "k6 inspect --execution-requirements: $(jq -c '{scenarios, thresholds, maxVUs, totalDuration}' "$WORK/inspect.json")"
      result="$(jqk -c --arg test "$TEST" --arg scenario "$SCENARIO" --argjson limits "$limits" \
        'include "k6-run"; check($test; $scenario; $limits)' "$WORK/inspect.json")"
      jq -r '.violations[] | .code + "\t" + .message' <<< "$result" >> "$violations"
      jq -c '.tst' <<< "$result" > "$WORK/tst.json"
      {
        echo "max-vus=$(jq -r '.maxVUs // ""' <<< "$result")"
        echo "total-seconds=$(jq -r '.totalSeconds // ""' <<< "$result")"
        echo "scenarios=$(jq -c '.tst' <<< "$result")"
      } >> "$GITHUB_OUTPUT"
    fi
  fi
  if [ "$TEST" = load ]; then
    {
      echo "nrql-query=$(jq -r '.query // ""' <<< "$nrql")"
      echo "nrql-count-query=$(jq -r '.countQuery // ""' <<< "$nrql")"
      echo "nrql-condition=$(jq -r '.condition // ""' <<< "$nrql")"
      echo "nrql-resources=$(jq -c '.resources // []' <<< "$nrql")"
    } >> "$GITHUB_OUTPUT"
  fi

  # 違反は出力 violations に入れ、次の step が失敗にする（出力を確実に残すため、この step は失敗にしない）
  local list
  list="$(jq -R -s -c 'split("\n") | map(select(length > 0) | split("\t") | {code: .[0], message: (.[1:] | join(" "))})' "$violations")"
  echo "violations=$list" >> "$GITHUB_OUTPUT"
  if [ "$list" != "[]" ]; then
    jq -r '.[] | "::error::[\(.code)] \(.message)"' <<< "$list"
    echo "検査: 不合格（$(jq length <<< "$list") 件）。試験を実行しない"
  else
    echo "検査: 合格（$TEST、$SCRIPT）"
  fi
}

cmd_run() {
  verify_k6
  cd "$WORK/src"
  local rows fe be summary="$WORK/summary.json" samples="$WORK/samples.json.gz" reduced="$WORK/samples.jsonl"
  local start end rc body result line requests tst
  rows="$(table_json inputs.md 固定する参照先)"
  fe="$(jqk -r -n --argjson rows "$rows" --arg id "$FE_INPUT_ID" \
    'include "k6-run"; first($rows[] | select(.["入力"] // "" | code | startswith($id + " ")) | .["コミット"] // "" | code) // ""')"
  be="$(jqk -r -n --argjson rows "$rows" --arg id "$BE_INPUT_ID" \
    'include "k6-run"; first($rows[] | select(.["入力"] // "" | code | startswith($id + " ")) | .["コミット"] // "" | code) // ""')"
  [[ "$fe" =~ ^[0-9a-f]{40}$ ]] || die "inputs.md の「固定する参照先」の $FE_INPUT_ID の行のコミット（40 桁）が読めない"
  [[ "$be" =~ ^[0-9a-f]{40}$ ]] || die "inputs.md の「固定する参照先」の $BE_INPUT_ID の行のコミット（40 桁）が読めない"
  echo "試験する版（inputs.md）: fe $fe、be $be"

  # ブラウザのシナリオ（k6/browser）だけ、ブラウザの実行ファイルを k6 に渡す。無ければ止めずに、k6 が PATH から探したブラウザで試験する
  local browser=false
  if is_browser_scenario "$WORK/inspect.json"; then
    browser=true
    if [ -x "$CHROME" ]; then
      BROWSER_EXE="$CHROME"
      BROWSER_ENV=("K6_BROWSER_EXECUTABLE_PATH=$CHROME")
      echo "ブラウザのシナリオ: k6 に $CHROME を使わせる"
    else
      echo "::warning::$CHROME が無い。k6 が PATH から探したブラウザで試験する"
    fi
  fi

  start="$(date +%s%3N)"
  rc=0
  run_k6 run --quiet --no-color --summary-export "$summary" --out "json=$samples" "$SCRIPT" || rc=$?
  end="$(date +%s%3N)"
  echo "k6 の終了コード: $rc"

  : > "$reduced"
  if [ -s "$samples" ]; then
    gzip -dc "$samples" | jq -c 'select(.type == "Point" and (.metric == "http_reqs" or .metric == "http_req_duration" or .metric == "http_req_failed" or .metric == "checks") and ((.data.tags.tst // "") != ""))
      | {m: .metric, t: .data.tags.tst, v: .data.value, c: (.data.tags.check // null)}' > "$reduced" \
      || echo "::warning::k6 の計測値（--out json）を読み切れなかった。読めた分だけで数える"
  fi
  tst="$(cat "$WORK/tst.json")"
  if [ -s "$summary" ] && jq -e 'type == "object"' "$summary" > /dev/null 2>&1; then
    body="$(jqk -c -n --slurpfile summary "$summary" --slurpfile samples "$reduced" --argjson tst "$tst" \
      'include "k6-run"; results($summary[0]; $samples; $tst)')"
    if [ "$rc" -eq 0 ] && jq -e '(.scenarios | length) > 0 and all(.scenarios[]; .result == "pass")' <<< "$body" > /dev/null; then
      result=pass
    else
      result=fail
    fi
  else
    echo "::error::k6 の要約（--summary-export）が無い。k6 が試験を始める前に止まった"
    body='{"failedThresholds":[],"scenarios":[]}'
    result=error
  fi
  if [ "$browser" = true ]; then
    browser_counts "$samples"
    [ "$result" = pass ] || probe_browser
  fi
  line="$(jq -c -n --argjson body "$body" --arg result "$result" --argjson exit "$rc" --arg test "$TEST" --arg scenario "$SCENARIO" \
    --arg ref "$SRC_REF" --arg runId "$RUN_ID_IN" --arg fe "$fe" --arg be "$be" --argjson start "$start" --argjson end "$end" --arg k6 "$K6_VERSION" \
    '{part: "k6-run", test: $test, scenario: (if $scenario == "" then null else $scenario end), result: $result, exitCode: $exit,
      ref: $ref, runId: $runId, fe: $fe, be: $be, startMs: $start, endMs: $end, k6Version: $k6} + $body')"
  echo "ccsdd-result $line"
  if [ "$TEST" = load ]; then
    requests="$(jq -r --arg id "$SCENARIO" '[.scenarios[] | select(.tst == $id) | .requests] | add // 0' <<< "$line")"
  else
    requests="$(jq -r '[.scenarios[].requests] | add // 0' <<< "$line")"
  fi
  {
    echo "result=$result"
    echo "result-line=$line"
    echo "exit-code=$rc"
    echo "start-ms=$start"
    echo "end-ms=$end"
    echo "requests=$requests"
    echo "fe-commit=$fe"
    echo "be-commit=$be"
  } >> "$GITHUB_OUTPUT"
}

case "${1:-}" in
  source) cmd_source ;;
  check) cmd_check ;;
  run) cmd_run ;;
  *) die "使い方: k6-run.sh source|check|run" ;;
esac
