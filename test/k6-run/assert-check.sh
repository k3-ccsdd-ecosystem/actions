#!/usr/bin/env bash
# k6-run の検査のモードの自己試験の判定（.github/workflows/ci.yml の self-test-k6-check から呼ぶ）
# 環境変数: CASE、EXPECT（pass か違反のコード）、OUTCOME（k6-run の step の outcome）、VIOLATIONS、MAX_VUS、TOTAL_SECONDS
set -euo pipefail

fail() {
  echo "::error::$CASE: $*"
  exit 1
}

echo "$CASE: outcome $OUTCOME、violations $VIOLATIONS、maxVUs ${MAX_VUS:-—}、totalDuration ${TOTAL_SECONDS:-—} 秒"
if [ "$EXPECT" = pass ]; then
  [ "$OUTCOME" = success ] || fail "検査が合格しない"
  [ "$VIOLATIONS" = "[]" ] || fail "違反が出た"
  case "$CASE" in
    ok-integration)
      [ "$MAX_VUS" = 1 ] || fail "maxVUs が 1 でない" ;;
    ok-load)
      [ "$MAX_VUS" = 2 ] || fail "maxVUs が 2 でない"
      # duration 2s + gracefulStop 3s。totalDuration が gracefulStop を含むことを確かめる
      [ "$TOTAL_SECONDS" = 5 ] || fail "totalDuration が 5 秒でない" ;;
  esac
else
  [ "$OUTCOME" = failure ] || fail "検査が失敗しない"
  jq -e --arg c "$EXPECT" 'any(.[]; .code == $c)' <<< "$VIOLATIONS" > /dev/null || fail "違反のコード $EXPECT が出ない"
  if [ "$CASE" = ng-remote-import ]; then
    # 静的な違反があれば k6 inspect を動かさない（URL のモジュールを取得しない）
    [ -z "$MAX_VUS" ] || fail "静的な違反があるのに k6 inspect を動かした"
  fi
fi
echo "$CASE: 期待どおり（$EXPECT）"
