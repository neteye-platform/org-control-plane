# GitHub makes the labels and rulesets of an archived repository read-only.
# Terraform destroys before it updates, so they leave the configuration only
# once GitHub has archived the repository: GitHub then refuses to delete them,
# and the provider only removes them from the state.
data "github_repositories" "archived" {
  query = "org:${var.owner} archived:true fork:true"
}

locals {
  archived_on_github = toset(data.github_repositories.archived.names)

  frozen = toset([
    for name, repo in local.repos : name
    if coalesce(repo.archived, false) && contains(local.archived_on_github, name)
  ])
  unarchived = toset([
    for name, repo in local.repos : name
    if !coalesce(repo.archived, false) && contains(local.archived_on_github, name)
  ])

  managed_rulesets         = { for key, rs in local.ruleset_configs : key => rs if !contains(local.frozen, rs.repo_name) }
  managed_labels           = { for name, labels in local.labels_by_repo : name => labels if !contains(local.frozen, name) }
  managed_security_updates = { for name, repo in local.repos : name => repo if repo.dependabot_security_updates != null }

  imported = toset([for name in var.operations.import : name if contains(keys(local.repos), name)])

  # The rulesets of an imported repository, or forgotten while archived, still
  # exist on GitHub.
  ruleset_lookups = setunion(local.unarchived, setsubtract(local.imported, local.frozen))
  ruleset_imports = merge([
    for name in local.ruleset_lookups : {
      for rs in jsondecode(data.github_rest_api.rulesets[name].body) :
      "${name}/${rs.name}" => "${name}:${rs.id}"
      if rs.source_type == "Repository" && contains(keys(local.managed_rulesets), "${name}/${rs.name}")
    }
  ]...)
}

data "github_rest_api" "rulesets" {
  for_each = local.ruleset_lookups

  endpoint = "repos/${var.owner}/${each.key}/rulesets?per_page=100"
}

# Terraform ignores an import to an address that is already in the state.
import {
  for_each = local.ruleset_imports

  to = github_repository_ruleset.rulesets[each.key]
  id = each.value
}

import {
  for_each = local.imported

  to = github_repository.repos[each.key]
  id = each.key
}

import {
  for_each = local.imported

  to = github_repository_collaborators.access[each.key]
  id = each.key
}

import {
  for_each = setintersection(local.imported, keys(local.managed_labels))

  to = github_issue_labels.labels[each.key]
  id = each.key
}

import {
  for_each = setintersection(local.imported, keys(local.managed_security_updates))

  to = github_repository_dependabot_security_updates.repos[each.key]
  id = each.key
}

resource "github_repository" "repos" {
  for_each = local.repos

  name                        = each.key
  description                 = each.value.description
  homepage_url                = each.value.homepage_url
  fork                        = each.value.fork
  source_owner                = each.value.source_owner
  source_repo                 = each.value.source_repo
  visibility                  = each.value.visibility
  has_issues                  = each.value.has_issues
  has_discussions             = each.value.has_discussions
  has_projects                = each.value.has_projects
  has_wiki                    = each.value.has_wiki
  is_template                 = each.value.is_template
  allow_merge_commit          = each.value.allow_merge_commit
  allow_squash_merge          = each.value.allow_squash_merge
  allow_rebase_merge          = each.value.allow_rebase_merge
  allow_auto_merge            = each.value.allow_auto_merge
  allow_forking               = each.value.allow_forking
  merge_commit_title          = each.value.merge_commit_title
  merge_commit_message        = each.value.merge_commit_message
  squash_merge_commit_title   = each.value.squash_merge_commit_title
  squash_merge_commit_message = each.value.squash_merge_commit_message
  delete_branch_on_merge      = each.value.delete_branch_on_merge
  auto_init                   = each.value.auto_init
  gitignore_template          = each.value.gitignore_template
  license_template            = each.value.license_template
  archived                    = each.value.archived
  archive_on_destroy          = coalesce(each.value.archive_on_destroy, false)
  topics                      = coalesce(each.value.topics, [])
  dynamic "template" {
    for_each = each.value.template != null ? [each.value.template] : []

    content {
      owner                = template.value.owner
      repository           = template.value.repository
      include_all_branches = template.value.include_all_branches
    }
  }
  allow_update_branch = each.value.allow_update_branch

  lifecycle {
    prevent_destroy = true
  }
}

# Kept for archived repositories: the provider does not skip its deletion on one.
resource "github_repository_dependabot_security_updates" "repos" {
  for_each = local.managed_security_updates

  repository = github_repository.repos[each.key].name
  enabled    = each.value.dependabot_security_updates
}

# The provider compares the usernames with the logins case-sensitively.
data "github_user" "collaborators" {
  for_each = toset([for c in values(local.user_access_configs) : c.username])

  username = each.key
}

# Authoritative: removes every other team, collaborator and invitation.
# Kept for archived repositories: GitHub still removes teams from one.
resource "github_repository_collaborators" "access" {
  for_each = local.repos

  repository = github_repository.repos[each.key].name

  dynamic "team" {
    for_each = [for c in values(local.team_access_configs) : c if c.repo_name == each.key]

    content {
      team_id    = team.value.team
      permission = team.value.permission
    }
  }

  dynamic "user" {
    for_each = [for c in values(local.user_access_configs) : c if c.repo_name == each.key]

    content {
      username   = data.github_user.collaborators[user.value.username].login
      permission = user.value.permission
    }
  }
}

# Forgets the old per-team and per-user resources without removing the access.
removed {
  from = github_team_repository.access

  lifecycle {
    destroy = false
  }
}

removed {
  from = github_repository_collaborator.access

  lifecycle {
    destroy = false
  }
}

# Authoritative: deletes every other label, GitHub defaults included.
resource "github_issue_labels" "labels" {
  for_each = local.managed_labels

  repository = github_repository.repos[each.key].name

  dynamic "label" {
    for_each = each.value
    content {
      name        = label.value.name
      color       = label.value.color
      description = label.value.description
    }
  }

  depends_on = [github_repository.repos]
}

resource "github_repository_ruleset" "rulesets" {
  for_each    = local.managed_rulesets
  name        = each.value.name
  repository  = github_repository.repos[each.value.repo_name].name
  target      = each.value.target
  enforcement = each.value.enforcement

  dynamic "bypass_actors" {
    for_each = each.value.bypass_actors
    content {
      actor_id    = bypass_actors.value.actor_id
      actor_type  = bypass_actors.value.actor_type
      bypass_mode = bypass_actors.value.bypass_mode
    }
  }

  conditions {
    ref_name {
      include = each.value.conditions.ref_name.include
      exclude = each.value.conditions.ref_name.exclude
    }
  }

  rules {
    creation                = each.value.rules.creation
    deletion                = each.value.rules.deletion
    update                  = each.value.rules.update
    non_fast_forward        = each.value.rules.non_fast_forward
    required_linear_history = each.value.rules.required_linear_history
    required_signatures     = each.value.rules.required_signatures

    # Optional blocks, only when a tier sets them.
    dynamic "pull_request" {
      for_each = each.value.rules._has_pull_request ? [each.value.rules.pull_request] : []
      content {
        allowed_merge_methods             = pull_request.value.allowed_merge_methods
        required_approving_review_count   = pull_request.value.required_approving_review_count
        dismiss_stale_reviews_on_push     = pull_request.value.dismiss_stale_reviews_on_push
        require_last_push_approval        = pull_request.value.require_last_push_approval
        require_code_owner_review         = pull_request.value.require_code_owner_review
        required_review_thread_resolution = pull_request.value.required_review_thread_resolution
      }
    }

    dynamic "required_status_checks" {
      for_each = length(each.value.rules.required_status_checks.required_check) > 0 ? [each.value.rules.required_status_checks] : []
      content {
        strict_required_status_checks_policy = required_status_checks.value.strict_required_status_checks_policy
        do_not_enforce_on_create             = required_status_checks.value.do_not_enforce_on_create

        dynamic "required_check" {
          for_each = required_status_checks.value.required_check
          content {
            context        = required_check.value.context
            integration_id = required_check.value.integration_id
          }
        }
      }
    }

    dynamic "required_code_scanning" {
      for_each = each.value.rules._has_code_scanning ? [each.value.rules.required_code_scanning] : []
      content {
        dynamic "required_code_scanning_tool" {
          for_each = required_code_scanning.value.required_code_scanning_tool
          content {
            tool                      = required_code_scanning_tool.value.tool
            alerts_threshold          = coalesce(required_code_scanning_tool.value.alerts_threshold, "none")
            security_alerts_threshold = coalesce(required_code_scanning_tool.value.security_alerts_threshold, "none")
          }
        }
      }
    }

    dynamic "merge_queue" {
      for_each = each.value.rules.merge_queue != null ? [each.value.rules.merge_queue] : []
      content {
        grouping_strategy                 = coalesce(merge_queue.value.grouping_strategy, "ALLGREEN")
        merge_method                      = coalesce(merge_queue.value.merge_method, "MERGE")
        check_response_timeout_minutes    = coalesce(merge_queue.value.check_response_timeout_minutes, 60)
        min_entries_to_merge              = coalesce(merge_queue.value.min_entries_to_merge, 1)
        max_entries_to_merge              = coalesce(merge_queue.value.max_entries_to_merge, 5)
        min_entries_to_merge_wait_minutes = coalesce(merge_queue.value.min_entries_to_merge_wait_minutes, 5)
        max_entries_to_build              = coalesce(merge_queue.value.max_entries_to_build, 5)
      }
    }

    dynamic "copilot_code_review" {
      for_each = each.value.rules._has_copilot_review ? [each.value.rules.copilot_code_review] : []
      content {
        review_on_push             = copilot_code_review.value.review_on_push
        review_draft_pull_requests = copilot_code_review.value.review_draft_pull_requests
      }
    }

  }
}
