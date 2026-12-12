terraform {
  required_version = ">= 1.6"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

# Logs in with `az login`, into the subscription `az account show` names (or ARM_SUBSCRIPTION_ID).
provider "azurerm" {
  features {}
  # Register only the core resource providers; the full default list takes minutes.
  resource_provider_registrations = "core"
}
