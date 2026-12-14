# The catalog unit generates the moved and removed blocks: here only the imports.

mock_provider "github" {}

variables {
  owner = "acme"

  settings = {
    defaults = {
      org = {
        dependabot_security_updates = false
        labels                      = [{ name = "bug", color = "D73A4A" }]
        branch_rulesets = {
          main = { conditions = { ref_name = { include = ["main"] } } }
        }
      }
    }
    repositories = {
      plain    = { name = "plain", description = "Not imported" }
      adopted  = { name = "adopted", description = "Imported" }
      archived = { name = "archived", description = "Imported and archived", archived = true }
    }
  }
}

run "imports" {
  command = plan

  variables {
    operations = { import = ["adopted", "archived", "other-category"] }
  }

  override_data {
    target = data.github_repositories.archived
    values = { names = ["archived"] }
  }

  override_data {
    target = data.github_rest_api.rulesets["adopted"]
    values = {
      body = jsonencode([
        { id = 42, name = "main", source_type = "Repository" },
        { id = 43, name = "manual", source_type = "Repository" },
      ])
    }
  }

  # Mock providers cannot import.
  override_resource {
    target = github_repository.repos["adopted"]
  }
  override_resource {
    target = github_repository_collaborators.access["adopted"]
  }
  override_resource {
    target = github_issue_labels.labels["adopted"]
  }
  override_resource {
    target = github_repository_dependabot_security_updates.repos["adopted"]
  }
  override_resource {
    target = github_repository_ruleset.rulesets["adopted/main"]
  }
  override_resource {
    target = github_repository.repos["archived"]
  }
  override_resource {
    target = github_repository_collaborators.access["archived"]
  }
  override_resource {
    target = github_repository_dependabot_security_updates.repos["archived"]
  }

  assert {
    condition     = local.imported == toset(["adopted", "archived"])
    error_message = "only the repositories of this category must be imported"
  }

  assert {
    condition     = local.ruleset_imports == { "adopted/main" = "adopted:42" }
    error_message = "only the rulesets in the configuration must be imported"
  }

  assert {
    condition = (
      setintersection(local.imported, keys(local.managed_labels)) == toset(["adopted"]) &&
      !contains(local.ruleset_lookups, "archived")
    )
    error_message = "the labels and rulesets of an archived repository must not be imported"
  }
}

run "a_repository_in_two_operations" {
  command = plan

  variables {
    operations = {
      rename = [{ from = "old", to = "adopted" }]
      import = ["adopted"]
    }
  }

  expect_failures = [var.operations]
}
