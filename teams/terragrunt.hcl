include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "${get_repo_root()}//modules/github-teams"

  before_hook "operations" {
    commands = ["plan", "apply"]
    execute = concat(
      ["bash", "${get_repo_root()}/catalog/units/repository-category/operations.sh"],
      flatten([for r in local.operations.rename : ["--rename", r.from, r.to]]),
      flatten([for name in local.operations.forget : ["--forget", name]]),
    )
  }
}

locals {
  teams_dir = "${get_terragrunt_dir()}/teams"

  operations = merge(
    { rename = [], import = [], forget = [] },
    yamldecode(file("${get_terragrunt_dir()}/_operations.yaml")),
  )
}

inputs = {
  teams = {
    for f in fileset(local.teams_dir, "*.yaml") :
    trimsuffix(f, ".yaml") => yamldecode(file("${local.teams_dir}/${f}"))
  }

  operations = local.operations
}
