variable "owner" {
  description = "Your name: lowercase letters, digits or hyphens. Goes into resource names and tags."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9-]{2,20}$", var.owner))
    error_message = "Use 2 to 20 lowercase letters, digits or hyphens."
  }
}

variable "project" {
  description = "Short label used in every resource name: rg-<project>-<owner>."
  type        = string
  default     = "cc-a3"
}

variable "location" {
  description = "Azure region. Must be allowed by policy and offer the chosen B-series size."
  type        = string
  default     = "denmarkeast"
}

variable "vm_size" {
  description = "VM size. Must be allowed, offered in the region, and within your vCPU quota."
  type        = string
  default     = "Standard_B1s"
}

variable "admin_username" {
  description = "Account created on the VM, used by SSH and Ansible."
  type        = string
  default     = "azureuser"
}

variable "ssh_public_key_path" {
  description = "Public half of the SSH key installed on the VM. Password login is disabled."
  type        = string
  default     = "~/.ssh/id_rsa.pub"
}

variable "ssh_private_key_path" {
  description = "Private half, written into the generated Ansible inventory (the path only, never the key)."
  type        = string
  default     = "~/.ssh/id_rsa"
}

variable "dns_label" {
  description = "DNS label for the public IP. Empty means <project>-<owner>."
  type        = string
  default     = ""
}

variable "address_space" {
  description = "Address space of the virtual network."
  type        = list(string)
  default     = ["10.30.0.0/16"]
}

variable "subnet_prefixes" {
  description = "Address prefixes of the VM subnet."
  type        = list(string)
  default     = ["10.30.1.0/24"]
}

variable "inbound_rules" {
  description = "The only inbound traffic the NSG allows: name => { priority, port, source }."
  type = map(object({
    priority = number
    port     = string
    source   = string
  }))
  default = {
    allow-ssh  = { priority = 1000, port = "22", source = "*" }
    allow-http = { priority = 1010, port = "80", source = "*" }
  }
}

variable "os_disk_type" {
  description = "Storage type of the OS disk."
  type        = string
  default     = "StandardSSD_LRS"
}

variable "data_disk_size_gb" {
  description = "Size of the managed data disk that holds the application's /data."
  type        = number
  default     = 4
}

variable "data_disk_type" {
  description = "Storage type of the data disk."
  type        = string
  default     = "StandardSSD_LRS"
}

variable "image" {
  description = "Marketplace image for the VM."
  type = object({
    publisher = string
    offer     = string
    sku       = string
    version   = string
  })
  default = {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }
}
