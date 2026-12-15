#!/usr/bin/env bash
# trivy-scan の自己試験の見本を組み立てる（.github/workflows/ci.yml の self-test-trivy-scan から呼ぶ。リポジトリのルートで実行する）
# 使い方: bash test/trivy-scan/assemble.sh <見本の名前> <IaC: vuln|clean> <lock: vuln|clean|none>
#   .selftest/<見本の名前>/ に、test/trivy-scan/iac/<IaC>/ と test/trivy-scan/cases/<見本の名前>/（あれば）を写す。
#   lock が none 以外なら、fe と be の lock ファイルを持つ bare リポジトリを $RUNNER_TEMP/trivy-scan-git/example/<lock>-{fe,be}.git に作り（無ければ）、
#   その先端のコミットを固定先にした入力記録 docs/07-nfr/inputs.md を書く。部品には git-base-url: file://$RUNNER_TEMP/trivy-scan-git を渡す
set -euo pipefail

name="$1"
iac="$2"
lock="$3"
here="test/trivy-scan"
dest=".selftest/$name"

mkdir -p "$dest"
cp -R "$here/iac/$iac/." "$dest/"
if [ -d "$here/cases/$name" ]; then
  cp -R "$here/cases/$name/." "$dest/"
fi
[ "$lock" != none ] || exit 0

base="$RUNNER_TEMP/trivy-scan-git/example"
mkdir -p "$base"
declare -A commits
for part in fe be; do
  repo="$base/$lock-$part.git"
  if [ ! -d "$repo" ]; then
    src="$(mktemp -d -p "$RUNNER_TEMP")"
    git -C "$src" init -q -b main
    cp "$here/locks/$lock-$part/package-lock.json" "$src/"
    git -C "$src" add package-lock.json
    git -C "$src" -c user.name=selftest -c user.email=selftest -c commit.gpgsign=false commit -q -m "自己試験の見本の lock ファイル"
    git clone -q --bare "$src" "$repo"
    git -C "$repo" config uploadpack.allowAnySHA1InWant true
  fi
  commits[$part]="$(git -C "$repo" rev-parse main)"
done

mkdir -p "$dest/docs/07-nfr"
printf '%s\n' \
  "# 入力記録: 段階 7 非機能要件（自己試験の見本）" \
  "" \
  "## 固定する参照先" \
  "" \
  "| 入力 | リポジトリ | パス | コミット | 判定記録 | 参照する ID |" \
  "|---|---|---|---|---|---|" \
  "| 6-3 接続済み FE | example/$lock-fe | \`.\` | ${commits[fe]} | GATE-6 | なし |" \
  "| 5-7 実行環境要件 | example/$lock-be | \`docs/05-backend/runtime-requirements.md\` | ${commits[be]} | GATE-5 | なし |" \
  "| 5-1 シーケンス図・データフロー | example/$lock-be | \`docs/05-backend/sequences.md\` | ${commits[be]} | GATE-5 | なし |" \
  > "$dest/docs/07-nfr/inputs.md"
echo "$dest: fe ${commits[fe]}、be ${commits[be]}"
