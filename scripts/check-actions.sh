#!/usr/bin/env bash
# 部品の形と版の固定を検査する（README の「このリポジトリの CI」）。bash と jq のほかの依存を使わない
#   1. ルートの直下の <部品名>/action.yml が 1 つ以上あり、それぞれが composite action（runs.using: composite）で、
#      name が部品名と同じで、description を持つ
#   2. 部品と workflow の中の uses: が、<owner>/<repo>[/<path>]@<40 桁のコミット SHA> である。
#      workflow に限り、このリポジトリの部品を ./<部品名> で呼べる（自己試験。部品と同じコミットのもの）
#   3. 部品が "$ACTION_DIR/<ファイル>" で呼ぶファイルが部品のディレクトリにあり、部品・scripts・test のシェルのスクリプトが bash -n を通り、
#      部品の jq のモジュール（<部品名>/<名前>.jq）が読み込める
# 使い方: リポジトリのルートで bash scripts/check-actions.sh。不一致があれば終了コード 1
set -euo pipefail

errors=0
fail() {
  echo "::error file=$1::$2"
  errors=$((errors + 1))
}

shopt -s nullglob
parts=(*/action.yml)
if [ "${#parts[@]}" -eq 0 ]; then
  fail "." "部品（<部品名>/action.yml）が無い"
fi

for file in "${parts[@]}"; do
  part="${file%/action.yml}"
  grep -qE "^name:[[:space:]]+[\"']?${part}[\"']?[[:space:]]*$" "$file" || fail "$file" "name が部品名（$part）と違う"
  grep -qE '^description:[[:space:]]+[^[:space:]]' "$file" || fail "$file" "description が無い"
  grep -qE '^runs:[[:space:]]*$' "$file" || fail "$file" "runs が無い"
  grep -qE "^[[:space:]]+using:[[:space:]]+[\"']?composite[\"']?[[:space:]]*$" "$file" || fail "$file" "runs.using が composite ではない"
done

for file in "${parts[@]}" .github/workflows/*.yml .github/workflows/*.yaml; do
  while IFS= read -r line; do
    number="${line%%:*}"
    ref="$(sed -E 's/^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*//; s/[[:space:]]+#.*$//; s/^["'\'']//; s/["'\'']$//' <<< "${line#*:}")"
    if [[ "$file" == .github/workflows/* && "$ref" =~ ^\./([A-Za-z0-9_-]+)$ ]]; then
      [ -f "${BASH_REMATCH[1]}/action.yml" ] || fail "$file" "${number} 行目の uses の部品が無い（$ref）"
    elif [[ ! "$ref" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(/[A-Za-z0-9_./-]+)?@[0-9a-f]{40}$ ]]; then
      fail "$file" "${number} 行目の uses が 40 桁のコミット SHA で固定されていない（$ref）"
    fi
  done < <(grep -nE '^[[:space:]]*(-[[:space:]]+)?uses:' "$file" || true)
done

for file in "${parts[@]}"; do
  part="${file%/action.yml}"
  while IFS= read -r name; do
    [ -f "$part/$name" ] || fail "$file" "\$ACTION_DIR/$name が部品のディレクトリに無い"
  done < <(grep -oE '"\$ACTION_DIR/[^"]+"' "$file" | sed -E 's/^"\$ACTION_DIR\/(.*)"$/\1/' | sort -u || true)
done

for script in */*.sh scripts/*.sh test/*/*.sh; do
  bash -n "$script" 2> /dev/null || fail "$script" "bash -n が通らない（構文の誤り）"
done

for module in */*.jq; do
  jq -n -L "${module%/*}" "include \"$(basename "$module" .jq)\"; empty" 2> /dev/null || fail "$module" "jq のモジュールとして読み込めない"
done

echo "部品: ${#parts[@]} 個、不一致: ${errors} 件"
[ "$errors" -eq 0 ]
