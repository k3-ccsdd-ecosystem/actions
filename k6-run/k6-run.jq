# k6-run の判定と集計（k6-run.sh から jq -L <部品のディレクトリ> 'include "k6-run"; ...' で読む）

# 表のセル: 全体がインラインコードなら中身を取り、前後の空白を除く
def code: gsub("^\\s+|\\s+$"; "") | if test("^`.*`$") then .[1:-1] else . end | gsub("^\\s+|\\s+$"; "");

# 上限のセル: バッククォート、かっこ以降の注記、空白と桁区切りを除く
def norm: gsub("`"; "") | sub("[（(].*$"; "") | gsub("[\\s,，]"; "");

# 時間の文字列を秒にする。k6 の totalDuration（Go の時間の形。例 1m30s、500ms）と、上限のセル（例 5m、5分、1時間30分、90秒）を読む。読めなければ null
def secs:
  . as $s
  | [scan("([0-9]+(?:\\.[0-9]+)?)(ns|us|µs|ms|時間|分|秒|h|m|s)")] as $p
  | if ($p | length) == 0 or ($p | map(.[0] + .[1]) | add) != $s then null
    else $p | map((.[0] | tonumber) * ({"ns": 1e-9, "us": 1e-6, "µs": 1e-6, "ms": 0.001, "s": 1, "秒": 1, "m": 60, "分": 60, "h": 3600, "時間": 3600}[.[1]])) | add
    end;

# 整数のセル（例 5、5 VU、1,000 回）を読む。読めなければ null
def count_value: norm | (first(capture("^(?<n>[0-9]+)[^0-9]*$") | .n | tonumber) // null);

# 「上限」の表（列: 項目、上限、出所）から、同時数・時間（秒）・総リクエスト数を読む。行が無い、未決定、読めない値は errors に入れる
def limits($rows):
  [
    {name: "同時数", key: "vus", kind: "count"},
    {name: "時間", key: "seconds", kind: "duration"},
    {name: "総リクエスト数", key: "requests", kind: "count"}
  ]
  | map(. as $d
      | [$rows[] | select((.["項目"] // "" | code) == $d.name) | (.["上限"] // "")] as $c
      | if ($c | length) != 1 then $d + {error: "「上限」の表に「\($d.name)」の行が 1 つでない（\($c | length) 行）"}
        elif ($c[0] | test("未決定")) then $d + {error: "「\($d.name)」の上限が未決定（\($c[0])）。上限が決まるまで試験を実行しない"}
        else
          (if $d.kind == "duration" then ($c[0] | norm | secs) else ($c[0] | count_value) end) as $n
          | if $n == null or $n <= 0 then $d + {error: "「\($d.name)」の上限を読めない（\($c[0])）。同時数と総リクエスト数は正の整数、時間は数と単位（s、m、h、秒、分、時間。例 5m）"}
            else $d + {value: $n} end
        end)
  | {
      vus: (map(select(.key == "vus"))[0].value),
      seconds: (map(select(.key == "seconds"))[0].value),
      requests: (map(select(.key == "requests"))[0].value),
      errors: [.[] | .error // empty]
    };

# 「シナリオ」の表（列: ID、…、計測の NRQL、件数の NRQL、合格の条件）の $id の行と、「リソース使用量」の表（列: 項目、計測の NRQL）を読む
def load_nrql($rows; $resources; $id):
  [$rows[] | select((.ID // "" | code) == $id)] as $r
  | if ($r | length) != 1 then {errors: ["load.md の「シナリオ」の表に \($id) の行が 1 つでない（\($r | length) 行）"]}
    else
      $r[0] as $x
      | {
          query: ($x["計測の NRQL"] // "" | code),
          countQuery: ($x["件数の NRQL"] // "" | code),
          condition: ($x["合格の条件"] // "" | gsub("`"; "") | gsub("\\s"; "")),
          resources: [$resources[] | {name: (.["項目"] // "" | code), query: (.["計測の NRQL"] // "" | code)}]
        }
      | . + {errors: [
          (if .query == "" then "\($id) の計測の NRQL が空" else empty end),
          (if .countQuery == "" then "\($id) の件数の NRQL が空" else empty end),
          (.condition | if test("^(<=|>=|<|>)-?(0|[1-9][0-9]*)(\\.[0-9]+)?$") then empty else "\($id) の合格の条件の形が違う（\(.)）。<、<=、>、>= と数値にする（例 `<= 1`）" end),
          ([.query, .countQuery, .resources[].query][] | select(test("\\b(SINCE|UNTIL)\\b"; "i")) | "NRQL に SINCE か UNTIL がある（部品が k6 の実行の時刻で足す）: \(.)"),
          (.resources[] | select(.name == "" or .query == "") | "「リソース使用量」の表に、項目か計測の NRQL が空の行がある")
        ]}
    end;

# スクリプトの全文の静的な検査。組み込みでないモジュールの import（URL とファイル。k6/x/ の拡張を含む）、
# 文字列の定数でない require() と import()、handleSummary を違反にする
def static_violations:
  . as $src
  | [scan("\\b(?:from|import|require)\\s*\\(?\\s*[\"'`]([^\"'`]*)[\"'`]") | .[0]] as $specs
  | [$specs[] | select((test("^k6(/[a-z0-9-]+)*$") and (test("^k6/x(/|$)") | not)) | not)
      | {code: "import", message: "組み込みでないモジュールを読んでいる（\(.)）。k6 の組み込みのモジュール（k6、k6/http など。k6/x/ を除く）だけを import する"}]
  + (if $src | test("\\b(?:require|import)\\s*+\\(\\s*+(?![\"'`])") then [{code: "import", message: "require() か import() に文字列の定数でない引数を渡している。組み込みのモジュールを import 文で読む"}] else [] end)
  + (if $src | test("\\bhandleSummary\\b") then [{code: "handleSummary", message: "handleSummary を使っている。結果の要約は部品が k6 から読むため、スクリプトは handleSummary を使わない"}] else [] end);

# しきい値の名前と式を、空白と引用符を除いた形にそろえる。式は文字列か {threshold, abortOnFail, …}
def thresholds_norm:
  (.thresholds // {}) | to_entries
  | map({
      key: (.key | gsub("[\\s\"'`]"; "")),
      value: (.value | if type == "array" then . else [.] end
        | map(if type == "string" then {threshold: ., abortOnFail: false} else . end | .threshold |= ((. // "") | gsub("\\s"; ""))))
    });

# k6 inspect --execution-requirements の出力を、試験の種類ごとの決まりと上限で確かめる。違反は violations に {code, message}
def check($test; $scenario; $limits):
  . as $i
  | ($i.scenarios // {} | to_entries) as $sc
  | ($i | thresholds_norm) as $th
  | ([$th[] | select(.key | test("^checks\\{tst:TST-[1-9][0-9]*\\}$")) | select(any(.value[]; .threshold == "rate==1")) | .key | capture("tst:(?<id>[^}]+)").id] | unique) as $tst
  | ($i.maxVUs // null) as $vus
  | (($i.totalDuration // "") | secs) as $dur
  | [
      (if ($sc | length) != 1 then {code: "scenarios", message: "シナリオ（options.scenarios）が 1 つでない（\($sc | length) 個）。スクリプトは 1 つのシナリオだけを持つ"} else empty end),
      ($sc[] | .key as $k | .value as $v | $v.executor as $e
        | if $test == "load" then
            (if $e == "constant-arrival-rate" or $e == "shared-iterations" then empty
             else {code: "executor", message: "負荷試験の executor は constant-arrival-rate か shared-iterations にする（\($k): \($e)）"} end)
          else
            (if ($e == "shared-iterations" or $e == "per-vu-iterations") | not then {code: "executor", message: "外部結合試験の executor は shared-iterations か per-vu-iterations にする（\($k): \($e)）"}
             elif ($v.vus // 1) != 1 or ($v.iterations // 1) != 1 then {code: "iterations", message: "外部結合試験は 1 VU・1 反復にする（\($k): vus \($v.vus // 1)、iterations \($v.iterations // 1)）"}
             else empty end)
          end),
      (if $test == "integration" then
         (if $vus != 1 then {code: "iterations", message: "外部結合試験の maxVUs が 1 でない（\($vus)）"} else empty end),
         (if ($tst | length) == 0 then {code: "checks", message: "checks{tst:<TST の ID>} に rate==1 のしきい値が無い"} else empty end)
       else
         (if ($tst | any(. == $scenario)) | not then {code: "checks", message: "checks{tst:\($scenario)} に rate==1 のしきい値が無い"} else empty end),
         (if $vus == null then {code: "maxVUs", message: "maxVUs を読めない"}
          elif $limits.vus != null and $vus > $limits.vus then {code: "maxVUs", message: "maxVUs \($vus) が同時数の上限 \($limits.vus) を超える"}
          else empty end),
         (if $dur == null then {code: "totalDuration", message: "totalDuration を読めない（\($i.totalDuration)）"}
          elif $limits.seconds != null and $dur > $limits.seconds then {code: "totalDuration", message: "totalDuration \($i.totalDuration)（gracefulStop を含む）が時間の上限 \($limits.seconds) 秒を超える"}
          else empty end),
         ([$th[] | select(.key == "http_reqs") | .value[] | select(.threshold | test("^count<=[0-9]+$"))] as $hr
          | if ($hr | length) == 0 then {code: "http_reqs", message: "http_reqs に count<=<総リクエスト数の上限> のしきい値が無い"}
            elif $limits.requests == null then empty
            elif any($hr[]; .abortOnFail == true and ((.threshold | ltrimstr("count<=") | tonumber) <= $limits.requests)) then empty
            else {code: "http_reqs", message: "http_reqs の count<= のしきい値が、abortOnFail: true で総リクエスト数の上限 \($limits.requests) 以下になっていない（\($hr | map(.threshold + (if .abortOnFail == true then "、abortOnFail" else "" end)) | join(" / "))）"}
            end)
       end)
    ]
  | {violations: ., maxVUs: $vus, totalSeconds: $dur, totalDuration: ($i.totalDuration // null), tst: $tst};

# k6 の Trend と同じ百分位（線形補間）
def pct($p):
  sort as $s | ($s | length) as $n
  | if $n == 0 then null
    elif $n == 1 then $s[0]
    else ($p * ($n - 1)) as $x | ($x | floor) as $lo | ($x | ceil) as $hi | $s[$lo] + ($s[$hi] - $s[$lo]) * ($x - $lo)
    end;
def r3: if . == null then null else . * 1000 | round / 1000 end;

# 結果: $summary は --summary-export の要約（しきい値の値は true が不合格）、$samples は --out json の点を {m, t, v, c} に絞ったもの、$tst は検査で読んだ TST の ID
def results($summary; $samples; $tst):
  ($summary.metrics // {} | to_entries | map(.key |= gsub("[\\s\"'`]"; ""))) as $m
  | [$m[] | select(.value.thresholds != null) | .key as $k | .value.thresholds | to_entries[] | select(.value == true) | {metric: $k, threshold: .key}] as $failed
  | [$tst[] as $id
      | (first($m[] | select(.key == "checks{tst:\($id)}") | .value) // null) as $c
      | [$samples[] | select(.t == $id)] as $s
      | [$s[] | select(.m == "http_req_duration") | .v] as $d
      | [$s[] | select(.m == "http_req_failed") | .v] as $f
      | {
          tst: $id,
          result: (
            if $c == null then "fail"
            elif ([($c.thresholds // {}) | to_entries[] | select(.key | gsub("\\s"; "") == "rate==1")] | length) == 0 then "fail"
            elif any(($c.thresholds | to_entries[]); .value == true) then "fail"
            elif (($c.passes // 0) + ($c.fails // 0)) == 0 then "fail"
            else "pass" end),
          checks: {passes: ($c.passes // 0), fails: ($c.fails // 0)},
          failedChecks: ([$s[] | select(.m == "checks" and .v == 0) | .c | strings] | unique),
          requests: ([$s[] | select(.m == "http_reqs") | .v] | add // 0),
          failedRate: (if ($f | length) == 0 then null else ($f | add / length) * 10000 | round / 10000 end),
          p95Ms: ($d | pct(0.95) | r3),
          maxMs: ($d | max | r3)
        }]
  | {failedThresholds: $failed, scenarios: .};
