# Best-practice improvements: TODO list

A running list of changes that bring the module up to current PowerShell practice. Tick items off as
they land, and add new ones as they come up. The collector feature work has its own plan in
[collectors-enhancement-plan.md](collectors-enhancement-plan.md). Where an item here overlaps with it,
the item says so.

Each item has a short **why**, because the reason matters as much as the change.

**Item tags**

- **Priority**: P1 (bugs, safety, or things that block other work), P2 (clear wins), P3 (polish).
- **Effort**: S (under 2 hours), M (about half a day to a day), L (multi-day).
- **Compat**: `compatible` means existing scripts keep working. `breaking` means it waits for a major
  version (2.0) or ships behind an opt-in.

**Baseline (2026-12-23)**: 192 functions in 28 source files. A PSScriptAnalyzer run (default rules,
latest version) found 1,103 issues: 984 trailing whitespace, 84 missing ShouldProcess, 20 plural
nouns, 6 Write-Host, 3 unused parameters, 2 `$null` comparisons, 1 automatic-variable assignment,
1 plaintext SecureString and 1 global variable. 168 of the 192 functions have no `.EXAMPLE` in their help.
Tests: 42 live, 22 offline unit (74 unit after the first round of fixes).

---

## Done

- [x] **Endpoint validation and secret masking** (1.0.16, security session). `Resolve-SumoEndpoint`
  refuses non-Sumo hosts, `Hide-SumoSecrets` masks keys in `-Verbose`, and `invoke-sumo` throws when no session is given.
- [x] **Offline unit test file** (1.0.16). `sumologic-content.Unit.Tests.ps1` mocks `Invoke-WebRequest`, so it needs no credentials.
- [x] **Docker hardening and PSResourceGet publishing** (1.0.16).
- [x] **`_build.ps1` rewrite** (unreleased).
  - Reads function names with the PowerShell parser.
  - `_`-prefixed functions stay private.
  - The version changes only with `-Bump` or `-Version`.
  - Output is UTF-8.
  - Checks syntax and the manifest, and does a test import.
  - Fails on duplicate function names.

  This fixed five functions that were never exported (`getArrayIndex`, `get-epochDate`,
  `get-DateStringFromEpoch`, `get-timeslices`, `epocvalidation`) and the mangled `’` in `users.ps1` help.

---

## 1. Bugs found during the review

- [x] **BUG-01 `copy-proppy -from -to` ignores `-to`.** *P1 · S · compatible* **Done** (unreleased): it now clones `-to`, copies only props that exist on `-from`, never modifies inputs, skips missing replace props, and `-to` is optional as the help always said. Unit tests added.
  The help says it copies `-props` from `-from` onto a clone of `-to`. In fact it returns a clone of `-from`:
  ```powershell
  copy-proppy -from @{name='FROM';category='a'} -to @{name='TO';category='b'} -props name
  # returns name=FROM category=a   (should be name=FROM category=b)
  ```
  The cause is in `_core.ps1` around line 416: the clone is taken from `$from`, and the `compare-object ... -eq $false`
  check never evaluates as intended. Its only caller is the test suite, so the fix is safe. Add a unit test that would have caught this.
- [x] **BUG-02 `copy-proppy` clones with `-Depth 10`.** *P1 · S · compatible* **Done** (unreleased): `-Depth 100` throughout; a unit test checks 15 nesting levels survive.
  The rest of the module uses `-Depth 100`. Anything nested deeper than 10 levels (dashboards with
  panels, layouts and queries) is silently cut off in the copy.
- [x] **BUG-03 `searchjob.ps1:733` `foreach ($error in ...)`.** *P1 · S · compatible* **Done** (unreleased): renamed to `$pendingError`.
  `$error` is the same variable as the automatic `$Error`, because PowerShell names are not case
  sensitive. The loop overwrites the session's error history. Rename it to `$pendingError`.
- [x] **BUG-04 Polling loops keep going after a job fails.** *P2 · S · compatible* **Done** (unreleased): the four loops
  stop on `Failed` (search: `CANCELLED` / `FORCE PAUSED`) and report the API's reason, or "timed out after N polls"
  when that's what happened (private `_GetSumoJobFailureMessage`). The shared polling helper (BP-17) is still to do.
  `content.ps1` (export), `folders.ps1`, `dashboards.ps1` (report) and `searchjob.ps1`
  only stop on `Success` or when `max_tries` runs out. A `Failed` job is polled until it times out,
  and the error says "failed or timed out" without the API's reason. Stop on any terminal state and
  surface the status message. See BP-17 for the shared helper.
- [x] **BUG-05 `$null` on the right of comparisons** (`_core.ps1:412`, `slos.ps1:130`). *P2 · S · compatible* **Done** (unreleased): both fixed.
  `$x -eq $null` *filters* when `$x` is an array instead of returning true or false. Write `$null -eq $x`.
- [x] **BUG-06 `Export-DashboardReport` called Pester's `Should` in module code** (`dashboards.ps1:430`). *P1 · S · compatible* **Done** (unreleased): 
  `$export_result.http_status | Should -Be 200` failed with "Should is not recognized" for anyone without Pester
  loaded. It now writes an error when the download isn't HTTP 200. A unit test checks module source has no `| Should -`.

## 2. Tooling and CI

- [x] **BP-01 Add `PSScriptAnalyzerSettings.psd1` at the repo root.** *P1 · S · compatible* **Done** (unreleased): settings file, `.vscode/settings.json` points at it, `Write-Host` in `_build.ps1` and the plaintext SecureString in `new-ContentSession` suppressed with a justification (until BP-25). Result: 0 errors.
  **Why:** one shared definition of "clean", used by VS Code, CI and anyone running `Invoke-ScriptAnalyzer`.
  Exclude `PSUseBOMForUnicodeEncodedFile`: it only matters for Windows PowerShell 5.1, and the module
  is PS7-only. Allow `PSAvoidUsingWriteHost` in `_build.ps1`. Point `.vscode/settings.json`
  (`powershell.scriptAnalysis.settingsPath`) at the file so problems show in the editor.
- [x] **BP-02 GitHub Actions CI.** *P1 · M · compatible* **Done** (unreleased): `.github/workflows/ci.yml` (lint, unit tests, build check; live tests via manual run with secrets `SUMO_ACCESS_ID` / `SUMO_ACCESS_KEY`). Warnings appear as PR annotations but don't fail yet; failing on new warnings in changed files is still to do.
  **Why:** today nothing stops a broken build or failing test reaching the gallery. On every push and PR:
  1. PSScriptAnalyzer: fail on Error. Fail on Warning only for changed files until the backlog is cleared.
  2. `Invoke-Pester ./sumologic-content.Unit.Tests.ps1`.
  3. `./sumo-content-powershell/_build.ps1`, then `git diff --exit-code` to check the committed psm1/psd1 are up to date (BP-07).

  Live tests run in a separate `workflow_dispatch` job that uses AU sandbox secrets.
- [ ] **BP-03 Formatting baseline.** *P2 · S · compatible*
  **Why:** 984 of the 1,103 findings are trailing whitespace. They hide the findings that matter and
  add noise to diffs.
  - Add `.editorconfig` (4-space indent, LF, trim trailing whitespace, final newline).
  - Run `Invoke-Formatter` / trim once, in a **formatting-only commit**.
  - Add that commit's hash to `.git-blame-ignore-revs` so `git blame` skips it.
- [ ] **BP-04 Upgrade Pester and add a config file.** *P2 · S · compatible*
  Pester is at 5.3.3 locally. Pin the latest 5.x. Add a `PesterConfiguration` (for example
  `tests/pester.config.psd1`) for paths, tags, output format (NUnit/JUnit for CI) and optional code coverage.
- [ ] **BP-05 Dev dependency bootstrap.** *P3 · S · compatible*
  Add `tools/bootstrap.ps1`, which installs pinned versions of Pester and PSScriptAnalyzer with `Install-PSResource`.
  **Why:** contributors and CI use the same tool versions.

## 3. Module structure, build and release

- [ ] **BP-06 Stop tracking the `sumologic-content/` staging folder and rework publishing.** *P2 · S · compatible*
  `publish.psm1` copies the psm1/psd1 into `./sumologic-content/`, which is committed to git and is
  stale (it still says 1.0.15). Instead:
  - Rename the script to `publish.ps1`: it's a script, not a module.
  - Build a clean staging folder under `output/`, which is already git-ignored.
  - Default to `-WhatIf` and require `-Confirm:$false` or `-Force` to really publish.
  - `git rm -r --cached sumologic-content/` and add the folder to `.gitignore`.
- [x] **BP-07 Keep the generated psm1 committed, and verify it in CI.** *P2 · S · compatible*
  The README and Dockerfile import straight from the repo, so the psm1 needs to be in git. CI (BP-02)
  rebuilds it and fails if the result differs from the committed copy.
- [ ] **BP-08 Remove `$global:scriptDir`** (`_core.ps1:49`). *P2 · S · compatible*
  **Why:** modules shouldn't create global variables, because they leak into the user's session and
  can collide with other modules. Its only use is the default path in `dashboards.ps1:272`; replace it with
  `$PSScriptRoot` or the current location.
- [ ] **BP-09 Update the API code generator.** *P2 · M · compatible*
  Most functions were generated from `archive/endpoints`. Update the templates so newly generated code
  already follows BP-18 to BP-21. Otherwise every new API brings the old patterns back.
- [ ] **BP-10 Fill in the manifest metadata.** *P3 · S · compatible*
  `LicenseUri`, `ReleaseNotes` (from the CHANGELOG at release; see collectors plan 8a), more `Tags`
  (`SumoLogic`, `API`, `PSEdition_Core`), and `VariablesToExport = @()` instead of `'*'`.
  **Why:** `'*'` exports every module variable to the user's session.
- [ ] **BP-11 Optional: rename the source folder to `sumologic-content/`.** *P3 · M · breaking for dev paths*
  PowerShell expects a module's folder name to match the module name. Today that's only satisfied by the
  staging copy. Affects README, Dockerfile, `profile.ps1` and the test paths. Do it last, or not at all.

## 4. HTTP layer (`invoke-sumo`)

- [ ] **BP-12 Proper errors from `invoke-sumo`.** *P1 · M · compatible part now, breaking part in 2.0*
  **1.x part done** (unreleased): one error record, `ErrorId` `SumoApi.<status>` (FullyQualifiedErrorId
  `SumoApi.404,invoke-sumo`), mapped `Category`, message with method, URI, API code, message and request id,
  `TargetObject` = response. Both Sumo error formats and non-JSON bodies are handled. The 2.0 part remains open.
  **Why:** on HTTP 4xx/5xx it writes up to three separate errors and **returns the raw response
  object**. That object reaches callers mixed in with real results: `Get-Users | ForEach-Object { $_.email }`
  quietly carries on. It's also hard to `try/catch` cleanly.
  - *1.x (compatible):* write **one** structured error record with
    `Write-Error -Exception ... -ErrorId 'SumoApi.<status>' -Category ... -TargetObject $response`.
    It should include the status, the API `code` and `message`, the request id, and the method and path.
    `-ErrorAction Stop` and `try/catch` then work well.
  - *2.0 (breaking):* stop returning the response object on error. Optionally throw by default.
- [x] **BP-13 Retry with backoff for 429 and 5xx.** *P1 · M · compatible* **Done** (unreleased): `invoke-sumo -maxRetries` (default 3, `$SumoRetryPolicy`). 429 is retried for every method; 502/503/504 and network errors only for GET/HEAD/PUT/DELETE/OPTIONS, because a POST may already have been applied. Honours `Retry-After` (seconds or date), otherwise 1/2/4s with jitter, capped at 30s.
  **Why:** Sumo rate-limits each access key (about 4 requests per second). Any bulk script will hit 429.
  Retry inside `invoke-sumo` (honour `Retry-After`, exponential backoff, up to 3 tries) so every function
  benefits. The collectors plan's `_InvokeSumoV1` then only adds the ETag handling. **Overlaps the collectors plan, phase 1.**
- [ ] **BP-14 Replace guess-based unwrapping with explicit `-keyName`.** *P2 · M · compatible, then breaking*
  `invoke-sumo` returns `.data`, `.collector(s)`, `.source(s)` or `.apps` when it finds them. An API
  object that happens to have a `data` property is unwrapped by mistake. Give each function the
  `-keyName` that matches what it gets today (compatible), then remove the guessing in 2.0.
- [ ] **BP-15 `-All` paging for list functions.** *P2 · M · compatible*
  Token-paged (`Get-Users`, `Get-Roles`, `Get-IngestBudgets*`, `Get-OAuth*`, ...) and offset-paged
  (`get-collectors`) list functions return one page, so users write their own loops. Add one shared
  private paging helper and an `-All` switch. **Overlaps the collectors plan, phase 2, for offset paging.**
- [ ] **BP-16 Request timeout.** *P3 · S · compatible*
  Add a `TimeoutSec` setting to the session (default about 100 seconds) and pass it to `Invoke-WebRequest`.
  **Why:** without it a hung connection blocks forever.
- [ ] **BP-17 One shared job-polling helper.** *P2 · M · compatible*
  Five functions have copy-pasted poll loops with string-typed `poll_secs` / `max_tries`. Replace them
  with one private `_WaitSumoJob` (status scriptblock, terminal states, interval, timeout,
  `Write-Progress`). This fixes BUG-04 in one place.

## 5. Function design

- [ ] **BP-18 `-WhatIf` / `-Confirm` on the 84 state-changing functions.** *P1 · L · compatible if done this way*
  **Why:** `New-`, `Set-`, `Remove-`, `Reset-` and `Start-` functions change your Sumo org. `-WhatIf` lets
  you dry-run a script, and `-Confirm` protects destructive calls.
  - Add `[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]` and wrap the
    `invoke-sumo` call in `if ($PSCmdlet.ShouldProcess(...))`.
  - Keep **Medium** in 1.x. `Remove-*` with `ConfirmImpact = 'High'` would start prompting inside
    existing unattended scripts, because the default `$ConfirmPreference` is High. Raise `Remove-*` to High in 2.0.
  - Do one API file per PR. The generator (BP-09) makes this mechanical.
- [ ] **BP-19 Explicit `[CmdletBinding()]` and `[OutputType()]` everywhere.** *P2 · M · compatible*
  Most functions are already "advanced", because a `[parameter()]` attribute turns that on implicitly,
  so `-Verbose` already works. Making it explicit is clearer, and `[OutputType()]` improves tab completion on results.
  The few plain functions (`getQueryString`, `sumotime`, ...) are covered by BP-22.
- [ ] **BP-20 Correct parameter types and validation.** *P2 · M · compatible*
  `limit`, `offset`, `poll_secs` and `max_tries` are `[string]` in about 20 places. `isAdminMode` is a
  `'true'`/`'false'` string. Use `[int]` with `[ValidateRange()]`, and `[bool]` or `[switch]`.
  **Why:** bad input fails early with a clear message instead of reaching the API. PowerShell converts
  the old string values automatically, so existing calls keep working.
- [ ] **BP-21 Pipeline input.** *P2 · M · compatible*
  Add `ValueFromPipelineByPropertyName` to `-id` parameters (and `process {}` blocks) so you can write
  `Get-Users | Where-Object ... | Remove-UserById`. **Why:** it's the most natural way to work with PowerShell.
- [ ] **BP-22 Naming clean-up, with aliases.** *P3 · M · compatible with aliases*
  Includes 20 plural nouns (`Get-Users`, `Get-Dashboards`, ...); lowercase verbs (`get-collectors`,
  `new-folder`); exported helpers with no verb (`getQueryString`, `getArrayIndex`, `batchReplace`,
  `sumotime`, `sumolast`, `epocvalidation`); and version suffixes in names (`Get-IngestBudgetsv2`).
  Add correctly named functions and keep the old names as aliases (`Set-Alias` + `AliasesToExport`),
  so nothing breaks. Helpers that only exist for internal use become `_`-prefixed and private, with a
  deprecation warning on the old name. **Why:** consistent names are easier to find
  (`Get-Command -Noun SumoUser`) and stop the "unapproved verb" warning on import. This has the most
  churn and the least functional value, so do it last.
- [ ] **BP-23 Replace `Write-Host` in `searchjob.ps1`.** *P3 · S · compatible*
  Use `Write-Progress` for progress and `Write-Information` for messages. Callers can then silence or capture them.
- [ ] **BP-24 Remove or implement unused parameters.** *P3 · S · compatible*
  `dashboards.ps1:357,362` (`filepath`, `writefile`) and `New-MultipartContent -HeaderName`.

## 6. Sessions and credentials

- [ ] **BP-25 Credential handling in `new-ContentSession`.** *P2 · M · compatible*
  Add a `-Credential [PSCredential]` parameter set. Accept the access key as `[SecureString]`, and use
  `ConvertTo-SecureString -AsPlainText` only on the environment-variable path. That conversion is
  PSScriptAnalyzer's one Error-level finding. Optionally support `Microsoft.PowerShell.SecretManagement`
  (`-SecretName`), so keys can come from a vault instead of environment variables.
- [ ] **BP-26 Clearer default session.** *P3 · S · compatible*
  Functions default to the last session created, via module scope. Add `Get-SumoSession` and
  `Set-SumoSession`, and give a clear "run new-ContentSession first" error when none exists.
  **Why:** with several sessions open it's easy to run against the wrong org without noticing. Consider
  showing the session name in the `ShouldProcess` message (BP-18).

## 7. Help and docs

- [ ] **BP-27 Comment-based help with examples for every public function.** *P2 · L · compatible*
  168 of 192 functions have no `.EXAMPLE`. Do this alongside BP-18 to BP-21, one file at a time, so
  `Get-Help <cmd> -Examples` is useful. Optionally, later, generate `docs/*.md` from the help with
  PlatyPS (`Microsoft.PowerShell.PlatyPS`), so the docs and the help can't drift apart.
- [ ] **BP-28 README tidy-up.** *P3 · S · compatible*
  - Fix the markdown lint issues: several H1 headings, and code fences without a language.
  - Fill in or remove the empty "included APIs" section.
  - Update the stale TODO list (`oauth.ps1` exists now; `servicewhitelist` was removed).
  - Add a "Development" link to `docs/dev/`.
- [ ] **BP-29 `docs/dev/README.md`** *P3 · S · compatible*
  An index of the dev docs (these plans, the build, the release checklist, how to run each test suite).
  It replaces this list's role as the entry point once there are more documents.

## 8. Tests

- [ ] **BP-30 Live tests shouldn't call `exit`.** *P2 · S · compatible*
  `sumologic-content.Tests.ps1`'s `BeforeAll` calls `exit` when credentials are missing, which ends the
  whole Pester run (and in CI, the host). Throw in `BeforeAll`, which fails that file only, or skip the
  live `Describe` with `-Skip:(-not $env:SUMO_ACCESS_ID)`.
- [ ] **BP-31 Unit tests for every API function.** *P2 · L · compatible*
  Write a table-driven test that calls each function with a mocked `Invoke-WebRequest` and checks the
  method, the URI and the body. Generate the table from the function list so new functions can't be
  missed. **Why:** this guards the mechanical refactors (BP-14, BP-18 to BP-22) against regressions.
- [x] **BP-32 Also test the built module.** **Done:** `_build.ps1` imports the built module in a clean `pwsh` and fails if any public function is missing or a `_` helper leaks; CI runs it. *P2 · S · compatible*
  The unit tests dot-source the `.ps1` files, so they can't catch export or manifest problems like the
  five unexported functions. Add a small test that imports the built psd1 and checks the exported
  commands match the manifest. CI runs it after the build.

---

## Suggested order

| Release | Items | Notes |
| --- | --- | --- |
| **1.1** (with the collector work) | BUG-01 to BUG-05, BP-01, BP-02, BP-03, BP-06, BP-08, BP-13, BP-30, BP-32 | Fixes, tooling and a safety net first. BP-13 is shared with the collectors plan. |
| **1.2** | BP-12 (1.x part), BP-15, BP-17, BP-18, BP-20, BP-21, BP-25 | Per-file refactors. Each API file gets BP-18 to BP-21 and BP-27 in one PR. |
| **1.3** | BP-04, BP-05, BP-07, BP-09, BP-10, BP-14 (compatible part), BP-16, BP-19, BP-22 (aliases), BP-23, BP-24, BP-26 to BP-29, BP-31 | Polish and consistency. |
| **2.0** | BP-12 (no response object on error), BP-14 (remove guessing), BP-18 (`Remove-*` to ConfirmImpact High), BP-11 (optional) | The breaking changes, listed in the CHANGELOG with migration notes. |
