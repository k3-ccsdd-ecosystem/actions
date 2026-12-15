#!/usr/bin/env bash
# trivy-scan の自己試験の判定（.github/workflows/ci.yml の self-test-trivy-scan から呼ぶ）
# 環境変数: 見本ごとの結果の行（出力 result-line）と step の結末（outcome）。
#   REPORT・ENFORCE・OVERRIDE・IGNORED・EXPIRED・CLEAN・DEV・NO_INPUTS・INVALID と、それぞれの <名前>_OUTCOME
set -euo pipefail

failures=0

expect() {
  local name="$1" line="$2" filter="$3"
  if jq -e "$filter" <<< "$line" > /dev/null 2>&1; then
    echo "$name: $filter"
  else
    echo "::error::$name: 期待と違う: $filter"
    failures=$((failures + 1))
  fi
}

outcome() {
  local name="$1" actual="$2" want="$3"
  if [ "$actual" = "$want" ]; then
    echo "$name: step の結末が $want"
  else
    echo "::error::$name: step の結末が $want でない（$actual）"
    failures=$((failures + 1))
  fi
}

# 対象 $t の指摘の ID の一覧
ids='def ids($t): [.targets[] | select(.target == $t) | .findings[].id];'

for name in REPORT ENFORCE OVERRIDE IGNORED EXPIRED CLEAN DEV NO_INPUTS INVALID; do
  line="${!name}"
  echo "::group::$name の結果の行"
  echo "$line" | jq . 2> /dev/null || echo "$line"
  echo "::endgroup::"
  expect "$name" "$line" '.part == "trivy-scan" and .trivyVersion == "0.77.0" and .severity == ["HIGH", "CRITICAL"]'
  expect "$name" "$line" 'all(.targets[].findings[]; (.severity == "HIGH" or .severity == "CRITICAL") and (.id | length) > 0 and (.location | length) > 0)'
  expect "$name" "$line" '.total == ([.targets[].findings | length] | add // 0)'
done

# 指摘の出る見本（判定記録なし）: 結果を出すだけで成功する
outcome REPORT "$REPORT_OUTCOME" success
expect REPORT "$REPORT" '.result == "findings" and .failed == false and .enforce == false and .enforceBy == null and .skipped == []'
expect REPORT "$REPORT" '[.targets[].target] == ["iac", "fe", "be"] and (.targets[0].dirs == ["envs", "modules", "controls"])'
expect REPORT "$REPORT" "$ids"' ids("iac") | any(test("AWS-0107$"))'
expect REPORT "$REPORT" '[.targets[] | select(.target == "iac") | .findings[] | select(.id | test("AWS-0107$")) | .location] | any(startswith("modules/network/"))'
expect REPORT "$REPORT" '[.targets[] | select(.target == "iac") | .findings[] | select(.id | test("AWS-0095$")) | .location] | any(startswith("controls/alerts/"))'
expect REPORT "$REPORT" "$ids"' ids("fe") | any(.[]; . == "CVE-2021-23337") and (any(.[]; . == "CVE-2021-44906") | not)'
expect REPORT "$REPORT" "$ids"' ids("be") | any(.[]; . == "CVE-2021-44906")'
expect REPORT "$REPORT" '.targets[] | select(.target == "fe") | .repository == "example/vuln-fe" and .input == "6-3" and (.commit | test("^[0-9a-f]{40}$"))'
expect REPORT "$REPORT" '.targets[] | select(.target == "be") | .repository == "example/vuln-be" and .input == "5-7"'
expect REPORT "$REPORT" '[.targets[] | select(.target == "fe") | .findings[] | select(.id == "CVE-2021-23337")][0] | .location == "lodash@4.17.20" and .fixed != null and (.title | length) > 0'

# 判定記録がある見本: 除外に無い指摘で失敗する
outcome ENFORCE "$ENFORCE_OUTCOME" failure
expect ENFORCE "$ENFORCE" '.result == "fail" and .failed == true and .enforce == true and .enforceBy == "gate-11" and .total > 0'

# 判定記録があっても fail-on-findings: false なら失敗にしない
outcome OVERRIDE "$OVERRIDE_OUTCOME" success
expect OVERRIDE "$OVERRIDE" '.result == "findings" and .failed == false and .enforce == false and .enforceBy == "input"'

# 除外で指摘が消える見本（設定の検査と脆弱性の検査の両方）
outcome IGNORED "$IGNORED_OUTCOME" success
expect IGNORED "$IGNORED" '.result == "pass" and .failed == false and .enforce == true and .total == 0 and .ignored >= 4 and .expiredIgnores == [] and .invalidIgnores == []'

# 期限の切れた除外: その指摘は除外されず、期限切れとして出て、失敗する
outcome EXPIRED "$EXPIRED_OUTCOME" failure
expect EXPIRED "$EXPIRED" '.result == "fail" and .failed == true and .expiredIgnores == [{"id": "CVE-2021-44906", "statement": "THR-4 受容（自己試験の見本）", "expiredAt": "2020-01-01"}]'
expect EXPIRED "$EXPIRED" "$ids"' (ids("be") | any(.[]; . == "CVE-2021-44906")) and ids("iac") == [] and ids("fe") == []'

# 指摘の無い見本（判定記録あり）
outcome CLEAN "$CLEAN_OUTCOME" success
expect CLEAN "$CLEAN" '.result == "pass" and .failed == false and .enforce == true and .total == 0 and [.targets[].target] == ["iac", "fe", "be"]'

# 開発の依存を含める
outcome DEV "$DEV_OUTCOME" success
expect DEV "$DEV" "$ids"' .includeDevDeps == true and (ids("fe") | any(.[]; . == "CVE-2021-44906"))'

# 入力記録が無い（雛形そのもの）: lock ファイルを検査しない旨を出す
outcome NO_INPUTS "$NO_INPUTS_OUTCOME" success
expect NO_INPUTS "$NO_INPUTS" '.result == "pass" and [.targets[].target] == ["iac"] and .skipped == [{"target": "lock", "reason": "入力記録 docs/07-nfr/inputs.md が無い"}]'

# 形の違う除外（判定記録なし）: 結果に出すだけ
outcome INVALID "$INVALID_OUTCOME" success
expect INVALID "$INVALID" '.result == "findings" and .total == 0 and ([.invalidIgnores[].id] == ["CVE-2021-23337", "CVE-2021-44906"])'

if [ "$failures" -gt 0 ]; then
  echo "::error::trivy-scan の自己試験: 期待と違うものが $failures 件"
  exit 1
fi
echo "trivy-scan の自己試験: 期待どおり"
