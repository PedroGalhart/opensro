# ===========================================================================
#
# dev-windows.hcl - the checkout's development Nomad agent
#
# sro-nomad dev-agent starts Nomad with -dev, this file, and a data
# directory under .state/nomad/dev-agent. -dev already enables one server
# and one client without ACLs; this file adds what the jobs need: the
# loopback host network the job ports bind to, raw_exec, and the
# workload-identity issuer the Agent checks GameWorld tokens against.
# sro-nomad refuses a credential-free deploy to any agent that does not
# prove this exact configuration (deploy_credential.go). A moved stack
# (SRO_DEV_PORT_OFFSET) merges its own ports and issuer after this file.
#
# Despite the name it carries nothing Windows-only; it serves macOS and
# Linux workstations as well.
#
# ===========================================================================

bind_addr = "127.0.0.1"

server {
  oidc_issuer = "http://127.0.0.1:4646"
}

client {
  host_network "loopback" {
    cidr = "127.0.0.1/32"
  }
}

plugin "raw_exec" {
  config {
    enabled = true
  }
}
