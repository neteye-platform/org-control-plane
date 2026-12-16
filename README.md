# GitHub Organization Control Plane

Infrastructure as code for the
[neteye-platform](https://github.com/neteye-platform) GitHub organization.
The organization settings, the teams and the repositories are YAML files.
Terraform and Terragrunt apply them with a GitHub App. A pull request shows the
plan of each unit in a comment, and a merge to `main` applies it. A unit
without changes gets no comment. When no unit has changes, a single comment
says so.

> **Production impact:** every change merged to `main` changes the live
> GitHub organization. Read the plan before you approve.

## Layout

```text
org-settings/settings.yaml          organization settings
teams/teams/<team>.yaml             one file per team
teams/_operations.yaml              state operations of the teams
repositories/_defaults.yaml         defaults of all repositories
repositories/_operations.yaml       state operations, see [Operations](#operations)
repositories/<category>/_defaults.yaml   defaults of a category (`{}` if none)
repositories/<category>/<repo>.yaml one file per repository
modules/                            Terraform modules
schemas/                            JSON Schemas of the YAML files (generated)
```

Every unit has its own Terraform state: `org-settings`, `teams` and each
repository category. A new category is a new directory under `repositories/`
with a `_defaults.yaml` file, which holds `{}` if the category has no
defaults.

CI runs all units with `terragrunt run --all`: the categories run in parallel,
after `teams`, because repositories grant access to teams. On a pull request,
each unit with changes gets its own comment. On merge, the units apply in the
same order.

## Editing the YAML files

Each YAML file starts with a `yaml-language-server` comment that points to its
JSON Schema, so the editor completes and documents every field. The pre-commit
hooks validate the files against the schemas. The schemas are generated from
the types of the module variables: after a change to a `variables.tf`, run
`python3 scripts/generate-schemas.py` (the pre-commit hook does it for you).

## Organization settings

`org-settings/settings.yaml` holds the profile (name, description, blog,
location, ...), the base permission of the members, what members can create,
and the security features enabled on new repositories. All fields are
required, except `twitter_username`. The billing email comes from SSM
Parameter Store, see [Credentials](#credentials).

## Teams

One file per team in `teams/teams/`. The file name must match `name`.

| Field | Description |
| --- | --- |
| `name`, `description` | Team name and description (required). |
| `privacy` | `secret` or `closed` (required). |
| `notification_setting` | `notifications_enabled` or `notifications_disabled` (required). |
| `parent_team_id` | ID of the parent team (optional). |
| `org_roles` | Organization roles assigned to the team, by name (optional). |

The control plane deletes a team when its file is removed. To keep a team on
GitHub, use `teams/_operations.yaml`, as for the repositories (see
[Operations](#operations)):

| Change | Team file | `_operations.yaml` |
| --- | --- | --- |
| Rename a team | Rename the file and change `name`. | `rename: [{from: <old>, to: <new>}]` |
| Manage a team created by hand | Add the file. | `import: [<name>]` |
| Stop managing a team | Remove the file. | `forget: [<name>]` |

A rename changes the slug of the team: change `team_access` and
`extra_team_access` in the repository files and in the defaults, in the same
pull request. The teams apply before the repositories.

## Repositories

One file per repository in `repositories/<category>/`. The file name must match
`name`, and a repository name must be unique across all categories. The schema
also requires `description`.

Settings merge in three tiers. The most specific tier wins:

1. `repositories/_defaults.yaml`: all repositories.
2. `repositories/<category>/_defaults.yaml`: the repositories of the category.
   Every category has this file, with `{}` when it has no defaults.
3. `repositories/<category>/<repo>.yaml`: one repository.

### General settings

Every field of the
[`github_repository`](https://registry.terraform.io/providers/integrations/github/latest/docs/resources/repository)
resource that the schema lists: visibility, features (issues, wiki, ...),
merge options, `topics`, `template`, `archived` and more. A scalar field comes
from the most specific tier that sets it.

`dependabot_security_updates` turns the Dependabot security updates on or off.
When no tier sets it, the control plane does not manage them.

### Access

| Field | Merge rule |
| --- | --- |
| `team_access` | List of `team` (slug) and `permission`. The most specific tier that sets it replaces the inherited list. |
| `extra_team_access` | Category or repository tier: adds to the inherited `team_access`, or overrides the permission of a team. |
| `user_access` | Same as `team_access`, for collaborators (`username`). An added user gets an invitation. |
| `extra_user_access` | Same as `extra_team_access`, for collaborators. |

The permission is `pull`, `triage`, `push`, `maintain` or `admin`. The
"category or repository tier" fields have no effect in the org defaults, and
their schema rejects them.

The final lists are authoritative: the control plane removes every other team,
collaborator and invitation. A team with access from an organization role, such
as `security_manager`, must be in the lists too.

### Labels

| Field | Merge rule |
| --- | --- |
| `labels` | List of `name`, `color` and `description`. The most specific tier that sets it replaces the inherited list. |
| `extra_labels` | Category or repository tier: adds labels. A name already in `labels` is not overridden. |

The final list is authoritative: the control plane deletes every other label,
GitHub defaults included.

### Rulesets

`branch_rulesets` maps a ruleset name to its settings. A tier can change an
inherited ruleset or add a new one. Ruleset fields merge one by one:

| Field | Merge rule |
| --- | --- |
| `target`, `enforcement`, rule flags, `pull_request`, `copilot_code_review` and `required_status_checks` flags | The most specific tier that sets the field wins. |
| `conditions.ref_name.include`, `exclude` | Added from every tier. A short name like `main` becomes `refs/heads/main`, or `refs/tags/main` in a tag ruleset. |
| `conditions.ref_name.include_override` | Category or repository tier: replaces the inherited `include`. |
| `bypass_actors` | The most specific tier that sets it replaces the inherited list. `[]` removes all actors. |
| `extra_bypass_actors` | Added from every tier. |
| `rules.required_status_checks.required_check` | Added from every tier. |
| `rules.required_status_checks.required_check_override` | Category or repository tier: replaces the inherited checks. |
| `rules.required_code_scanning.required_code_scanning_tool` | Merged by tool name, the most specific tier wins. |
| `rules.merge_queue` | The most specific tier that sets it replaces the inherited object. |

Repositories have `prevent_destroy`: to stop managing one, use `forget`, see
[Operations](#operations).

### Archived repositories

GitHub makes an archived repository read-only. Once GitHub has archived it,
the control plane manages only the repository, its access and
`dependabot_security_updates`. GitHub still accepts changes to the access of an
archived repository, so removing the access from the configuration would remove
it from GitHub too.

1. A pull request sets `archived: true`. The plan archives the repository and
   changes nothing else.
2. The next plan destroys its labels and rulesets. The provider only removes
   them from the state: they stay on GitHub as they are.
3. To unarchive, a pull request sets `archived: false`. The apply unarchives the
   repository first, then applies the labels and rulesets. It imports the
   rulesets that are still on GitHub by name, and creates the others.

Archive in a pull request of its own: other changes to the same repository
apply after the archive, when the repository is already read-only.

### Operations

Some changes need an operation on the state. The files of the repositories
always show the result, and `repositories/_operations.yaml` tells Terraform how
to get there:

| Change | Repository file | `_operations.yaml` |
| --- | --- | --- |
| Rename a repository | Rename the file and change `name`. | `rename: [{from: <old>, to: <new>}]` |
| Move a repository to another category | Move the file. | `import: [<name>]` |
| Manage a repository created by hand | Add the file. | `import: [<name>]` |
| Stop managing a repository | Remove the file. | `forget: [<name>]` |

The plan shows the operations and changes nothing. The apply does them:

- `rename` renames the repository on GitHub, which redirects the old name. The
  labels and the Dependabot setting get a new instance, so the labels stay on
  the issues.
- `import` imports the repository, its access, labels, Dependabot setting and
  rulesets into the category of its file. The plan shows the differences from
  the file. The other categories remove the repository from their state.
- `forget` removes the repository from the state. It stays on GitHub as it is.

Before the plan and the apply, `operations.sh` of the catalog unit reads the
state and writes the `moved` and `removed` blocks of the operations, because
`removed` does not accept a single instance of a resource. An operation that is
already done has no effect, so a failed apply can run again. Empty the file in
a later pull request.

Rename and move a repository in two pull requests: the import looks for the new
name, which does not exist yet.

## Running locally

Install the pinned tools with [mise](https://mise.jdx.dev), then log in to
AWS with the [AWS CLI](https://aws.amazon.com/cli/), which Terragrunt also
uses to read the credentials:

```bash
mise install
aws sso login   # or any other way to get AWS credentials
```

Then run Terragrunt from the repository root:

```bash
terragrunt run --all plan                                     # all units
terragrunt plan --working-dir teams                           # one unit
terragrunt stack generate --working-dir repositories          # one category:
terragrunt plan --working-dir repositories/.terragrunt-stack/ai
```

## Credentials

Terragrunt reads the credentials from AWS. No other environment variable is
needed, locally or in CI.

- The state is in the S3 bucket set in `root.hcl`.
- The parameters below are in SSM Parameter Store, in the region set in
  `root.hcl`, under the prefix `/org-control-plane`:

| Parameter | Type | Value |
| --- | --- | --- |
| `github-app/app-id` | String | ID of the GitHub App that Terraform uses |
| `github-app/installation-id` | String | ID of the App installation on the organization |
| `github-app/private-key` | SecureString | Private key (PEM) of the App |
| `org-settings/billing-email` | SecureString | Billing email of the organization |

The AWS identity needs read and write access to the state bucket, and
`ssm:GetParametersByPath` on the prefix, and `kms:Decrypt` on the key of the
SecureString parameters. CI uses the
`AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` repository secrets. The
region and the prefix are also set in `plan.yaml` and `apply.yaml`.

CI treats every value under the prefix as a secret: it masks the values in the
logs and removes them from the plan comments.

A second GitHub App writes the plan comments, so it needs "Pull requests:
write" on this repository. Only CI uses it, with the `NETEYE_APP_CLIENT_ID`
organization variable and the `NETEYE_APP_PRIVATE_KEY` repository secret.

## Tests

- `terraform test` in each module directory tests the merge rules and the
  resources, with a mocked provider (run `terraform init -backend=false`
  first).
- `python3 -m unittest discover -s tests` tests the schema generator and the
  scripts of the workflows and of the catalog unit. It needs `node`, `bash` and
  `jq`.

CI runs both: the first in the plan workflow, the second with the pre-commit
hooks.

## Versions

Terraform and Terragrunt are pinned in `mise.toml` with checksums in
`mise.lock`. The GitHub provider is pinned in the modules, and the single
`.terraform.lock.hcl` at the root pins its checksums for every unit. Renovate
updates all of them.

## Reusing this repository

The modules in `modules/` do not depend on this repository. Another repository
can use them as a Terragrunt or Terraform source pinned to a commit, for
example
`git::https://github.com/neteye-platform/org-control-plane.git//modules/github-repositories?ref=<commit>`.
The module variables document the inputs, and the tests in `modules/*/tests`
show examples.

The same holds for the catalog unit `catalog/units/repository-category`, for
the JSON Schemas in `schemas/` and for the reusable workflows `plan-core.yaml`
and `apply-core.yaml`. The workflows run on the repository that calls them.
`plan-core.yaml` tests every module that has tests and plans every unit that
Terragrunt finds. `apply-core.yaml` applies every unit. The caller needs a
`.terraform.lock.hcl` at its root, as `root.hcl` does here: the module tests
use it too.

A stack that uses the catalog unit passes its values: `category`, `module`
(the source of `github-repositories`) and, optionally, `dependencies`. See
`repositories/terragrunt.stack.hcl`. The unit reads the organization from
`github_org` in the `locals` of `root.hcl`, and the operations from
`repositories/_operations.yaml` when the file exists.

## Security

See [SECURITY.md](SECURITY.md) for the vulnerability disclosure policy.

## License

Dual-licensed under [Apache 2.0](LICENSE-APACHE) and [MIT](LICENSE-MIT).
