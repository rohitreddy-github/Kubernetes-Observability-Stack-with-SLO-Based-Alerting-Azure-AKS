resource "azurerm_kubernetes_cluster" "this" {
  name                = var.cluster_name
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  dns_prefix          = var.cluster_name
  kubernetes_version  = var.kubernetes_version
  sku_tier            = "Free"

  # No automatic upgrades: the VM family quota is fully used by the two nodes, so there
  # is no room for the extra node an upgrade adds.
  node_os_upgrade_channel = "None"

  # Required by azurerm 5.x. Manual: AKS never adds nodes on its own.
  node_provisioning_profile {
    mode = "Manual"
  }

  default_node_pool {
    name            = "system"
    vm_size         = var.node_vm_size
    node_count      = var.node_count
    os_disk_size_gb = 32
    vnet_subnet_id  = azurerm_subnet.nodes.id
    tags            = local.tags

    # Azure's own defaults. Written out so the plan stays empty.
    upgrade_settings {
      max_surge                     = "10%"
      drain_timeout_in_minutes      = 0
      node_soak_duration_in_minutes = 0
    }
  }

  identity {
    type = "SystemAssigned"
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    outbound_type       = "loadBalancer"
    pod_cidr            = "10.244.0.0/16"
    service_cidr        = "10.2.0.0/16"
    dns_service_ip      = "10.2.0.10"
  }

  tags = local.tags
}

# Without this, pods cannot pull from the registry (ImagePullBackOff).
resource "azurerm_role_assignment" "acr_pull" {
  scope                = azurerm_container_registry.this.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_kubernetes_cluster.this.kubelet_identity[0].object_id
}
