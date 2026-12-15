#!/usr/bin/env bash
# trivy-scan の処理（action.yml から呼ぶ）。サブコマンド:
#   setup  入力を確かめ、Trivy のバイナリ（GitHub のリリースの tar.gz）を取得し、SHA-256 を trivy-sha256 と比べてから展開する
#   scan   IaC の設定と、入力記録の fe と be の固定先の lock ファイルを Trivy で検査し、結果の行（ccsdd-result）を出す。
#          失敗にするかは出力 failed で次の step が決める（出力を確実に残すため、この step は指摘では失敗しない）
# 環境変数（action.yml が渡す）: ACTION_DIR、ROOT、INPUTS_RECORD、FE_INPUT_ID、BE_INPUT_ID、LOCK_FILE、GIT_BASE_URL、IGNORE_FILE、
#   SEVERITY、FAIL_ON_FINDINGS、INCLUDE_DEV_DEPS、TRIVY_VERSION_IN、TRIVY_SHA256、WORK、TRIVY_BIN
set -euo pipefail

die() {
  echo "::error::$*"
  exit 1
}

jqk() {
  jq -L "$ACTION_DIR" "$@"
}

# root からの相対パスか（空は呼び出し側で扱う）
relative_path() {
  [[ "$1" =~ ^[A-Za-z0-9_.][A-Za-z0-9_./-]*$ ]] && [[ "$1" != *..* ]]
}

# 文書 $1 の、見出し $2（番号の接頭辞は無視）の後の最初の表を、行ごとのオブジェクト（列の名前がキー）の JSON の配列にする。
# k6-run.sh の table_json と同じ（部品は互いのファイルを読まない）。セルの \| は | に戻す。表が無ければ []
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

# Trivy を、認証情報を含みうる環境変数を渡さずに動かす（GITHUB_TOKEN などを読ませない）
run_trivy() {
  env -i "PATH=$PATH" "HOME=$HOME" "TMPDIR=${RUNNER_TEMP:-/tmp}" "$TRIVY_BIN" "$@"
}

cmd_setup() {
  if [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ]; then
    die "Linux の x86_64 の runner（ubuntu-latest）で呼ぶ（trivy-sha256 は Linux-64bit の tar.gz の値）"
  fi
  [[ "$TRIVY_VERSION_IN" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "trivy-version は v を付けない版にする（例 0.77.0）: $TRIVY_VERSION_IN"
  case "$TRIVY_VERSION_IN" in
    0.69.4 | 0.69.5 | 0.69.6) die "trivy-version $TRIVY_VERSION_IN は 2026-03 の供給網の事故（GHSA-69fq-xp46-6x23）で悪意のあるものが公開された版。使わない" ;;
  esac
  [[ "$TRIVY_SHA256" =~ ^[0-9a-f]{64}$ ]] || die "trivy-sha256 は 64 桁の 16 進数（小文字）にする"
  [[ "$SEVERITY" =~ ^(UNKNOWN|LOW|MEDIUM|HIGH|CRITICAL)(,(UNKNOWN|LOW|MEDIUM|HIGH|CRITICAL))*$ ]] \
    || die "severity は UNKNOWN・LOW・MEDIUM・HIGH・CRITICAL のカンマ区切りにする: $SEVERITY"
  [[ "$FAIL_ON_FINDINGS" =~ ^(auto|true|false)$ ]] || die "fail-on-findings は auto・true・false のどれかにする: $FAIL_ON_FINDINGS"
  [[ "$INCLUDE_DEV_DEPS" =~ ^(true|false)$ ]] || die "include-dev-deps は true か false にする: $INCLUDE_DEV_DEPS"
  [[ "$FE_INPUT_ID" =~ ^[0-9]+-[0-9]+$ ]] && [[ "$BE_INPUT_ID" =~ ^[0-9]+-[0-9]+$ ]] || die "fe-input-id と be-input-id は小項目 ID にする（例 6-3）"
  relative_path "$LOCK_FILE" || die "lock-file は fe と be のリポジトリのルートからの相対パスにする: $LOCK_FILE"
  if [ -n "$INPUTS_RECORD" ] && ! relative_path "$INPUTS_RECORD"; then die "inputs-record は root からの相対パスにする: $INPUTS_RECORD"; fi
  if [ -n "$IGNORE_FILE" ] && ! relative_path "$IGNORE_FILE"; then die "ignore-file は root からの相対パスにする: $IGNORE_FILE"; fi
  if [[ ! "$GIT_BASE_URL" =~ ^(https://[A-Za-z0-9.-]+(:[0-9]{1,5})?|file:///[A-Za-z0-9._/-]+)$ ]]; then
    die "git-base-url は https://<ホスト> か file:///<パス> にする（末尾の / を付けない）: $GIT_BASE_URL"
  fi
  [ -d "$ROOT" ] || die "root（$ROOT）が無い"

  local work name url actual download
  work="$(mktemp -d -p "${RUNNER_TEMP:-/tmp}" trivy-scan.XXXXXX)"
  name="trivy_${TRIVY_VERSION_IN}_Linux-64bit.tar.gz"
  url="https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION_IN}/${name}"
  # 同じ job で 2 回目からは、前に取得した tar.gz を使う（使う前に毎回 SHA-256 を確かめる）
  download="${RUNNER_TEMP:-/tmp}/trivy-scan-download/$name"
  mkdir -p "${download%/*}"
  if [ ! -f "$download" ] || [ "$(sha256sum "$download" | cut -d ' ' -f 1)" != "$TRIVY_SHA256" ]; then
    curl -sSfL --retry 3 --retry-all-errors --retry-delay 5 -o "$download" "$url" || die "Trivy のバイナリを取得できない: $url"
  fi
  cp "$download" "$work/$name"
  actual="$(sha256sum "$work/$name" | cut -d ' ' -f 1)"
  if [ "$actual" != "$TRIVY_SHA256" ]; then
    die "$name の SHA-256（$actual）が trivy-sha256 と違う。trivy-version を変えたときは、リリースの trivy_<版>_checksums.txt の $name の値を trivy-sha256 に渡す"
  fi
  echo "$name の SHA-256 が trivy-sha256 と一致した"
  mkdir -p "$work/bin"
  tar -xzf "$work/$name" -C "$work/bin" trivy || die "$name から trivy を取り出せない"
  "$work/bin/trivy" --version | grep -qx "Version: $TRIVY_VERSION_IN" || die "取り出した trivy の版が $TRIVY_VERSION_IN でない"
  {
    echo "work=$work"
    echo "bin=$work/bin/trivy"
  } >> "$GITHUB_OUTPUT"
}

# 入力記録の「固定する参照先」の行 $2（入力の小項目 ID）のリポジトリとコミットを読み、lock ファイルを $WORK/target/$1/ に取り出す
fetch_lock() {
  local name="$1" id="$2" rows="$3" repo commit git_dir attempt ok=false
  repo="$(jqk -r -n --argjson rows "$rows" --arg id "$id" \
    'include "trivy-scan"; first($rows[] | select(.["入力"] // "" | code | startswith($id + " ")) | .["リポジトリ"] // "" | code) // ""')"
  commit="$(jqk -r -n --argjson rows "$rows" --arg id "$id" \
    'include "trivy-scan"; first($rows[] | select(.["入力"] // "" | code | startswith($id + " ")) | .["コミット"] // "" | code) // ""')"
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "$INPUTS_RECORD の「固定する参照先」の $id の行のリポジトリ（<owner>/<repo>）が読めない"
  [[ "$commit" =~ ^[0-9a-f]{40}$ ]] || die "$INPUTS_RECORD の「固定する参照先」の $id の行のコミット（40 桁）が読めない"

  # 公開のリポジトリを認証情報なしで取り出す（git の設定の credential.helper と http.extraheader を読まない）。依存は入れない
  git_dir="$WORK/git-$name"
  git init -q --bare "$git_dir"
  for attempt in 1 2 3; do
    if GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 \
      git -C "$git_dir" -c credential.helper= fetch --quiet --no-tags --depth=1 "$GIT_BASE_URL/$repo.git" "$commit"; then
      ok=true
      break
    fi
    if [ "$attempt" -lt 3 ]; then sleep $((attempt * 10)); fi
  done
  [ "$ok" = true ] || die "$repo の $commit を取り出せない（公開のリポジトリか、コミットがあるかを確かめる）"
  git -C "$git_dir" cat-file -e "$commit:$LOCK_FILE" 2> /dev/null || die "$repo の $commit に $LOCK_FILE が無い"
  mkdir -p "$WORK/target/$name"
  git -C "$git_dir" show "$commit:$LOCK_FILE" > "$WORK/target/$name/package-lock.json"
  echo "$name: $repo $commit の $LOCK_FILE（入力 $id）"
  jq -c -n --arg target "$name" --arg repository "$repo" --arg commit "$commit" --arg id "$id" \
    '{target: $target, input: $id, repository: $repository, commit: $commit, prefixes: [$target]}' >> "$WORK/groups.jsonl"
}

cmd_scan() {
  cd "$ROOT"
  local root_abs today enforce enforce_by target cache scanners d rows attempt rc ok
  root_abs="$PWD"
  today="$(date -u +%F)"
  target="$WORK/target"
  cache="${RUNNER_TEMP:-/tmp}/trivy-scan-cache"
  mkdir -p "$target" "$cache"
  : > "$WORK/groups.jsonl"
  : > "$WORK/skipped.jsonl"

  # 失敗のモード: auto は判定記録 gates/gate-11.md が木にあれば失敗にする
  case "$FAIL_ON_FINDINGS" in
    true) enforce=true enforce_by=input ;;
    false) enforce=false enforce_by=input ;;
    *)
      if [ -f gates/gate-11.md ]; then enforce=true enforce_by=gate-11; else enforce=false enforce_by=none; fi
      ;;
  esac
  echo "失敗のモード: $([ "$enforce" = true ] && echo "除外に無い指摘で失敗にする" || echo "指摘を出すだけ")（fail-on-findings: $FAIL_ON_FINDINGS）"

  # IaC: 4 つのディレクトリのうち *.tf を持つものを、相対の位置（envs/<環境>/ から ../../modules/ など）を保って写す
  local iac=()
  for d in envs modules observability controls; do
    if [ -d "$d" ] && [ -n "$(find "$d" -name '*.tf' -print -quit)" ]; then
      iac+=("$d")
      cp -R "$d" "$target/"
    fi
  done
  if [ "${#iac[@]}" -gt 0 ]; then
    printf '%s\n' "${iac[@]}" | jq -R . | jq -s -c '{target: "iac", dirs: ., prefixes: .}' >> "$WORK/groups.jsonl"
    echo "IaC: ${iac[*]}"
  else
    jq -c -n '{target: "iac", reason: "envs/・modules/・observability/・controls/ に *.tf が無い"}' >> "$WORK/skipped.jsonl"
    echo "IaC: envs/・modules/・observability/・controls/ に *.tf が無いため検査しない"
  fi

  # lock ファイル: 入力記録（7-2）の fe と be の固定先。入力記録が無ければ（雛形そのもの）検査しない
  if [ -n "$INPUTS_RECORD" ] && [ -f "$INPUTS_RECORD" ]; then
    rows="$(table_json "$INPUTS_RECORD" 固定する参照先)"
    fetch_lock fe "$FE_INPUT_ID" "$rows"
    fetch_lock be "$BE_INPUT_ID" "$rows"
  else
    jq -c -n --arg r "${INPUTS_RECORD:-（inputs-record が空）}" '{target: "lock", reason: ("入力記録 " + $r + " が無い")}' >> "$WORK/skipped.jsonl"
    echo "lock ファイル: 入力記録 ${INPUTS_RECORD:-（inputs-record が空）} が無いため検査しない"
  fi

  # 除外: .trivyignore.yaml を yq で JSON にして、期限切れと形の違う指摘を確かめる（除外そのものは Trivy が --ignorefile で行う）
  local ignore_args=(--ignorefile "") ignores='{}'
  if [ -n "$IGNORE_FILE" ] && [ -f "$IGNORE_FILE" ]; then
    command -v yq > /dev/null || die "yq（mikefarah/yq）が無い。ubuntu-latest の runner で呼ぶ"
    ignores="$(yq -o=json '.' "$IGNORE_FILE" | jq -c '. // {}')" || die "$IGNORE_FILE を YAML として読めない"
    ignore_args=(--ignorefile "$root_abs/$IGNORE_FILE")
    echo "除外: $IGNORE_FILE"
  fi
  local ignore_check
  ignore_check="$(jqk -c --arg today "$today" 'include "trivy-scan"; ignore_check($today)' <<< "$ignores")"

  scanners=()
  if [ "${#iac[@]}" -gt 0 ]; then scanners+=(misconfig); fi
  if [ -d "$target/fe" ]; then scanners+=(vuln); fi
  local report="$WORK/trivy.json"
  if [ "${#scanners[@]}" -eq 0 ]; then
    echo '{"Results":[]}' > "$report"
    echo "検査する対象が無いため Trivy を動かさない"
  else
    local args=(fs --format json --output "$report" --exit-code 0 --severity "$SEVERITY"
      --scanners "$(IFS=,; echo "${scanners[*]}")" --misconfig-scanners terraform
      --cache-dir "$cache" --no-progress --show-suppressed --skip-version-check --disable-telemetry "${ignore_args[@]}")
    if [ "$INCLUDE_DEV_DEPS" = true ]; then args+=(--include-dev-deps); fi
    # 脆弱性の DB と検査の規則の束の取得の失敗（レート制限など）に備えて 3 回まで試す
    ok=false
    for attempt in 1 2 3; do
      rc=0
      run_trivy "${args[@]}" "$target" || rc=$?
      if [ "$rc" -eq 0 ] && jq -e 'type == "object"' "$report" > /dev/null 2>&1; then
        ok=true
        break
      fi
      echo "::warning::Trivy が失敗した（終了コード $rc、$attempt 回目）"
      if [ "$attempt" -lt 3 ]; then sleep $((attempt * 20)); fi
    done
    [ "$ok" = true ] || die "Trivy の検査が 3 回とも失敗した（上のログを見る）"
    echo "Trivy の JSON の形: $(jq -c '{SchemaVersion, ArtifactType, Results: [(.Results // [])[] | {Target, Class, Type, keys: keys}],
      misconfiguration: ([(.Results // [])[] | (.Misconfigurations // [])[] | keys] | first),
      vulnerability: ([(.Results // [])[] | (.Vulnerabilities // [])[] | keys] | first),
      suppressed: ([(.Results // [])[] | (.ExperimentalModifiedFindings // [])[] | del(.Finding) + {findingKeys: (.Finding | keys? // null)}] | first)}' "$report")"
  fi

  local groups skipped line
  groups="$(jq -s -c . "$WORK/groups.jsonl")"
  skipped="$(jq -s -c . "$WORK/skipped.jsonl")"
  line="$(jqk -c --argjson groups "$groups" --argjson skipped "$skipped" --argjson ignore "$ignore_check" \
    --argjson enforce "$enforce" --arg enforceBy "$enforce_by" --arg version "$TRIVY_VERSION_IN" --arg severity "$SEVERITY" \
    --argjson dev "$INCLUDE_DEV_DEPS" \
    'include "trivy-scan"; result($groups; $skipped; $ignore; $enforce; $enforceBy; $version; $severity; $dev)' "$report")"
  echo "ccsdd-result $line"

  jq -r '.targets[] | .target as $t | .findings[] | "::warning::[\($t)] \(.severity) \(.id) \(.location) \(.title)"' <<< "$line"
  jq -r '.expiredIgnores[] | "::warning::期限切れの除外: \(.id)（expired_at \(.expiredAt)）"' <<< "$line"
  jq -r '.invalidIgnores[] | "::warning::形の違う除外: \(.id // "id なし")（\(.reason)）"' <<< "$line"
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    jq -r '"## trivy-scan: \(.result)\n\n除外に無い指摘 \(.total) 件、除外した指摘 \(.ignored) 件、期限切れの除外 \(.expiredIgnores | length) 件、形の違う除外 \(.invalidIgnores | length) 件\n",
      (if .total > 0 then "| 対象 | 重大度 | ID | 場所 | 題 |\n|---|---|---|---|---|" else empty end),
      (.targets[] | .target as $t | .findings[] | "| \($t) | \(.severity) | \(.id) | \(.location | gsub("\\|"; "\\|")) | \(.title | gsub("\\|"; "\\|")) |")' \
      <<< "$line" >> "$GITHUB_STEP_SUMMARY"
  fi
  {
    echo "result=$(jq -r .result <<< "$line")"
    echo "failed=$(jq -r .failed <<< "$line")"
    echo "total=$(jq -r .total <<< "$line")"
    echo "result-line=$line"
  } >> "$GITHUB_OUTPUT"
}

case "${1:-}" in
  setup) cmd_setup ;;
  scan) cmd_scan ;;
  *) die "使い方: trivy-scan.sh setup|scan" ;;
esac
