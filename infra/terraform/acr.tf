resource "azurerm_container_registry" "this" {
  # Must be globally unique and alphanumeric.
  name                = "obsslo${substr(sha1(var.subscription_id), 0, 10)}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  sku                 = "Basic"
  admin_enabled       = false
  tags                = local.tags
}
