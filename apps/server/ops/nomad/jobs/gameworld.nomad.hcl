# ===========================================================================
#
# gameworld.nomad.hcl - one GameWorld job per enabled shard
#
# sro-nomad deploy replaces the shard token in this template with each
# enabled shard's id (renderGameWorldTemplate) and renders it with
# jobinputs.go gameVariables. Job, group and task names are fixed by the
# Agent's control authorization (nomad_job_id sro-gameworld-<shard>,
# nomad_task gameworld) and by variables.go
# (nomad/jobs/sro-gameworld-<shard>/gameworld/gameworld).
#
# Every table-filled shard setting arrives in the one shard_env map, merged
# last into the task's env, so a new setting needs no job edit. A Built
# setting (stack_sizes, beta_mastery) is its own variable with the table's
# default. Every other SRO_ variable set from a job variable is listed in
# internal/config/shardsettings/notsettings.go. shardsettings_test.go holds
# this file to all three rules.
#
# Written for a fork: the maintainers keep their own ops tree private
# (internal/testsupport/opstree).
#
# ===========================================================================

//============================================================================
// Variables sro-nomad passes (jobinputs.go gameVariables, node.go)
//============================================================================

variable "shard_id" {
  type = string
}

variable "binary_path" {
  type = string
}

variable "catalog_path" {
  type = string
}

variable "authority_dir" {
  type = string
}

variable "server_game_data_root" {
  type = string
}

variable "server_game_data_manifest_digest" {
  type    = string
  default = ""
}

variable "cert_dir" {
  type    = string
  default = ""
}

variable "maintenance_gate_path" {
  type    = string
  default = ""
}

variable "transport_cert_file" {
  type    = string
  default = ""
}

variable "transport_key_file" {
  type    = string
  default = ""
}

variable "transport_tls_id" {
  type    = string
  default = ""
}

variable "transport_wt_addr" {
  type    = string
  default = ""
}

variable "host_network" {
  type    = string
  default = "loopback"
}

variable "nomad_namespace" {
  type    = string
  default = "sro"
}

variable "control_port" {
  type = number
}

variable "transport_port" {
  type = number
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

variable "gm_characters" {
  type    = string
  default = ""
}

# Built setting: the table default (shardsettings.go SRO_BETA_MASTERY).
variable "beta_mastery" {
  type    = string
  default = "off"
}

# Built setting: the table default (shardsettings.go SRO_STACK_SIZES).
variable "stack_sizes" {
  type    = string
  default = "arrow=2500,bolt=2500,luckypowder=500"
}

variable "public_api_addr" {
  type    = string
  default = "off"
}

variable "transport_pprof" {
  type    = string
  default = "0"
}

variable "pprof_addr" {
  type    = string
  default = ""
}

# Every table-filled shard setting, under its environment name.
variable "shard_env" {
  type    = map(string)
  default = {}
}

variable "node_kernel" {
  type    = string
  default = "linux"
}

# Passed only with -task-user; see agent.nomad.hcl.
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
  default = 2000
}

variable "memory_mb" {
  type    = number
  default = 4096
}

//============================================================================
// Variables of this fork (not passed by sro-nomad). Empty keeps each
// process's own default, which is the native or secure posture.
//============================================================================

# The Agent's address. sro-nomad derives it but does not pass it to the
# GameWorld; the default is the loopback Agent of a single host.
variable "agent_url" {
  type    = string
  default = "http://127.0.0.1:8787"
}

# See agent.nomad.hcl.
variable "module_root" {
  type    = string
  default = ""
}

variable "log_level" {
  type    = string
  default = "info"
}

variable "contributors_file" {
  type    = string
  default = ""
}

variable "benchmark_fixture_control" {
  type    = string
  default = ""
}

# Empty: enforce (pathguard.go).
variable "move_path_guard" {
  type    = string
  default = ""
}

# Empty: apply (client_clip.go).
variable "move_client_clip" {
  type    = string
  default = ""
}

# Empty: off (server.go standbyHandoverEnabled).
variable "standby_handover" {
  type    = string
  default = ""
}

# Empty: off, every commit under the store lock (commit_writer.go).
variable "store_async_commit" {
  type    = string
  default = ""
}

variable "monster_leg_workers" {
  type    = string
  default = ""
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

//============================================================================
// Job
//============================================================================

locals {
  work_dir = var.module_root != "" ? var.module_root : dirname(dirname(var.catalog_path))
}

job "sro-gameworld-__SHARD_ID__" {
  namespace   = var.nomad_namespace
  datacenters = ["*"]
  type        = "service"

  # One process owns a shard's database: the old allocation stops before
  # the new one starts, and a failed release rolls back.
  update {
    max_parallel      = 1
    health_check      = "checks"
    min_healthy_time  = "10s"
    healthy_deadline  = "20m"
    progress_deadline = "30m"
    auto_revert       = true
  }

  group "gameworld" {
    count = 1

    network {
      mode = "host"

      # WebSocket and WebTransport (TCP and UDP) on one port.
      port "transport" {
        static       = var.transport_port
        host_network = var.host_network
      }

      port "control" {
        static       = var.control_port
        host_network = var.host_network
      }
    }

    restart {
      attempts = 3
      interval = "15m"
      delay    = "30s"
      mode     = "delay"
    }

    service {
      provider = "nomad"
      name     = "sro-gameworld-__SHARD_ID__"
      port     = "transport"

      # A fresh world fills its population on first boot, which can take
      # minutes; healthy_deadline above allows for it.
      check {
        type     = "http"
        path     = "/transport/readyz"
        interval = "15s"
        timeout  = "5s"
      }
    }

    task "gameworld" {
      driver       = "raw_exec"
      kill_signal  = "SIGTERM"
      kill_timeout = "90s"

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

      # The workload identity the Agent verifies on control calls
      # (internal/security/workload): audience sro-agent, written to
      # secrets/nomad_sro-agent.jwt and renewed by Nomad.
      identity {
        name = "sro-agent"
        aud  = ["sro-agent"]
        file = true
        ttl  = "1h"
      }

      env = merge({
        LOG_LEVEL = var.log_level

        SRO_SHARD_ID                         = var.shard_id
        SRO_SHARD_CATALOG_PATH               = var.catalog_path
        SRO_AGENT_URL                        = var.agent_url
        SRO_AGENT_URL_REQUIRE                = "1"
        SRO_AGENT_IDENTITY_FILE              = "${NOMAD_SECRETS_DIR}/nomad_sro-agent.jwt"
        SRO_AGENT_SESSION_PUBLIC_KEYS_PATH   = "${NOMAD_SECRETS_DIR}/agent-session-public-keys.json"
        SRO_GAMEWORLD_CONTROL_ADDR           = "${NOMAD_ADDR_control}"
        SRO_GAMEWORLD_PRIVATE_NETWORK        = var.private_network
        SRO_AUTHORITY_REQUIRE                = "1"
        SRO_AUTHORITY_STATE_DIR              = var.authority_dir
        SRO_SERVER_GAME_DATA_ROOT            = var.server_game_data_root
        SRO_SERVER_GAME_DATA_MANIFEST_DIGEST = var.server_game_data_manifest_digest
        SRO_RELEASE_ID                       = var.release_id
        SRO_MAINTENANCE_GATE_PATH            = var.maintenance_gate_path
        SRO_GM_CHARACTERS                    = var.gm_characters
        SRO_PUBLIC_API_ADDR                  = var.public_api_addr
        SRO_PUBLIC_API_TOKEN_PATH            = "${NOMAD_SECRETS_DIR}/public-api-token"
        SRO_STAFF_WEBHOOK_PATH               = "${NOMAD_SECRETS_DIR}/staff-webhook"
        SRO_TRANSPORT_TLS_ID                 = var.transport_tls_id
        SRO_CONTRIBUTORS_FILE                = var.contributors_file
        SRO_BENCHMARK_FIXTURE_CONTROL        = var.benchmark_fixture_control
        SRO_MOVE_PATH_GUARD                  = var.move_path_guard
        SRO_MOVE_CLIENT_CLIP                 = var.move_client_clip
        SRO_STANDBY_HANDOVER                 = var.standby_handover
        SRO_STORE_ASYNC_COMMIT               = var.store_async_commit
        SRO_MONSTER_LEG_WORKERS              = var.monster_leg_workers
        SRO_BUG_REPORT_REPLAY_DEFAULT        = var.bug_report_replay_default
        SRO_BUG_REPORT_MAX_BYTES             = var.bug_report_max_bytes
        SRO_BUG_REPORT_DIRECTORY             = var.bug_report_directory

        # Built settings: own variables, table defaults.
        SRO_BETA_MASTERY = var.beta_mastery
        SRO_STACK_SIZES = var.stack_sizes

        # Transport (internal/transport/config.go). An empty value keeps
        # the default the shard catalog gives.
        TRANSPORT_CERT_DIR        = var.cert_dir
        TRANSPORT_CERT_FILE       = var.transport_cert_file
        TRANSPORT_KEY_FILE        = var.transport_key_file
        TRANSPORT_WT_ADDR         = var.transport_wt_addr
        TRANSPORT_ALLOWED_ORIGINS = var.allowed_origins
        TRANSPORT_PPROF           = var.transport_pprof
        TRANSPORT_PPROF_ADDR      = var.pprof_addr
      }, var.shard_env)

      template {
        destination = "secrets/agent-session-public-keys.json"
        perms       = "0600"
        change_mode = "restart"
        data        = <<-EOT
        {{- with nomadVar "nomad/jobs/sro-gameworld-__SHARD_ID__/gameworld/gameworld" }}{{ .agent_session_public_keys }}{{ end -}}
        EOT
      }

      # Optional items: an empty file while the variable lacks them
      # (variables.go desiredVariables).
      template {
        destination = "secrets/public-api-token"
        perms       = "0600"
        change_mode = "restart"
        data        = <<-EOT
        {{- with nomadVar "nomad/jobs/sro-gameworld-__SHARD_ID__/gameworld/gameworld" }}{{ range $key, $value := . }}{{ if eq $key "public_api_token" }}{{ $value }}{{ end }}{{ end }}{{ end -}}
        EOT
      }

      template {
        destination = "secrets/staff-webhook"
        perms       = "0600"
        change_mode = "restart"
        data        = <<-EOT
        {{- with nomadVar "nomad/jobs/sro-gameworld-__SHARD_ID__/gameworld/gameworld" }}{{ range $key, $value := . }}{{ if eq $key "staff_discord_webhook" }}{{ $value }}{{ end }}{{ end }}{{ end -}}
        EOT
      }

      template {
        destination = "secrets/gameworld.env"
        perms       = "0600"
        env         = true
        change_mode = "restart"
        data        = <<-EOT
        {{- with nomadVar "nomad/jobs/sro-gameworld-__SHARD_ID__/gameworld/gameworld" }}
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
