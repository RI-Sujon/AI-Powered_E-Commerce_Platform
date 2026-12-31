variable "image_tag" {
  type    = string
  default = "1"
}

# Secrets: never written in a file. Pass them as TF_VAR_postgres_admin_password and TF_VAR_jwt_key.
# In staging, this is the password of the user ecommerce_staging, not of the server admin.
# It keeps the same name in every environment, so the pipeline can treat them all the same way.
variable "postgres_admin_password" {
  type      = string
  sensitive = true
}

variable "jwt_key" {
  type      = string
  sensitive = true
}
