resource "terraform_data" "keep" {}

resource "terraform_data" "updated" {
  input = "v2"
}

resource "terraform_data" "added" {}

resource "terraform_data" "replaced" {
  triggers_replace = "t2"
}

# 作るリソースの id が plan では決まらないため、読み取りが apply に回る（resource_changes の actions が read）
data "terraform_remote_state" "deferred" {
  backend = "local"
  config = {
    path = "${terraform_data.added.id}.tfstate"
  }
}

output "same" {
  value = "x"
}
