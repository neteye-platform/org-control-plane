variable "teams" {
  description = "Teams to manage, keyed by team name."

  # The JSON Schemas in schemas/ are generated from this type: run
  # scripts/generate-schemas.py after a change. A comment line just before a
  # field becomes its description in the schema.
  type = map(object({
    # Team name. Must match the key.
    name = string
    # Team description.
    description = string
    # Team privacy: secret or closed.
    privacy = string
    # Team notifications: notifications_enabled or notifications_disabled.
    notification_setting = string
    # ID of the parent team.
    parent_team_id = optional(string)
    # Names of organization roles assigned to the team.
    org_roles = optional(list(string))
  }))

  validation {
    condition     = alltrue([for name, team in var.teams : team.name == name])
    error_message = "The \"name\" of a team must match its key."
  }
}

variable "operations" {
  description = "Changes to the state of the teams, see the README. The module imports the teams, and teams/terragrunt.hcl generates the moved and removed blocks."
  type = object({
    # Renamed teams. The file of the team has the new name.
    rename = optional(list(object({
      # Old name of the team.
      from = string
      # New name of the team.
      to = string
    })), [])
    # Teams created by hand, to import.
    import = optional(set(string), [])
    # Teams that the control plane stops managing, without a file. They stay on GitHub.
    forget = optional(set(string), [])
  })
  default  = {}
  nullable = false

  validation {
    condition = length(distinct(concat(
      var.operations.rename[*].from,
      var.operations.rename[*].to,
      tolist(var.operations.import),
      tolist(var.operations.forget),
    ))) == 2 * length(var.operations.rename) + length(var.operations.import) + length(var.operations.forget)
    error_message = "A team can be in one operation only."
  }
}
