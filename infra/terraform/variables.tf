variable "subscription_id" {
  type        = string
  description = "Azure subscription ID (az account show --query id -o tsv)."
}

variable "location" {
  type        = string
  description = "Azure region. No default: chosen after checking quota."
}

variable "cluster_name" {
  type    = string
  default = "obs-aks"
}

variable "kubernetes_version" {
  type        = string
  description = "Check with: az aks get-versions -l <location>"
}

variable "node_vm_size" {
  type        = string
  description = "No default: depends on the subscription's quota."
}

variable "node_count" {
  type    = number
  default = 2
}

variable "create_budget" {
  type        = bool
  default     = true
  description = "Set to false for Azure for Students: Azure rejects budgets for that offer."
}

variable "budget_amount" {
  type        = number
  default     = 10
  description = "Monthly budget in USD. It only sends email; it stops nothing."
}

variable "alert_email" {
  type        = string
  description = "Receives the budget alerts."
}

variable "owner" {
  type = string
}
