locals {
  # azurerm has no default_tags, so every resource sets these itself.
  tags = {
    project    = "k8s-observability-slo"
    owner      = var.owner
    managed_by = "terraform"
  }
}

# Everything goes in one group so teardown is clean. AKS creates a second group
# (MC_...) for the nodes and removes it together with the cluster.
resource "azurerm_resource_group" "this" {
  name     = "rg-obs-slo"
  location = var.location
  tags     = local.tags
}
