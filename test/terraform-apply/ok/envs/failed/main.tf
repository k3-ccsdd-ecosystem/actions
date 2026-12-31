# 失敗する apply の見本: 作る source の output（目印の値を含む JSON）に無い属性を読む出力。
# plan の時点では output が決まらないため plan は合格し、apply が Unsupported attribute で失敗する。Terraform の出力の診断に、式の値（snippet）が出る
resource "terraform_data" "source" {
  input = jsonencode({ info = { licenseKey = "ccsdd-marker-value" } })
}

output "broken" {
  value = jsondecode(terraform_data.source.output).licenseKey
}
