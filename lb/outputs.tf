output "lb_id" {
  description = "OCID of the OCI Network Load Balancer"
  value       = oci_network_load_balancer_network_load_balancer.this.id
}

output "lb_public_ip" {
  description = "Reserved public IP of the OCI Network Load Balancer"
  value       = oci_core_public_ip.lb.ip_address
}
