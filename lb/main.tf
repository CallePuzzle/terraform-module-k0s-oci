// Network Load Balancer (L4 passthrough): unlike the previous flexible load
// balancer (an L7 proxy that terminates the client connection and re-opens it
// towards the backend, SNAT-ing everything to its own private IP), the NLB
// forwards packets with the ORIGINAL client source IP. That is what lets the
// cluster see real client IPs once kube-proxy stops masquerading too
// (externalTrafficPolicy: Local in the k0sctl template).
//
// TLS is always terminated in-cluster by Traefik (cert-manager wildcard); the
// NLB has no certificate concept, so the legacy `certificate` variables are
// accepted for API compatibility but are inert.

# Reserved (non-ephemeral) public IP: survives NLB replacement and can be
# moved between NLBs, so the DNS records never have to change again.
#
# Creating the NLB with `reserved_ips` makes OCI bind this IP to the NLB's
# private IP; the provider records that link in `private_ip_id`, but since it
# is not set in configuration every later apply would plan to clear it and
# DETACH the VIP (breaking the service until re-attached by hand). Ignore it.
resource "oci_core_public_ip" "lb" {
  compartment_id = var.compartment_id
  lifetime       = "RESERVED"
  display_name   = "${var.name}-lb"

  lifecycle {
    ignore_changes = [private_ip_id]
  }
}

resource "oci_network_load_balancer_network_load_balancer" "this" {
  compartment_id = var.compartment_id
  display_name   = "${var.name}-lb"

  subnet_id                  = var.subnet_ids[0]
  is_private                 = false
  network_security_group_ids = [oci_core_network_security_group.this.id]

  reserved_ips {
    id = oci_core_public_ip.lb.id
  }
}

resource "oci_network_load_balancer_backend_set" "https" {
  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.this.id
  name                     = "${var.name}-backend-set-https"
  policy                   = "FIVE_TUPLE"

  # Keep the client IP all the way to the backend; explicit because it is the
  # whole point of this backend set.
  is_preserve_source = true

  health_checker {
    protocol           = "TCP"
    port               = var.https_backend_port # probes the same port as the backend; variable default is 80, so default behaviour is unchanged
    interval_in_millis = 10000
    timeout_in_millis  = 3000
    retries            = 3
  }
}

resource "oci_network_load_balancer_backend_set" "http" {
  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.this.id
  name                     = "${var.name}-backend-set-http"
  policy                   = "FIVE_TUPLE"

  is_preserve_source = true

  health_checker {
    protocol           = "TCP"
    port               = 80
    interval_in_millis = 10000
    timeout_in_millis  = 3000
    retries            = 3
  }
}

resource "oci_network_load_balancer_backend" "https" {
  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.this.id
  backend_set_name         = oci_network_load_balancer_backend_set.https.name
  ip_address               = var.backend_ip_address
  port                     = var.https_backend_port
}

resource "oci_network_load_balancer_backend" "http" {
  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.this.id
  backend_set_name         = oci_network_load_balancer_backend_set.http.name
  ip_address               = var.backend_ip_address
  port                     = 80
}

resource "oci_network_load_balancer_listener" "https" {
  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.this.id
  name                     = "${var.name}-listener-https"
  default_backend_set_name = oci_network_load_balancer_backend_set.https.name
  port                     = 443
  protocol                 = "TCP"
}

resource "oci_network_load_balancer_listener" "http" {
  network_load_balancer_id = oci_network_load_balancer_network_load_balancer.this.id
  name                     = "${var.name}-listener-http"
  default_backend_set_name = oci_network_load_balancer_backend_set.http.name
  port                     = 80
  protocol                 = "TCP"
}
