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

variable "run_migrations" {
  type        = bool
  default     = false
  description = "Run the migration bundle from the same image before the app starts"
}

variable "create_database" {
  type        = bool
  default     = false
  description = "Create the app's database and user on a shared server first. Use it together with run_migrations"
}

variable "admin_connection_secret_arn" {
  type        = string
  default     = null
  description = "Secret with the admin connection string of the shared server. Needed when create_database is true"
}

variable "env_vars" {
  type    = map(string)
  default = {}
}

variable "secrets" {
  type    = map(string) # environment variable name => secret ARN
  default = {}
}
