# 失敗する plan の見本: state にある source の output（目印の値を含む JSON）に無い属性を読む出力。
# plan の時点で値が決まっているため、plan が Unsupported attribute で失敗し、Terraform の出力の診断に、式の値（snippet）と ID が出る
resource "terraform_data" "source" {
  input = jsonencode({ info = { licenseKey = "ccsdd-marker-value" } })
}

output "broken" {
  value = jsondecode(terraform_data.source.output).licenseKey
}
