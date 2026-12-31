# 成功する apply の見本: state にある kept（ID は目印の値）を変え、added を作る。
# Terraform の出力には、ID（進み具合の行）と出力の値（目印の値）が出る
resource "terraform_data" "kept" {
  input = "ccsdd-marker-value-new"
}

resource "terraform_data" "added" {
  input = "ccsdd-marker-value-added"
}

output "added" {
  value = terraform_data.added.output
}
