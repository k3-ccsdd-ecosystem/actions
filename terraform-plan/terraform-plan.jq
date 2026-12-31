# terraform-plan と terraform-apply の、Terraform の出力の読み方（action.yml と terraform-log.sh から jq -L <terraform-plan のディレクトリ> 'include "terraform-plan"; ...' で読む）
# plan の JSON（terraform show -json）からは、値（before / after）を読まず、操作とアドレス・出力の名前・置き換えの理由の属性の名前だけを取り出す
# -json の UI の行（machine-readable UI）からは、診断の重さ・要約（伏せたもの）・アドレス・ファイル名と行と、apply の進み具合（アドレスと操作）だけを取り出す。
# @message、detail、snippet（式の値）、id_value、outputs の値は読まない

# 操作の名前（actions を , でつないだもの）
def op_label: if . == "create" then "追加" elif . == "update" then "変更" elif . == "delete" then "削除" else "置き換え" end;

# runner がコマンドとして読む形を崩す: 改行と制御文字を空白に、行頭の :: と、行の中の ##[ を崩す
def neutralize:
  tostring
  | gsub("[[:cntrl:]]"; " ")
  | sub("^(?<s>\\s*)::"; "\(.s): :")
  | gsub("##\\["; "## [");

# 値を伏せる: 数字と大文字を両方含む 20 字以上の英数字の並び（A-Za-z0-9+/=_-）と、6 桁以上の数字の並びを *** にし、200 字で切る
# provider のエラーの要約は、ARN や ID（アカウント ID、Base64 の GUID）を含みうるため
def mask:
  tostring
  | gsub("[[:cntrl:]]"; " ")
  | gsub("(?<m>[A-Za-z0-9+/=_-]{20,})"; if (.m | test("[0-9]")) and (.m | test("[A-Z]")) then "***" else .m end)
  | gsub("[0-9]{6,}"; "***")
  | .[0:200];

# 置き換えの理由: replace_paths の属性の名前（パスは . でつなぐ。値は読まない）と action_reason
def replace_reason:
  [(.change.replace_paths // [])[] | map(tostring) | join(".") | gsub("[`|]"; "") | neutralize | "`\(.)`"] as $paths
  | (.action_reason // "" | gsub("[`|]"; "") | neutralize) as $why
  | if ($paths | length) > 0 and $why != "" then "\($paths | join("、"))（\($why)）"
    elif ($paths | length) > 0 then ($paths | join("、"))
    else $why end;

# リソースの変更: no-op と read を除いた resource_changes の要素
def resource_changes_shown:
  .resource_changes // [] | .[]
  | (.change.actions | join(",")) as $a
  | select($a != "no-op" and $a != "read")
  | {op: ($a | op_label), address: (.address | gsub("`"; "")), reason: (if ($a | op_label) == "置き換え" then replace_reason else "" end)};

# リソースの変更: 「操作<TAB>アドレス」の行
def resource_rows:
  resource_changes_shown | [.op, .address] | @tsv;

# リソースの変更: Summary と PR のコメントの表の行（操作、アドレス、置き換えの理由）
def resource_table_rows:
  resource_changes_shown | "| \(.op) | `\(.address)` | \(.reason) |";

# リソースの変更の件数の 1 行（置き換えは追加と削除にも数える）
def count_line:
  [resource_changes_shown | .op] as $ops
  | ($ops | map(select(. == "置き換え")) | length) as $r
  | "追加 \(($ops | map(select(. == "追加")) | length) + $r)、変更 \($ops | map(select(. == "変更")) | length)、削除 \(($ops | map(select(. == "削除")) | length) + $r)、置き換え \($r)（置き換えは追加と削除にも数える）";

# 出力の変更: no-op を除き、「操作<TAB>出力の名前」の行
def output_rows:
  .output_changes // {} | to_entries[]
  | (.value.actions | join(",")) as $a
  | select($a != "no-op")
  | [($a | op_label), (.key | gsub("`"; ""))]
  | @tsv;

# 診断（-json の UI の行の diagnostic）: 重さ、要約（伏せたもの）、アドレス、ファイル名と行。detail と snippet は読まない
def diagnostic_line:
  .diagnostic as $d
  | ($d.severity | if . == "error" then "エラー" elif . == "warning" then "警告" else (tostring | neutralize) end) as $sev
  | [($d.address // empty | "アドレス " + neutralize),
     ($d.range // empty | "場所 " + ((.filename // "") | neutralize) + ":" + ((.start.line // "") | tostring | neutralize))] as $at
  | "\($sev): \(($d.summary // "") | mask | neutralize)" + (if ($at | length) > 0 then "（\($at | join("、"))）" else "" end);

# apply の進み具合のフックの操作の名前
def hook_label:
  {"create": "追加", "update": "変更", "delete": "削除", "replace": "置き換え", "read": "読み取り", "noop": "変更なし"}[.] // (tostring | neutralize);

# apply の進み具合（apply_start、apply_complete、apply_errored）: アドレスと操作。id_value は読まない
def hook_line($state):
  "\((.hook.resource.addr // "") | neutralize): \((.hook.action // "") | hook_label)\($state)";

# -json の UI の 1 行（jq -R の 1 行）から、ログに出す行を作る。出さない行は空
def log_line:
  fromjson? | select(type == "object")
  | if .type == "diagnostic" then diagnostic_line
    elif .type == "apply_start" then hook_line("を始めた")
    elif .type == "apply_complete" then hook_line("を終えた")
    elif .type == "apply_errored" then hook_line("に失敗した")
    else empty end;

# -json を付けない出力（init と、JSON でない行）の 1 行から、Error: の行の要約（伏せたもの）を作る。ほかの行は空
def error_line:
  capture("^[^A-Za-z]*Error: (?<s>.*)$") | "エラー: \(.s | mask | neutralize)";
