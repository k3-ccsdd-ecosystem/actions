# trivy-scan の自己試験の見本（指摘の無い IaC）。apply しない
terraform {
  required_version = ">= 1.5"
}

locals {
  name = "selftest"
}

output "name" {
  value = local.name
}
