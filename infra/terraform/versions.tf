terraform {
  required_version = ">= 1.5"

  # Local state. `make tf-init` puts the file in the Linux home folder: on the Windows
  # drive Terraform cannot set file permissions, and a failed write loses track of resources.
  backend "local" {}

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "5.16.0"
    }
  }
}
