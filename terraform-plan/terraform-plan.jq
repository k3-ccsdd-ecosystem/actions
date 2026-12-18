# terraform-plan の、plan の JSON（terraform show -json）の読み方（action.yml から jq -L <部品のディレクトリ> 'include "terraform-plan"; ...' で読む）
# 値（before / after）は読まず、操作とアドレス・出力の名前だけを取り出す

# 操作の名前（actions を , でつないだもの）
def op_label: if . == "create" then "追加" elif . == "update" then "変更" elif . == "delete" then "削除" else "置き換え" end;

# リソースの変更: no-op と read を除き、「操作<TAB>アドレス」の行
def resource_rows:
  .resource_changes // [] | .[]
  | (.change.actions | join(",")) as $a
  | select($a != "no-op" and $a != "read")
  | [($a | op_label), (.address | gsub("`"; ""))]
  | @tsv;

# 出力の変更: no-op を除き、「操作<TAB>出力の名前」の行
def output_rows:
  .output_changes // {} | to_entries[]
  | (.value.actions | join(",")) as $a
  | select($a != "no-op")
  | [($a | op_label), (.key | gsub("`"; ""))]
  | @tsv;
