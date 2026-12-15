# trivy-scan の結果の組み立て（trivy-scan.sh から include "trivy-scan" で使う）

# 表のセル: 前後の空白を除き、全体がインラインコードなら中身を読む（k6-run.jq の code と同じ）
def code: gsub("^\\s+|\\s+$"; "") | if test("^`.*`$") then .[1:-1] else . end | gsub("^\\s+|\\s+$"; "");

# Trivy の JSON の 1 つの Result の、除外されずに残った指摘（設定の検査は不合格のものだけ）
def findings:
  . as $r
  | [($r.Misconfigurations // [])[] | select((.Status // "FAIL") == "FAIL")
      | {id: (.ID // .AVDID), severity: .Severity,
         location: ($r.Target + (if (.CauseMetadata.StartLine // 0) > 0 then ":\(.CauseMetadata.StartLine)" else "" end)),
         title: (.Title // .Message // "")}]
  + [($r.Vulnerabilities // [])[]
      | {id: .VulnerabilityID, severity: .Severity, location: "\(.PkgName)@\(.InstalledVersion)",
         title: (.Title // ""), fixed: (if (.FixedVersion // "") == "" then null else .FixedVersion end)}];

# .trivyignore.yaml（yq で JSON にしたもの）の各指摘を確かめる。$today は UTC の yyyy-mm-dd。
# Trivy は expired_at の日の 0 時（UTC）を過ぎた指摘を除外に使わない。同じく expired_at <= 今日 を期限切れとする
def ignore_check($today):
  (if type == "object" then . else {} end) as $doc
  | ["vulnerabilities", "misconfigurations"] as $kinds
  | [$kinds[] as $k | ($doc[$k] // []) | if type == "array" then .[] else {invalidSection: $k} end | {kind: $k} + (if type == "object" then . else {invalidEntry: true} end)] as $entries
  | [$entries[] | select(.invalidSection == null and .invalidEntry == null)
      | . + {date: ((.expired_at // "") | tostring | capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2})(T00:00:00Z)?$").d // null)}] as $ok
  | {
      expired: [$ok[] | select(.date != null and .date <= $today) | {id, statement: (.statement // null), expiredAt: .date}],
      invalid: (
        [$doc | keys[] | select(IN($kinds[]) | not) | {id: null, reason: "この部品が使わない種類（\(.)）。vulnerabilities と misconfigurations だけを書く"}]
        + [$entries[] | select(.invalidSection != null) | {id: null, reason: "\(.invalidSection) が配列でない"}]
        + [$entries[] | select(.invalidEntry != null) | {id: null, reason: "\(.kind) の要素が id などを持つ形でない"}]
        + [$ok[] | select((.id | type) != "string" or .id == "") | {id: null, reason: "id が無い"}]
        + [$ok[] | select((.id | type) == "string" and .id != "")
            | select(((.statement // "") | tostring | test("^THR-[1-9][0-9]*")) | not)
            | {id, reason: "statement が THR-<n> で始まらない"}]
        + [$ok[] | select((.id | type) == "string" and .id != "" and .date == null)
            | {id, reason: "expired_at が yyyy-mm-dd でない（引用符なしの日付で書く）"}]
      )
    };

# 結果の行。入力は Trivy の JSON。$groups は対象（{target, prefixes, ...}）、Result は Target の最初のディレクトリで振り分ける
def result($groups; $skipped; $ignore; $enforce; $enforceBy; $version; $severity; $dev):
  (.Results // []) as $results
  | [$groups[] | . as $g
      | ($g | del(.prefixes)) + {findings: [$results[] | select((.Target // "" | split("/")[0]) as $top | any($g.prefixes[]; . == $top)) | findings[]]}] as $targets
  | ([$targets[].findings | length] | add // 0) as $total
  | ([$results[] | (.ExperimentalModifiedFindings // [])[] | select(.Status == "ignored")] | length) as $ignored
  | ($total > 0 or ($ignore.expired | length) > 0 or ($ignore.invalid | length) > 0) as $problems
  | (if $problems | not then "pass" elif $enforce then "fail" else "findings" end) as $result
  | {
      part: "trivy-scan",
      result: $result,
      failed: ($result == "fail"),
      enforce: $enforce,
      enforceBy: (if $enforceBy == "none" then null else $enforceBy end),
      trivyVersion: $version,
      severity: ($severity | split(",")),
      includeDevDeps: $dev,
      total: $total,
      ignored: $ignored,
      expiredIgnores: $ignore.expired,
      invalidIgnores: $ignore.invalid,
      targets: $targets,
      skipped: $skipped
    };
