#!/usr/bin/env bash
# terraform-plan の自己試験（ネットワークに出ない）
#   rows:    plan の JSON の見本（json/。ok/envs/ の見本を Terraform 1.14.7 で plan し、terraform show -json の出力から
#            format_version・terraform_version・resource_changes・output_changes を残したもの）から、変更の行を取り出す
#   outputs: ci.yml の job self-test-terraform-plan が ok/ に対して部品を動かした結果の出力（環境変数）を確かめる
# 使い方: リポジトリのルートで bash test/terraform-plan/assert.sh rows|outputs
set -euo pipefail

dir=test/terraform-plan
errors=0

check() { # $1 名前、$2 期待する値、$3 実際の値
  if [ "$3" != "$2" ]; then
    echo "::error::$1: 「$3」（期待: 「$2」）"
    errors=$((errors + 1))
  else
    echo "$1: 「$3」"
  fi
}

rows() { # $1 関数、$2 見本。CR を除くのは、手元の Windows の jq が CRLF で出すため
  jq -r -L terraform-plan "include \"terraform-plan\"; $1" "$dir/json/$2.json" | tr -d '\r'
}

tab=$'\t'
case "${1:-}" in
  rows)
    # リソースの変更: 追加・削除・置き換え・変更を出し、no-op（keep）と read（apply に回る data の読み取り）を除く
    check "リソースの変更あり: リソース" "追加${tab}terraform_data.added
削除${tab}terraform_data.gone
置き換え${tab}terraform_data.replaced
変更${tab}terraform_data.updated" "$(rows resource_rows resources)"
    check "リソースの変更あり: 出力（no-op だけ）" "" "$(rows output_rows resources)"
    check "出力だけの変更: リソース（no-op だけ）" "" "$(rows resource_rows outputs)"
    check "出力だけの変更: 出力" "追加${tab}added
削除${tab}removed
変更${tab}url" "$(rows output_rows outputs)"
    check "変更なし: リソース" "" "$(rows resource_rows nochange)"
    check "変更なし: 出力" "" "$(rows output_rows nochange)"
    check "resource_changes と output_changes が無い plan" "" "$(jq -r -L terraform-plan 'include "terraform-plan"; resource_rows, output_rows' <<< '{"format_version":"1.2"}')"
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
    echo "使い方: bash test/terraform-plan/assert.sh rows|outputs"
    exit 2
    ;;
esac

[ "$errors" -eq 0 ] || { echo "不一致: $errors 件"; exit 1; }
echo "terraform-plan の $1: 期待どおり"
