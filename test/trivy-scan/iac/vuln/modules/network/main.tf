# trivy-scan の自己試験の見本。受け付ける送信元は呼び出し側（envs/dev）が渡す
variable "ingress_cidrs" {
  type = list(string)
}

resource "aws_security_group" "web" {
  name        = "selftest-web"
  description = "selftest web"
}

resource "aws_security_group_rule" "ssh" {
  type              = "ingress"
  description       = "ssh"
  from_port         = 22
  to_port           = 22
  protocol          = "tcp"
  cidr_blocks       = var.ingress_cidrs
  security_group_id = aws_security_group.web.id
}
