variable "image_tag" {
  type    = string
  default = "1"
}

# Secrets: never written in a file. Pass them as TF_VAR_postgres_admin_password and TF_VAR_jwt_key.
variable "postgres_admin_password" {
  type      = string
  sensitive = true
}

variable "jwt_key" {
  type      = string
  sensitive = true
}
