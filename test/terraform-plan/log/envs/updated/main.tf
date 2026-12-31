# 成功する plan の見本: state にある kept（ID は目印の値）を変える。Terraform の出力には、ID（refresh の行）が出る
resource "terraform_data" "kept" {
  input = "ccsdd-marker-value-new"
}
