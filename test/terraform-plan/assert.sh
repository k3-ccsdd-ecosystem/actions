#!/usr/bin/env bash
# terraform-plan の自己試験（ネットワークに出ない）
#   rows:    plan の JSON の見本（json/。ok/envs/ の見本を Terraform 1.14.7 で plan し、terraform show -json の出力から
#            format_version・terraform_version・resource_changes・output_changes を残したもの。replace.json だけは、
#            JSON の形の文書（https://developer.hashicorp.com/terraform/internals/json-format）の replace_paths と action_reason で書いたもの）から、
#            変更の行、Summary の表の行、件数の行を取り出す
#   lines:   -json の UI の行の見本（json-ui/。machine-readable UI の文書の形で書き、ID・detail・snippet・出力の値・要約の中に目印の値を入れたもの）から、
#            ログに出す行を作り、目印の値が無いことを確かめる。jq だけを使う
#   log:     terraform-log.sh で Terraform（runner の PATH の terraform）を log/envs/ の見本に動かし、ログに出す行に目印の値が無いことと、終了コードを確かめる。
#            ci.yml の job self-test-terraform-plan で、部品が Terraform を入れた後に動かす
#   outputs: ci.yml の job self-test-terraform-plan が ok/ に対して部品を動かした結果の出力（環境変数）を確かめる
# 使い方: リポジトリのルートで bash test/terraform-plan/assert.sh rows|lines|log|outputs
set -euo pipefail

dir=test/terraform-plan
errors=0

# 目印の値（見本に入れた値）。失敗の文には、値でなく名前を出す
markers=(
  "状態の ID|ccsdd-marker-id"
  "式と出力の値|ccsdd-marker-value"
  "診断の detail|ccsdd-marker-detail"
  "要約の中の 12 桁の数字|123456789012"
  "要約の中の Base64 の並び|MTIzNDU2Nzg5MDEyfE5SMXxBUFB8QlJPV1NFUnwx"
  "要約の中の Base64 の並び|Q0NTREQtTUFSS0VSLWJhc2U2NA"
)

# 失敗の文に出す前に、目印の値を名前に置き換える
redact() {
  local text="$1" entry
  for entry in "${markers[@]}"; do
    text="${text//"${entry#*|}"/<目印: ${entry%%|*}>}"
  done
  printf '%s' "$text"
}

check() { # $1 名前、$2 期待する値、$3 実際の値
  if [ "$3" != "$2" ]; then
    echo "::error::$1: 「$(redact "$3")」（期待: 「$(redact "$2")」）"
    errors=$((errors + 1))
  else
    echo "$1: 「$(redact "$3")」"
  fi
}

has_line() { # $1 名前、$2 ログに出す行（複数行）、$3 含むはずの行
  if grep -qxF -- "$3" <<< "$2"; then
    echo "$1: 「$3」がある"
  else
    echo "::error::$1: 「$3」が無い。ログに出す行: 「$(redact "$2")」"
    errors=$((errors + 1))
  fi
}

no_markers() { # $1 名前、$2 ログに出す行（複数行）
  local entry found=()
  for entry in "${markers[@]}"; do
    if grep -qF -- "${entry#*|}" <<< "$2"; then found+=("${entry%%|*}"); fi
  done
  if [ "${#found[@]}" -gt 0 ]; then
    echo "::error::$1: ログに出す行に目印の値が出た（${found[*]}）"
    errors=$((errors + 1))
  else
    echo "$1: ログに出す行に目印の値は無い"
  fi
}

raw_has() { # $1 名前、$2 Terraform の出力のファイル、$3 目印の名前、$4 目印の値。見本が目印を出していなければ、試験が働いていない
  if grep -qF -- "$4" "$2"; then
    echo "$1: Terraform の出力に目印の値（$3）がある"
  else
    echo "::error::$1: Terraform の出力に目印の値（$3）が無い。見本が目印を出す形かを確かめる"
    errors=$((errors + 1))
  fi
}

rows() { # $1 関数、$2 見本。CR を除くのは、手元の Windows の jq が CRLF で出すため
  jq -r -L terraform-plan "include \"terraform-plan\"; $1" "$dir/json/$2.json" | tr -d '\r'
}

lines() { # $1 関数、$2 見本のファイル
  jq -R -r -L terraform-plan "include \"terraform-plan\"; $1" "$dir/json-ui/$2" | tr -d '\r'
}

tab=$'\t'
case "${1:-}" in
  rows)
    # リソースの変更: 追加・削除・置き換え・変更を出し、no-op（keep）と read（apply に回る data の読み取り）を除く
    check "リソースの変更あり: リソース" "追加${tab}terraform_data.added
削除${tab}terraform_data.gone
置き換え${tab}terraform_data.replaced
変更${tab}terraform_data.updated" "$(rows resource_rows resources)"
    check "リソースの変更あり: Summary の表の行（置き換えの行に理由の属性の名前）" "| 追加 | \`terraform_data.added\` |  |
| 削除 | \`terraform_data.gone\` |  |
| 置き換え | \`terraform_data.replaced\` | \`triggers_replace\`（replace_because_cannot_update） |
| 変更 | \`terraform_data.updated\` |  |" "$(rows resource_table_rows resources)"
    check "リソースの変更あり: 件数" "追加 2、変更 1、削除 2、置き換え 1（置き換えは追加と削除にも数える）" "$(rows count_line resources)"
    check "リソースの変更あり: 出力（no-op だけ）" "" "$(rows output_rows resources)"
    check "出力だけの変更: リソース（no-op だけ）" "" "$(rows resource_rows outputs)"
    check "出力だけの変更: 出力" "追加${tab}added
削除${tab}removed
変更${tab}url" "$(rows output_rows outputs)"
    check "変更なし: リソース" "" "$(rows resource_rows nochange)"
    check "変更なし: 出力" "" "$(rows output_rows nochange)"
    check "変更なし: 件数" "追加 0、変更 0、削除 0、置き換え 0（置き換えは追加と削除にも数える）" "$(rows count_line nochange)"
    check "resource_changes と output_changes が無い plan" "" "$(jq -r -L terraform-plan 'include "terraform-plan"; resource_rows, output_rows' <<< '{"format_version":"1.2"}')"
    # 置き換えの理由: 入れ子のパスは . でつなぎ、複数のパスは「、」で並べる。パスの無い置き換えは action_reason だけ。値は出さない
    replace="$(rows resource_table_rows replace)"
    check "置き換えの理由: Summary の表の行" "| 置き換え | \`module.be.aws_instance.be\` | \`user_data\`（replace_because_cannot_update） |
| 置き換え | \`module.be.aws_ebs_volume.data\` | \`availability_zone\`、\`ebs_block_device.0.device_name\`（replace_because_cannot_update） |
| 置き換え | \`module.be.aws_volume_attachment.data\` | replace_because_tainted |
| 置き換え | \`terraform_data.requested\` | replace_by_request |
| 置き換え | \`terraform_data.no_reason\` |  |
| 削除 | \`terraform_data.gone\` |  |" "$replace"
    no_markers "置き換えの理由: Summary の表の行" "$replace"
    check "置き換えの理由: 件数" "追加 5、変更 0、削除 6、置き換え 5（置き換えは追加と削除にも数える）" "$(rows count_line replace)"
    ;;
  lines)
    for entry in "${markers[@]}"; do
      raw_has "見本の -json の行" "$dir/json-ui/plan.jsonl" "${entry%%|*}" "${entry#*|}"
    done
    raw_has "見本の apply の -json の行" "$dir/json-ui/apply.jsonl" "状態の ID" "ccsdd-marker-id"
    raw_has "見本の apply の -json の行" "$dir/json-ui/apply.jsonl" "式と出力の値" "ccsdd-marker-value"
    raw_has "見本の init の出力" "$dir/json-ui/init-error.txt" "要約の中の 12 桁の数字" "123456789012"
    # plan: refresh・planned_change・change_summary・outputs・log の行と JSON でない行は出さない。診断は重さ・要約（伏せたもの）・アドレス・場所だけ
    plan="$(lines log_line plan.jsonl)"
    check "plan の -json の行" "警告: Argument is deprecated（アドレス module.be.aws_instance.be、場所 modules/be/main.tf:12）
エラー: reading account *** entity *** failed（アドレス module.monitoring.newrelic_browser_application.fe、場所 observability/monitoring/main.tf:3）
エラー: : :warning::injected next ## [group]line ***" "$plan"
    no_markers "plan の -json の行" "$plan"
    # apply: 進み具合はアドレスと操作だけ（id_value と @message を出さない。apply_progress は出さない）
    apply="$(lines log_line apply.jsonl)"
    check "apply の -json の行" "terraform_data.kept: 変更を始めた
terraform_data.kept: 変更を終えた
module.monitoring.newrelic_browser_application.fe: 追加を始めた
module.monitoring.newrelic_browser_application.fe: 追加を終えた
module.be.aws_ebs_volume.data: 削除を始めた
module.be.aws_ebs_volume.data: 削除に失敗した
エラー: Unsupported attribute（場所 observability/monitoring/outputs.tf:7）" "$apply"
    no_markers "apply の -json の行" "$apply"
    # init の失敗: Error: の行だけ（数字と長い英数字の並びを伏せる）
    init="$(lines error_line init-error.txt)"
    check "init の Error: の行" "エラー: Failed to get existing workspaces: S3 bucket in account *** does not exist.
エラー: Failed to query available provider packages ***" "$init"
    no_markers "init の Error: の行" "$init"
    # 伏せ方: 20 字以上でも、数字か大文字の片方しか無い並びは残す。6 桁より短い数字の並びは残す。200 字で切る
    check "伏せ方: 残す並び" "abcdefghijklmnopqrstuvwxyz ABCDEFGHIJKLMNOPQRSTUVWXYZ 12345 *** ***" \
      "$(jq -r -L terraform-plan 'include "terraform-plan"; mask' <<< '"abcdefghijklmnopqrstuvwxyz ABCDEFGHIJKLMNOPQRSTUVWXYZ 12345 123456 abcdefghij1234ABCDEFGHIJ"' | tr -d '\r')"
    check "伏せ方: 200 字で切る" "200" "$(jq -r -L terraform-plan 'include "terraform-plan"; "x" * 300 | mask | length' <<< 'null' | tr -d '\r')"
    ;;
  log)
    # Terraform を動かす。見本の写しで動かし、見本の state を変えない
    work="${RUNNER_TEMP:?RUNNER_TEMP が無い（runner で動かす）}/terraform-plan-log"
    mkdir -p "$work"
    cp -R "$dir/log/." "$work/"
    for e in updated failed; do
      rc=0
      bash terraform-plan/terraform-log.sh init "$work/$e-init.out" -chdir="$work/envs/$e" init -input=false -no-color > "$work/$e-init.log" || rc=$?
      check "plan（$e）: init の終了コード" 0 "$rc"
      rc=0
      bash terraform-plan/terraform-log.sh json "$work/$e-plan.out" -chdir="$work/envs/$e" plan -json -input=false -lock-timeout=5m -out="$work/$e.tfplan" > "$work/$e-plan.log" || rc=$?
      log="$(cat "$work/$e-init.log" "$work/$e-plan.log")"
      no_markers "plan（$e）" "$log"
      raw_has "plan（$e）" "$work/$e-plan.out" "状態の ID" "ccsdd-marker-id"
      if [ "$e" = updated ]; then
        check "plan（updated）: 終了コード" 0 "$rc"
        check "plan（updated）: ログに出す行（診断が無い）" "" "$log"
      else
        check "plan（failed）: 終了コード" 1 "$rc"
        raw_has "plan（failed）" "$work/$e-plan.out" "式と出力の値" "ccsdd-marker-value"
        has_line "plan（failed）" "$log" "terraform が失敗した（終了コード 1）。出力はログに出さない"
        if grep -qE '^エラー: Unsupported attribute（場所 main\.tf:[0-9]+）$' <<< "$log"; then
          echo "plan（failed）: 診断の要約と場所の行がある"
        else
          echo "::error::plan（failed）: 「エラー: Unsupported attribute（場所 main.tf:<行>）」が無い。ログに出す行: 「$(redact "$log")」"
          errors=$((errors + 1))
        fi
      fi
    done
    ;;
  outputs)
    check "全環境: changed" true "$ALL_CHANGED"
    check "全環境: changed-environments" '["outputs","resources"]' "$ALL_ENVS"
    check "出力だけの変更と変更なし: changed（リソースだけを見る）" false "$OUTPUTS_CHANGED"
    check "出力だけの変更と変更なし: changed-environments" '["outputs"]' "$OUTPUTS_ENVS"
    check "変更なし: changed" false "$NOCHANGE_CHANGED"
    check "変更なし: changed-environments" '[]' "$NOCHANGE_ENVS"
    check "環境が無い: changed（plan しない）" "" "$NOENV_CHANGED"
    check "環境が無い: changed-environments" '[]' "$NOENV_ENVS"
    ;;
  *)
    echo "使い方: bash test/terraform-plan/assert.sh rows|lines|log|outputs"
    exit 2
    ;;
esac

[ "$errors" -eq 0 ] || { echo "不一致: $errors 件"; exit 1; }
echo "terraform-plan の $1: 期待どおり"
