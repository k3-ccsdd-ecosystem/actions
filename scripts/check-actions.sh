#!/usr/bin/env bash
# 部品の形と版の固定を検査する（README の「このリポジトリの CI」）。外部の依存を使わない
#   1. ルートの直下の <部品名>/action.yml が 1 つ以上あり、それぞれが composite action（runs.using: composite）で、
#      name が部品名と同じで、description を持つ
#   2. 部品と workflow の中の uses: が、<owner>/<repo>[/<path>]@<40 桁のコミット SHA> である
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
    if [[ ! "$ref" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(/[A-Za-z0-9_./-]+)?@[0-9a-f]{40}$ ]]; then
      fail "$file" "${number} 行目の uses が 40 桁のコミット SHA で固定されていない（$ref）"
    fi
  done < <(grep -nE '^[[:space:]]*(-[[:space:]]+)?uses:' "$file" || true)
done

echo "部品: ${#parts[@]} 個、不一致: ${errors} 件"
[ "$errors" -eq 0 ]
