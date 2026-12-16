# hvtiRdatabuild

Builds analysis-ready clinical datasets from the HVTI data warehouse and
verifies them against the legacy SAS datasets they replace. Forty-seven
exports since 0.3.9 (forty-six at that release), in ten groups: pull
([`read_study_config()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/read_study_config.md),
[`dw_connect()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/dw_connect.md),
[`dw_modules()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/dw_modules.md),
[`dw_pull()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/dw_pull.md),
[`id_coverage()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/id_coverage.md)),
pull from master views
([`pull_master()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/pull_master.md),
[`cohort_query()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/cohort_query.md)
and companions), cohort criteria
([`criterion()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/criterion.md),
[`review_criterion()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/review_criterion.md),
[`apply_review()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/apply_review.md)
and companions), build
([`build_dataset()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/build_dataset.md),
[`derive_vars()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/derive_vars.md),
[`interval_censor()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/interval_censor.md)
and the cohort record), vars
([`transform_ln()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/transform_ln.md)),
verify
([`snapshot_oracle()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/snapshot_oracle.md),
[`compare_built()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/compare_built.md),
[`interval_censor_summary()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/interval_censor_summary.md)),
analysis sets, dataset publication, master datasets, and source
corrections
([`propose_corrections()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/propose_corrections.md),
[`decide_corrections()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/decide_corrections.md)
and companions), plus three deprecated correction functions. `NAMESPACE`
is the authority, and `_pkgdown.yml` groups the same exports by stage.

**This is the package that touches PHI and warehouse credentials.** Most
of its rules are about not leaking either, and they are not negotiable
for convenience.

This file is the operational contract and applies in full. It is tool
neutral, so Codex and any other agent read the same rules. Claude Code
affordances live in `CLAUDE.md`, which imports this file.

## Definition of done

- `devtools::test()` passes.
- `devtools::check()` is **0 errors, 0 warnings, 0 notes**. Verified
  2026-08-20 at 0.1.1 (25s with `--no-manual` and vignettes skipped; the
  manual has its own gate).
- `devtools::document()` has been run and `man/` and `NAMESPACE` are
  committed with the source change.
- No real data, and no patient value, has entered the repository or a
  test message.

## The standard of care

**This package is not headed to CRAN, and it is held to the CRAN
standard anyway.** The hvtiR packages are distributed internally to get
feedback faster than a public release allows, not to lower the bar.

- Before a release, audit against every chapter of the [CRAN
  Cookbook](https://contributor.r-project.org/cran-cookbook/), run
  `R CMD check --as-cran` with the manual and vignettes built, check
  reverse dependencies within the hvtiR family and check URLs.
- Every Cookbook or `--as-cran` finding is real work to do. Order
  findings by effort and risk, never by “would CRAN care”, and never
  offer “skip it, it’s internal” as an option.

## The automated gates

| workflow | fails on |
|----|----|
| `R-CMD-check.yaml` | `R CMD check` across platforms |
| `check-manual.yaml` | the PDF manual build |
| `lint.yaml` | [`lintr::lint_package()`](https://lintr.r-lib.org/reference/lint.html) |
| `pkgdown.yaml` | the site build |
| `house-style.yaml` | the composed house style |
| `test-coverage.yaml` | coverage upload |

## PHI and credentials — the rules that matter most

- **Fixtures are synthetic, and say so.**
  `tests/testthat/helper-fixtures.R` opens “No PHI: ids and values are
  invented.” Any new fixture is invented the same way. Do not reduce a
  real dataset and call it a fixture — a subset of PHI is still PHI.
- **`.gitignore` blocks `*.sas7bdat` and `*.parquet` globally**, with
  exactly one deliberate exception
  (`inst/extdata/oracle_small.sas7bdat`) plus `oracle/`. If a data file
  needs to be committed, that is a decision to raise, never a
  `git add -f`.
- **The real-study integration test never copies from the study.**
  `test-integration-real-study.R` runs only when `HVTI_ORACLE_DIR`
  points at real SAS datasets, a directory that holds PHI and lives
  outside this repository. Its assertions are on **shape and verdicts
  only**, and **no patient value may appear in a failure message**. When
  adding an assertion there, check what it prints on failure, not just
  what it compares.
- **The credential ladder order is fixed by design, and the reason is
  subtle.**
  [`dw_connect()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/dw_connect.md)
  stops at the first resolvable source: **Kerberos** (no stored secret
  at all) → **ODBC DSN** (the driver holds the credential) →
  **`HVI_DW_UID`/`HVI_DW_PWD` in `~/.Renviron`** → **`keyring`**
  (documented, not default; it assumes a Secret Service daemon a
  headless server does not have). A DSN outranks `.Renviron` because
  `.Renviron` puts the password in the R process environment, where
  [`Sys.getenv()`](https://rdrr.io/r/base/Sys.getenv.html) prints it and
  any handler dumping the environment on error captures it. **A DSN
  password is read by the driver and never enters R’s memory.** Do not
  reorder this ladder for convenience, and do not add a source that
  holds a secret in R.

## Rules for this repo

- **A SAS oracle must be a checksummed snapshot, not a live path.**
  [`snapshot_oracle()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/snapshot_oracle.md)
  reads a SAS dataset once with haven, writes parquet, and records a
  SHA-256. The reason: a SAS dataset on a shared volume can be
  regenerated at any time, and if it changes mid-migration **every
  previously passing comparison silently becomes meaningless**. Compare
  against the snapshot, cite the checksum.
- **The snapshot does not remove haven from the chain of custody — it
  confines it to one audited step.** A misread is faithfully preserved
  in the parquet. Use `expect` to validate the conversion; do not treat
  “it round-tripped” as “it read correctly”.
- **Roxygen markdown is ENABLED** (`Roxygen: list(markdown = TRUE)`), so
  write markdown in roxygen blocks. ⚠️ `hvtiRutilities` and
  `hvtiRtemplates` have no such field and need Rd markup instead.
- **Lines are 100 characters here.** ⚠️ A fourth value in the family: 80
  in `hvtiRutilities`, 120 in `hvtiPlotR`, 135 in `hvtiRtemplates`. Read
  `.lintr` rather than assuming.
- **`object_usage_linter` is excluded for
  `test-integration-real-study.R` only** — a file key, not a directory
  key. Keep exclusions per-file.
- **`testthat` edition 3**, with snapshots under
  `tests/testthat/_snaps`. Review a snapshot diff rather than accepting
  it reflexively.
- Test files are `test-*.R` with a hyphen. ⚠️ `hvtiPlotR` uses
  `test_*.R`.
- **A file this package copies into a study for the analyst to edit
  carries a stamp:** a comment, in the file’s own syntax, naming this
  package, its version and the sha256 of the text copied, as
  hvtiRtemplates’ jobs carry
  `<!-- hvtiRtemplates: <template> <version> sha256:<hash> -->` (in an R
  file, `# hvtiRdatabuild: <file> <version> sha256:<hash>`). Keep every
  text the package has shipped, as hvtiRtemplates’
  `inst/extdata/template-history.rds` does (rebuilt by
  `dev/template-history/build.R` at every bump), so an upgrade can find
  the base the analyst started from. Output the package generates,
  rather than text it copies, needs none. Code called at render time
  needs no stamp: `renv.lock` keeps the installed commit (or the CRAN
  version), and the run record keeps the package versions and the
  lockfile’s hash.

## Gotchas

- The package is **0.x**: its API is not yet frozen, but the PHI and
  credential rules above are, and predate the version.
- `VignetteBuilder` is **quarto**, not `knitr`.
- `arrow` is a soft dependency — the real-study test skips when it is
  absent (`skip_if_not_installed("arrow")`), so a green local run does
  not prove that path ran.

## Git and versioning

- **Never push to `main`.** Branch, then open a PR and let the
  maintainer merge.
- **`main` is protected by a GitHub ruleset, and nothing in this repo
  records that.** A clone shows no trace of it, so it is stated here.
  The ruleset is named `protect main`, is identical across all twelve
  repositories in the HVTI R package family, and enforces four rules on
  the default branch: no deletion, no force-push, pull-request-only, and
  an **automatic Copilot code review** on every PR. A rejected push
  comes from the server, not a local hook. ⚠️ It currently requires
  **zero approvals**. `require_code_owner_review` is set but inert
  because no repository in the family has a `CODEOWNERS` file, so a PR
  can merge unreviewed.
- Versions are **straight three digits** (`0.1.1`). Never a `.9000`
  suffix or a fourth digit.
- **Patch-digit bumps only**, as fixes land. Minor and major are the
  maintainer’s decision.
- **A change that ships earns a `NEWS.md` entry.** Write it to a file of
  its own, `news/<branch>.md` with `/` in the branch name replaced by
  `-`: the bullet or bullets exactly as they will read in `NEWS.md`, and
  no heading. Do not edit `NEWS.md` itself; two pull requests open at
  once would conflict there. The `news-fragment` job in `lint.yaml`
  fails a pull request that ships something and adds no fragment.
  “Ships” means the file lands in the built tarball, which is more than
  code: `R/`, `man/`, `NAMESPACE`, `inst/`, `tests/`, `vignettes/`,
  `README.md` and `NEWS.md` itself all ship. Treat that as illustration,
  not an inventory. `R CMD build` output is the authority when a case is
  unclear, not this list.
- **Bump when you name a version, not when you merge.** A pull request
  lands without touching `Version:`. A separate commit moves `Version:`
  in `DESCRIPTION` and its `Date`, at most once a day, and runs
  `python3 .github/scripts/news.py collect`, which files the fragments
  under `# hvtiRdatabuild X.Y.Z` in merge order and deletes them.
  `.claude/house-style.md` carries the rule and the reasoning.
- **Repo-governance files do not bump the version.** `AGENTS.md`,
  `CLAUDE.md`, `.github/`, `dev/`, `.lintr`, `_pkgdown.yml` and
  `equivalence_signoff.yaml` are all listed in `.Rbuildignore`, so they
  never reach an installed package, and a bump would announce a change
  no user can observe. The test is mechanical, so read `.Rbuildignore`
  rather than judging by feel: if the file is excluded there, no bump
  and no `news/` fragment. The docs-only commits already on `main`
  (`6ca1faa`, `ee28201`, `1f7d99a`) follow this.

## Looking up a dependency’s API

Read the installed documentation before calling a function from a
dependency you have not used in this session. Arguments get renamed,
defaults change and functions are deprecated between releases, so recall
is not a reliable source. The version that matters is the one installed
in the library the gates run against; the minimum in `DESCRIPTION` is
the oldest version the code must still work with.

- Version: `Rscript -e 'packageVersion("pkg")'`.
- Help page as text:
  `Rscript -e 'tools::Rd2txt(utils:::.getHelpFile(help("fn", package = "pkg")))'`.
- Signature and exports: `args(pkg::fn)`, `getNamespaceExports("pkg")`.
- What changed between versions: `news(package = "pkg")` or the
  package’s `NEWS.md`.
- The source, when the help page is thin: `pkg:::fn` prints it.

pkgdown sites and CRAN pages describe the latest release, which may not
be the installed one; confirm the version before relying on them. If the
installed docs contradict what you expected, the docs win. If an
argument you need does not exist, say so instead of substituting a
guess.

## Change discipline

1.  **Think before coding.** Do not assume, ask. If the request is
    ambiguous or a name, path or signature is uncertain, surface the
    confusion rather than running with a guess.
2.  **Simplicity first.** Write the minimum that solves the stated
    problem.
3.  **Surgical changes.** Touch only what the task requires. Raise
    nearby problems separately.
4.  **Goal-driven execution.** State what done looks like before
    starting, and use tests as the criterion. For anything touching PHI
    or credentials, “done” includes checking what the code prints on
    failure.

## Prose

Documentation prose follows the house voice. Examples and vignettes here
must use synthetic data — an example is documentation that runs, and
`R CMD check` runs it on machines that are not yours.

## Release ordering

This package is **tier 3** in the hvtiR release order. It imports
`hvtiRutilities` and suggests `hvtiPlotR`. `hvtiRtemplates` suggests it.

- **Order follows hard dependencies (`Imports`) only.** `Suggests` never
  forces an order; it matters only when a version floor moves.
- **A floor on another hvtiR package moves only in this package’s own
  bump**, to the version it was tested against, and only when it relies
  on something new there.
- **Before a bump merges, run each dependent’s tests against this
  package’s branch**: install it into a scratch library and run
  `R_LIBS=<lib> Rscript -e 'devtools::test()'` in the dependent.
- **Tag every bump** `vX.Y.Z`. `Remotes` are unpinned, so a floor is
  checked against the dependency’s `main`, not a tag.

The full policy and dependency graph are in the maintainer’s Obsidian
vault at `Projects/hvtiR release ordering.md`.
