# Login comes from the az CLI (`az login`). azurerm 5.x registers no resource providers
# itself; they were registered once with `az provider register` (see PROGRESS.md).
provider "azurerm" {
  subscription_id = var.subscription_id
  features {}
}
