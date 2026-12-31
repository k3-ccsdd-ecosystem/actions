#!/usr/bin/env bash
# terraform-apply の自己試験（ネットワークに出ない。runner の PATH の terraform を使う）
#   ci.yml の job self-test-terraform-apply が ok/ の見本に部品を動かした結果（成功する apply と失敗する apply の outcome）を確かめ、
#   部品と同じ terraform-log.sh で、見本の写しに plan と apply を動かして、ログに出す行に目印の値（ID、出力の値、式の値）が無いことと、終了コードを確かめる
# 使い方: リポジトリのルートで bash test/terraform-apply/assert.sh（環境変数 CREATED_OUTCOME、FAILED_OUTCOME、CREATED_STATE）
set -euo pipefail

dir=test/terraform-apply
errors=0

# 目印の値（見本に入れた値）。失敗の文には、値でなく名前を出す。作った added の ID は、apply の後の state から足す
markers=(
  "状態の ID|ccsdd-marker-id"
  "式と出力の値|ccsdd-marker-value"
)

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

has_line() { # $1 名前、$2 ログに出す行（複数行）、$3 含むはずの行（拡張正規表現の全体の一致）
  if grep -qxE -- "$3" <<< "$2"; then
    echo "$1: 「$3」に当たる行がある"
  else
    echo "::error::$1: 「$3」に当たる行が無い。ログに出す行: 「$(redact "$2")」"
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

# 部品の結果: 成功する apply は成功し、失敗する apply は失敗する（Terraform の終了コードが job の成否に伝わる）
check "部品: 成功する apply の outcome" success "${CREATED_OUTCOME:-}"
check "部品: 失敗する apply の outcome" failure "${FAILED_OUTCOME:-}"
check "部品: 成功する apply の後の state のリソース" "added kept" \
  "$(jq -r '[.resources[] | select(.type == "terraform_data") | .name] | sort | join(" ")' "${CREATED_STATE:?}" | tr -d '\r')"

# ログに出す行: 見本の写しで plan と apply を動かす（部品の state を使わない）
work="${RUNNER_TEMP:?RUNNER_TEMP が無い（runner で動かす）}/terraform-apply-log"
mkdir -p "$work"
cp -R "$dir/ok/." "$work/"
for e in created failed; do
  envdir="$work/envs/$e"
  rc=0
  bash terraform-plan/terraform-log.sh init "$work/$e-init.out" -chdir="$envdir" init -input=false -no-color > "$work/$e-init.log" || rc=$?
  check "$e: init の終了コード" 0 "$rc"
  rc=0
  bash terraform-plan/terraform-log.sh json "$work/$e-plan.out" -chdir="$envdir" plan -json -input=false -lock-timeout=5m -out="$work/$e.tfplan" > "$work/$e-plan.log" || rc=$?
  check "$e: plan の終了コード" 0 "$rc"
  rc=0
  bash terraform-plan/terraform-log.sh json "$work/$e-apply.out" -chdir="$envdir" apply -json -input=false -lock-timeout=5m "$work/$e.tfplan" > "$work/$e-apply.log" || rc=$?
  if [ -f "$envdir/terraform.tfstate" ]; then
    # 作った added と source の ID（apply の進み具合の id_value と @message に出る）も目印にする
    while IFS= read -r id; do
      [ -n "$id" ] && markers+=("作った ID|$id")
    done < <(jq -r '.resources[] | select(.type == "terraform_data" and .name != "kept") | .instances[].attributes.id // empty' "$envdir/terraform.tfstate" | tr -d '\r')
  fi
  log="$(cat "$work/$e-init.log" "$work/$e-plan.log" "$work/$e-apply.log")"
  no_markers "$e" "$log"
  raw_has "$e" "$work/$e-apply.out" "式と出力の値" "ccsdd-marker-value"
  if [ "$e" = created ]; then
    check "created: apply の終了コード" 0 "$rc"
    raw_has "created" "$work/$e-apply.out" "状態の ID" "ccsdd-marker-id"
    for line in "terraform_data\.kept: 変更を始めた" "terraform_data\.kept: 変更を終えた" "terraform_data\.added: 追加を始めた" "terraform_data\.added: 追加を終えた"; do
      has_line "created" "$log" "$line"
    done
  else
    check "failed: apply の終了コード" 1 "$rc"
    for line in "terraform_data\.source: 追加を終えた" "エラー: Unsupported attribute（場所 main\.tf:[0-9]+）" "terraform が失敗した（終了コード 1）。出力はログに出さない"; do
      has_line "failed" "$log" "$line"
    done
  fi
done

[ "$errors" -eq 0 ] || { echo "不一致: $errors 件"; exit 1; }
echo "terraform-apply: 期待どおり"
