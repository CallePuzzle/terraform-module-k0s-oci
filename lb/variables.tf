variable "name" {
  description = "The name of the k0s cluster"
  type        = string
  default     = "k0s"
}

variable "compartment_id" {
  type        = string
  description = "The OCID of the compartment"
}

variable "vcn_id" {
  type        = string
  description = "The OCID of the VCN"
}

variable "subnet_ids" {
  type        = list(string)
  description = "The list of subnet OCIDs"
}

variable "backend_ip_address" {
  type        = string
  description = "The IP address of the backend"
}

variable "https_backend_port" {
  type        = number
  description = "Port of the backend behind the HTTPS backend-set. 80 when the LB terminates TLS (default); 443 when TLS is terminated in-cluster (passthrough)."
  default     = 80
}

variable "allowed_cidrs" {
  type        = list(string)
  description = "CIDR blocks allowed to reach the load balancer listeners (TCP 80 and 443)."
  default     = ["0.0.0.0/0"]
}

variable "certificate" {
  type = object({
    name               = string
    public_certificate = string
    private_key        = string
    ca_certificate     = optional(string)
  })
  description = "Ignored since the Network LB migration: the NLB is L4 passthrough and never terminates TLS (kept for API compatibility)."
  sensitive   = true
  default     = null
}

# DEPRECATED: use `certificate` object
variable "certificate_certificate_name" {
  type        = string
  description = "DEPRECATED: use `certificate` object"
  default     = null
}

variable "certificate_public_certificate" {
  type        = string
  description = "DEPRECATED: use `certificate` object"
  default     = null
  sensitive   = true
}

variable "certificate_private_key" {
  type        = string
  description = "DEPRECATED: use `certificate` object"
  default     = null
  sensitive   = true
}

variable "certificate_ca_certificate" {
  type        = string
  description = "DEPRECATED: use `certificate` object"
  default     = null
  sensitive   = true
}
