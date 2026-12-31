#!/usr/bin/env bash
# terraform-plan と terraform-apply が Terraform を動かす（core の L510）。Terraform の出力は runner の一時ファイルに置き、実行のログには出さない。
# ログに出すのは、terraform-plan.jq が作る行（診断の重さ・要約（伏せたもの）・アドレス・ファイル名と行、apply の進み具合のアドレスと操作）だけ
# 使い方:
#   bash terraform-log.sh init <出力のファイル> <terraform の引数…>
#     init を -json なしで動かし、出力をファイルに置く。失敗したときだけ、終了コードと Error: の行（伏せたもの）を出す
#   bash terraform-log.sh json <出力のファイル> <terraform の引数…>
#     -json を付けた plan か apply を動かし、出力をファイルに置きながら、行ごとに log_line の行を出す。
#     失敗したときは、終了コードも出す。JSON でない行（標準エラーの文）は出さない
# 終了コードは Terraform の終了コード（Terraform が成功して出力を読めなかったときは 1）
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

lines() { # $1 terraform-plan.jq の関数。標準入力の行ごとに読む
  jq --unbuffered -R -r -L "$here" "include \"terraform-plan\"; $1"
}

mode="${1:-}"
out="${2:-}"
if [ -z "$out" ] || { [ "$mode" != init ] && [ "$mode" != json ]; }; then
  echo "使い方: bash terraform-log.sh init|json <出力のファイル> <terraform の引数…>"
  exit 2
fi
shift 2

rc=0
case "$mode" in
  init)
    terraform "$@" > "$out" 2>&1 || rc=$?
    if [ "$rc" -ne 0 ]; then
      echo "terraform init が失敗した（終了コード $rc）。出力はログに出さない。Error: の行（数字と長い英数字の並びは伏せる）:"
      lines error_line < "$out" || true
    fi
    ;;
  json)
    # jq が途中で止まっても Terraform を止めない（残りの出力を読み捨てる）
    set +e
    terraform "$@" 2>&1 | tee "$out" | { lines log_line || { cat > /dev/null; exit 1; }; }
    codes=("${PIPESTATUS[@]}")
    set -e
    rc="${codes[0]}"
    if [ "$rc" -ne 0 ]; then
      echo "terraform が失敗した（終了コード $rc）。出力はログに出さない"
    elif [ "${codes[1]}" -ne 0 ] || [ "${codes[2]}" -ne 0 ]; then
      echo "terraform の出力を読めなかった"
      rc=1
    fi
    ;;
esac
exit "$rc"
