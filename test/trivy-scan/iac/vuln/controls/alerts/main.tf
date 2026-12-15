# trivy-scan の自己試験の見本（controls/ を検査するかを確かめる）。暗号化しない SNS のトピック
resource "aws_sns_topic" "budget" {
  name = "selftest-budget"
}
