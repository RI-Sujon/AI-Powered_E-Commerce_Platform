variable "name" { type = string }
variable "region" { type = string }
variable "cluster_id" { type = string }
variable "image" { type = string }
variable "vpc_id" { type = string }
variable "subnet_ids" { type = list(string) }
variable "security_group_id" { type = string }
variable "listener_arn" { type = string }
variable "execution_role_arn" { type = string }
variable "task_role_arn" { type = string }

variable "path_patterns" { type = list(string) }
variable "rule_priority" { type = number }

variable "cpu" {
  type    = number
  default = 512 # 512 = 0.5 vCPU
}

variable "memory" {
  type    = number
  default = 1024 # MiB
}

variable "env_vars" {
  type    = map(string)
  default = {}
}

variable "secrets" {
  type    = map(string) # environment variable name => secret ARN
  default = {}
}
