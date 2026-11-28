variable "cluster_name" {
  description = "Name of the kind cluster."
  type        = string
  default     = "nightshift"
}

variable "repo_url" {
  description = "Git repository Argo CD syncs the platform from."
  type        = string
  default     = "https://github.com/battlettt/nightshift.git"
}

variable "revision" {
  description = "Branch, tag or commit Argo CD tracks."
  type        = string
  default     = "main"
}

variable "workers" {
  description = "Worker nodes besides the control plane. One fits in 5 GB of Docker memory with the full stack."
  type        = number
  default     = 1
}
