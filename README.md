# Terraform Module to install K0s on Oracle Cloud Infrastructure

This module installs a K0s cluster on Oracle Cloud Infrastructure, using only free tier resources.

## Prerequisites

- Terraform v1.4.6 or higher
- k0sctl v0.15.1 or higher
- An account with Oracle Cloud Infrastructure

## Usage

Get required variables from OCI: [https://docs.oracle.com/en-us/iaas/Content/API/SDKDocs/terraformproviderconfiguration.htm](https://docs.oracle.com/en-us/iaas/Content/API/SDKDocs/terraformproviderconfiguration.htm)

```bash
$ cat provider-vars.profile
export TF_VAR_tenancy_ocid=xxxx
export TF_VAR_user_ocid=xxxxx
export TF_VAR_fingerprint=xxxx
export TF_VAR_private_key_path=./private_key.pem
export TF_VAR_region=eu-marseille-1
```

### Required variables

| Variable | Description |
|----------|-------------|
| `compartment_id` | OCI compartment OCID in which to create all resources. |
| `ssh_public_key` | Public SSH key for instance access (e.g. `file("~/.ssh/id_rsa.pub")`). The default user is `ubuntu` (configurable via `ssh_user`). |

Configure the module, see an example in [test/main.tf](test/main.tf)

```terraform
provider "oci" {
}

module "oci-k0s" {
  source = "../"

  compartment_id  = "ocid1.tenancy.oc1..XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX"
  ssh_public_key  = file("~/.ssh/id_rsa.pub")
  k0s_config_path = "${path.root}/k0sctl.yaml"
}
```

```bash
source provider-vars.profile
terraform init
terraform apply
terraform apply # the second apply is required to get the public IP of the instance
k0sctl apply --disable-telemetry --config k0sctl.yaml
```

### Network security

By default, the cluster provisions with the following rules:

- TCP 22 (SSH) from the public IP (`/32`) of whoever runs terraform, detected via `https://ipv4.icanhazip.com`
- TCP 6443 (Kubernetes API) from that same `/32`
- TCP 80/443 on the load balancer from `0.0.0.0/0`

Note: if your IP changes, the next `terraform apply` updates the rules. To use
fixed ranges (office / VPN, CI runners) or to open access explicitly, set
`ssh_allowed_cidrs` / `api_allowed_cidrs` (`null` = auto-detect):

```hcl
module "oci-k0s" {
  # ...
  ssh_allowed_cidrs = ["203.0.113.0/24"]   # your office / VPN
  api_allowed_cidrs = ["203.0.113.0/24"]
}
```

If the load balancer sits behind a proxy/CDN such as Cloudflare, restrict its
listeners to the proxy's published ranges with `lb_allowed_cidrs`, so nobody
can reach the origin directly (and, e.g., forge `CF-Connecting-IP`):

```hcl
module "oci-k0s" {
  # ...
  lb_allowed_cidrs = ["173.245.48.0/20", "103.21.244.0/22" /* , ... */]
}
```

## TLS termination

Since the migration to an OCI **Network Load Balancer** (L4 passthrough that
preserves the client source IP — see `lb/`), TLS is always terminated
in-cluster. The NLB forwards raw TCP and cannot terminate TLS, so the legacy
`certificate` variable is ignored:

```hcl
module "oci-k0s" {
  # ...
  enable_cert_manager = true   # cert-manager via k0s extensions.helm (CRDs included)
  https_backend_port  = 443    # NLB passes TLS through to Traefik
}
```

Two extra effects of the NLB worth knowing:

- **Client source IP preservation**: backends receive packets with the
  original client IP (no SNAT to the LB's private address), so per-IP rate
  limiting and logging inside the cluster see real clients. This requires the
  VCN default security list to allow TCP 80/443 from `lb_allowed_cidrs`
  (handled by the module) instead of only the LB's own NSG.
- **PROXY protocol v2** is available on NLB listeners (`is_ppv2enabled`) if a
  future deployment ever needs the client IP without source preservation.

### Forwarded headers

Traefik's entrypoints trust `X-Forwarded-*` only from the Cloudflare ranges and
the node's own public IP (`forwardedHeaders.trustedIPs` in the k0sctl values).
That way the real client IP survives the chain `Cloudflare → NLB → Traefik →
app proxy → Traefik → auth` and apps doing per-IP rate limiting (e.g.
better-auth) see real clients. Any request whose immediate peer is not in the
trusted list gets its `X-Forwarded-For` replaced by the peer address, so
clients cannot spoof the header.

## Connect to Kubernetes API

[https://docs.k0sproject.io/v1.36.4+k0s.1/FAQ/?h=kubeconfig#how-do-i-connect-to-the-cluster](https://docs.k0sproject.io/v1.36.4+k0s.1/FAQ/?h=kubeconfig#how-do-i-connect-to-the-cluster)

```bash
ssh ubuntu@<public_ip>
sudo su -
kubectl get pods -A
```

## Verify cloud-init execution

The `user-data.sh` script is run by cloud-init during the first boot of the
instance. To confirm that it finished successfully, SSH into the instance and
check the cloud-init status and logs:

```bash
ssh ubuntu@<public_ip>
sudo cloud-init status --wait    # blocks until cloud-init finishes
sudo tail -f /var/log/cloud-init-output.log
```

- `cloud-init status` reports the current state (`running`, `done`, `error`,
  etc.). Use `--wait` so the command blocks until completion, which is useful
  when run from automation.
- `/var/log/cloud-init-output.log` contains the combined stdout/stderr of every
  module executed by cloud-init, including the `user-data.sh` script. Look for
  any `ERROR`, `Traceback`, or non-zero exit lines, and confirm the script
  reached its final `k0s install ...` step.

## Connect to ArgoCD

```bash
echo "Admin password: $(kubectl --kubeconfig kubeconfig -n argocd get secret argocd-initial-admin-secret --template={{.data.password}} | base64 -D)"
kubectl --kubeconfig kubeconfig -n argocd port-forward service/argo-cd-argocd-server 8080:80
```
