# trivy-scan の自己試験の見本（指摘の出る IaC）。apply しない
# modules/network の指摘は、ここから渡す値（ingress_cidrs）で初めて出る（terraform init なしでローカルのモジュールを評価するかを確かめる）
terraform {
  required_version = ">= 1.5"
}

module "network" {
  source        = "../../modules/network"
  ingress_cidrs = ["0.0.0.0/0"]
}

module "alerts" {
  source = "../../controls/alerts"
}
