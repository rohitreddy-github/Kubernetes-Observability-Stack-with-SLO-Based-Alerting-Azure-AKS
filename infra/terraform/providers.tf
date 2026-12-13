# Login comes from the az CLI (`az login`). azurerm 5.x registers no resource providers
# itself; they were registered once with `az provider register`.
provider "azurerm" {
  subscription_id = var.subscription_id
  features {}
}
