resource "github_team" "teams" {
  for_each = var.teams

  name                 = each.value.name
  description          = each.value.description
  privacy              = each.value.privacy
  parent_team_id       = each.value.parent_team_id
  notification_setting = each.value.notification_setting
}

data "github_organization_roles" "all" {}

resource "github_organization_role_team" "roles" {
  for_each = {
    for item in local.org_role_bindings :
    "${item.team}/${item.role}" => item
  }

  role_id   = lookup(local.org_role_ids, each.value.role, null)
  team_slug = github_team.teams[each.value.team].slug

  lifecycle {
    precondition {
      condition     = contains(keys(local.org_role_ids), each.value.role)
      error_message = "The organization has no role named \"${each.value.role}\" (team \"${each.value.team}\")."
    }
  }
}

# Forgets the old bindings without removing the roles: `roles` takes them over.
removed {
  from = github_organization_role_team.role_bindings

  lifecycle {
    destroy = false
  }
}

data "github_organization_teams" "imported" {
  count = length(local.imported) > 0 ? 1 : 0

  summary_only = true
}

# The import looks up a team by its slug, which GitHub derives from the name.
import {
  for_each = local.imported

  to = github_team.teams[each.key]
  id = one([for t in data.github_organization_teams.imported[0].teams : t.slug if t.name == each.key])
}
