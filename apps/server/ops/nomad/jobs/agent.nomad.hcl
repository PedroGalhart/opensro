# ===========================================================================
#
# agent.nomad.hcl - the Agent job: accounts, title login, shard directory
#
# sro-nomad deploy renders this template (jobinputs.go agentVariables) and
# publishes the secrets it reads as Nomad Variables (variables.go). The
# account catalog arrives in chunks: sro-nomad replaces the token below with
# one nomadVar read per chunk (renderAgentTemplate), so the token must stay
# exactly once in this file. Every variable sro-nomad passes is declared
# here, used or not, so a var file never names an undeclared variable.
#
# Written for a fork: the maintainers keep their own ops tree private
# (internal/testsupport/opstree). Job, group and task names are fixed by
# variables.go (nomad/jobs/sro-agent/agent/agent).
#
# ===========================================================================

//============================================================================
// Variables sro-nomad passes (jobinputs.go agentVariables, node.go)
//============================================================================

variable "binary_path" {
  type = string
}

variable "catalog_path" {
  type = string
}

variable "directory_state_path" {
  type = string
}

variable "accounts_db_path" {
  type = string
}

variable "host_network" {
  type    = string
  default = "loopback"
}

variable "nomad_namespace" {
  type    = string
  default = "sro"
}

variable "agent_port" {
  type    = number
  default = 8787
}

# provisioning.DefaultPort; provisioning_port_test.go pins this default.
variable "agent_provisioning_port" {
  type    = number
  default = 8789
}

variable "release_id" {
  type    = string
  default = ""
}

variable "private_network" {
  type    = string
  default = "0"
}

variable "allowed_origins" {
  type = string
}

variable "identity_issuer" {
  type = string
}

variable "identity_jwks_url" {
  type = string
}

variable "bug_report_replay_default" {
  type    = string
  default = "0"
}

variable "bug_report_max_bytes" {
  type    = string
  default = ""
}

variable "bug_report_directory" {
  type    = string
  default = ""
}

variable "maintenance_message" {
  type    = string
  default = ""
}

variable "coming_soon_shards" {
  type    = string
  default = ""
}

variable "maintenance_gate_path" {
  type    = string
  default = ""
}

variable "node_kernel" {
  type    = string
  default = "linux"
}

# Passed only with -task-user. raw_exec runs the task as the Nomad client's
# own user, so this fork runs the Nomad agent as the service account
# instead (ops/README.md); the values are declared, not used.
variable "task_user" {
  type    = string
  default = ""
}

variable "task_uid" {
  type    = number
  default = 0
}

variable "task_gid" {
  type    = number
  default = 0
}

variable "cpu" {
  type    = number
  default = 500
}

variable "memory_mb" {
  type    = number
  default = 512
}

//============================================================================
// Variables of this fork (not passed by sro-nomad)
//============================================================================

# The server module root the process runs in: config/ files are read
# relative to the working directory. Empty derives it from the catalog
# path, which sro-nomad resolves to <module>/config/shards.json.
variable "module_root" {
  type    = string
  default = ""
}

variable "log_level" {
  type    = string
  default = "info"
}

//============================================================================
// Job
//============================================================================

locals {
  work_dir = var.module_root != "" ? var.module_root : dirname(dirname(var.catalog_path))
}

job "sro-agent" {
  namespace   = var.nomad_namespace
  datacenters = ["*"]
  type        = "service"

  group "agent" {
    count = 1

    network {
      mode = "host"

      port "http" {
        static       = var.agent_port
        host_network = var.host_network
      }

      port "provisioning" {
        static       = var.agent_provisioning_port
        host_network = var.host_network
      }
    }

    restart {
      attempts = 5
      interval = "10m"
      delay    = "15s"
      mode     = "delay"
    }

    service {
      provider = "nomad"
      name     = "sro-agent"
      port     = "http"

      check {
        type     = "http"
        path     = "/readyz"
        interval = "10s"
        timeout  = "3s"
      }
    }

    task "agent" {
      driver       = "raw_exec"
      kill_signal  = "SIGTERM"
      kill_timeout = "30s"

      config {
        command  = var.binary_path
        work_dir = local.work_dir

        # raw_exec inherits the Nomad client's environment: scrub every
        # control-plane and cloud credential before the task sees it.
        denied_envvars = [
          "NOMAD_TOKEN",
          "CONSUL_*",
          "VAULT_*",
          "AWS_*",
          "AZURE_*",
          "ARM_*",
          "GOOGLE_*",
        ]
      }

      env {
        LOG_LEVEL = var.log_level

        SRO_SHARD_CATALOG_PATH            = var.catalog_path
        SRO_AGENT_API_ADDR                = "${NOMAD_ADDR_http}"
        SRO_AGENT_PROVISIONING_ADDR       = "${NOMAD_ADDR_provisioning}"
        SRO_AGENT_ALLOWED_ORIGINS         = var.allowed_origins
        SRO_AGENT_PRIVATE_NETWORK         = var.private_network
        SRO_AGENT_ACCOUNTS_DB_PATH        = var.accounts_db_path
        SRO_AGENT_DIRECTORY_STATE_PATH    = var.directory_state_path
        SRO_AGENT_ACCOUNTS_PATH           = "${NOMAD_SECRETS_DIR}/accounts.json"
        SRO_AGENT_SESSION_KEYRING_PATH    = "${NOMAD_SECRETS_DIR}/agent-session-keys.json"
        SRO_AGENT_PROVISIONING_TOKEN_PATH = "${NOMAD_SECRETS_DIR}/agent-provisioning-token"

        # GameWorld control calls carry a Nomad workload identity; the
        # Agent checks it against this issuer, key set and namespace.
        SRO_NOMAD_IDENTITY_ISSUER = var.identity_issuer
        SRO_NOMAD_JWKS_URL        = var.identity_jwks_url
        SRO_NOMAD_NAMESPACE       = var.nomad_namespace

        SRO_BUG_REPORT_REPLAY_DEFAULT = var.bug_report_replay_default
        SRO_BUG_REPORT_MAX_BYTES      = var.bug_report_max_bytes
        SRO_BUG_REPORT_DIRECTORY      = var.bug_report_directory
        SRO_MAINTENANCE_MESSAGE       = var.maintenance_message
        SRO_COMING_SOON_SHARDS        = var.coming_soon_shards
        SRO_MAINTENANCE_GATE_PATH     = var.maintenance_gate_path
        SRO_RELEASE_ID                = var.release_id
      }

      # The account catalog: a JSON array of {id, passwordHash}. sro-nomad
      # splits it into 48 KiB chunks (deployment.go chunkAccountCatalog)
      # and puts one read per chunk, each followed by a newline, where the
      # token stands. A catalog under one chunk is exact; see ops/README.md
      # for larger ones.
      template {
        destination = "secrets/accounts.json"
        perms       = "0600"
        change_mode = "restart"
        data        = <<-EOT
        __ACCOUNT_VARIABLES__
        EOT
      }

      template {
        destination = "secrets/agent-session-keys.json"
        perms       = "0600"
        change_mode = "restart"
        data        = <<-EOT
        {{- with nomadVar "nomad/jobs/sro-agent/agent/agent" }}{{ .agent_session_keyring }}{{ end -}}
        EOT
      }

      template {
        destination = "secrets/agent-provisioning-token"
        perms       = "0600"
        change_mode = "restart"
        data        = <<-EOT
        {{- with nomadVar "nomad/jobs/sro-agent/agent/agent" }}{{ .agent_provisioning_token }}{{ end -}}
        EOT
      }

      # Optional items: rendered only while the variable carries them, so
      # an absent webhook leaves the environment variable unset.
      template {
        destination = "secrets/agent.env"
        perms       = "0600"
        env         = true
        change_mode = "restart"
        data        = <<-EOT
        {{- with nomadVar "nomad/jobs/sro-agent/agent/agent" }}
        {{- range $key, $value := . }}
        {{- if eq $key "bug_report_discord_webhook" }}
        SRO_BUG_REPORT_DISCORD_WEBHOOK={{ $value }}
        {{- end }}
        {{- end }}
        {{- end }}
        EOT
      }

      resources {
        cpu    = var.cpu
        memory = var.memory_mb
      }
    }
  }
}
