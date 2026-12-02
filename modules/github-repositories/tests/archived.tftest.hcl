# Archived repositories: only the repository and its Dependabot setting stay managed.

mock_provider "github" {}

variables {
  owner = "acme"

  settings = {
    defaults = {
      org = {
        dependabot_security_updates = false
        team_access                 = [{ team = "developers", permission = "push" }]
        labels                      = [{ name = "bug", color = "D73A4A" }]
        branch_rulesets = {
          main = { conditions = { ref_name = { include = ["main"] } } }
        }
      }
    }
    repositories = {
      active   = { name = "active", description = "Not archived" }
      archived = { name = "archived", description = "Archived", archived = true }
      back     = { name = "back", description = "Unarchived", archived = false }
    }
  }
}

run "archived_only_in_the_yaml" {
  command = plan

  override_data {
    target = data.github_repositories.archived
    values = { names = [] }
  }

  assert {
    condition = (
      github_repository.repos["archived"].archived == true &&
      contains(keys(github_repository_collaborators.access), "archived") &&
      contains(keys(github_issue_labels.labels), "archived") &&
      contains(keys(github_repository_ruleset.rulesets), "archived/main")
    )
    error_message = "the child resources must stay until GitHub archives the repository"
  }
}

run "archived_on_github" {
  command = plan

  override_data {
    target = data.github_repositories.archived
    values = { names = ["archived", "other-unit"] }
  }

  assert {
    condition = (
      contains(keys(github_repository.repos), "archived") &&
      contains(keys(github_repository_dependabot_security_updates.repos), "archived") &&
      !contains(keys(github_repository_collaborators.access), "archived") &&
      !contains(keys(github_issue_labels.labels), "archived") &&
      !contains(keys(github_repository_ruleset.rulesets), "archived/main")
    )
    error_message = "an archived repository must keep only the repository and its Dependabot setting"
  }

  assert {
    condition = (
      contains(keys(github_repository_collaborators.access), "active") &&
      contains(keys(github_issue_labels.labels), "active") &&
      contains(keys(github_repository_ruleset.rulesets), "active/main") &&
      length(local.ruleset_imports) == 0
    )
    error_message = "the other repositories must not change"
  }
}

run "unarchived_repositories_adopt_their_rulesets" {
  command = plan

  override_data {
    target = data.github_repositories.archived
    values = { names = ["back"] }
  }

  override_data {
    target = data.github_rest_api.rulesets["back"]
    values = {
      body = jsonencode([
        { id = 42, name = "main", source_type = "Repository" },
        { id = 43, name = "main", source_type = "Organization" },
        { id = 44, name = "manual", source_type = "Repository" },
      ])
    }
  }

  # Mock providers cannot import.
  override_resource {
    target = github_repository_ruleset.rulesets["back/main"]
  }

  assert {
    condition     = local.ruleset_imports == { "back/main" = "back:42" }
    error_message = "only the repository rulesets in the configuration must be imported"
  }

  assert {
    condition = (
      github_repository.repos["back"].archived == false &&
      contains(keys(github_repository_collaborators.access), "back") &&
      contains(keys(github_issue_labels.labels), "back") &&
      contains(keys(github_repository_ruleset.rulesets), "back/main")
    )
    error_message = "an unarchived repository must get its child resources back"
  }
}
