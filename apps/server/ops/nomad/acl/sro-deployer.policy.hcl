# ===========================================================================
#
# sro-deployer.policy.hcl - what sro-nomad deploy may do, and nothing more
#
# sro-nomad refuses any credential but a region-local client token that
# carries exactly this policy, attached directly (no roles), with a TTL of
# at most two hours (deploy_credential.go). It registers, plans and stops
# the jobs in namespace "sro", writes their Nomad Variables
# (nomad/jobs/sro-agent/..., nomad/jobs/sro-gameworld-<shard>/...) and
# holds the fleet lock (sro/operations/fleet).
#
#   nomad namespace apply -description "OpenSRO" sro
#   nomad acl policy apply -description "sro-nomad deploy" sro-deployer sro-deployer.policy.hcl
#   nomad acl token create -name deploy -type client -policy sro-deployer -ttl 1h
#
# ===========================================================================

namespace "sro" {
  policy = "write"

  variables {
    path "nomad/jobs/sro-agent" {
      capabilities = ["write", "read", "destroy", "list"]
    }

    path "nomad/jobs/sro-agent/*" {
      capabilities = ["write", "read", "destroy", "list"]
    }

    path "nomad/jobs/sro-gameworld-*" {
      capabilities = ["write", "read", "destroy", "list"]
    }

    path "sro/operations/*" {
      capabilities = ["write", "read", "destroy", "list"]
    }
  }
}

# Agent().Self: sro-nomad inspects the agent it talks to.
agent {
  policy = "read"
}

node {
  policy = "read"
}
