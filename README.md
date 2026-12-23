# sumo-content-powershell
powershell commands for interacting with content ,  folder and other APIs.
For info on apis that exist and swagger definition see: https://api.au.sumologic.com/docs/#section/Getting-Started

# Install from powershell gallery
```
Install-Module -Name sumologic-content
```

## make a new session
Make a new content session. You can save the output of this command to a variable to maintain multiple sessions.

Default env vars for endpoint and credentials.
- SUMO_ACCESS_ID
- SUMO_ACCESS_KEY
- SUMO_DEPLOYMENT

The session is saved as a global variable which subsequent commands will default to sumo_session=$sumo_session

Get a content item by id or path.
```
$sumo_session = new-ContentSession 
```

or multiple sessions:

```
$test = new-ContentSession -endpoint 'au'
$live = new-ContentSession -endpoint 'us2' -accessid $env:accessidlive -accesskey $env:accesskeylive
```
## collector management
List, report on and upgrade collectors, and add or update sources on many collectors at once.
- **New to this? Start with the step-by-step [collector upgrade guide](docs/collector-upgrade-guide.md)**: connecting, finding and filtering collectors, a practice run, upgrading and checking the results.
- All commands and options: [docs/collectors.md](docs/collectors.md).
```
Get-CollectorVersionReport -Summary
Invoke-CollectorUpgrade -ToVersion latest -BatchSize 5 -WhatIf
get-collectors -All | Find-Collector -Name 'web-*' | Add-SourceToCollector -Path ./library/source-hostmetrics.json
```

## running in docker
You can use the pre-compiled docker image (ubuntu 24.04 with PowerShell 7.6 LTS, runs as a non-root user), or build it with `docker build -t sumo-content-powershell .`
To run
```
docker run --env SUMO_DEPLOYMENT=au --env SUMO_ACCESS_ID=$SUMO_ACCESS_ID --env SUMO_ACCESS_KEY=$SUMO_ACCESS_KEY -it rickjury/sumo-content-powershell:latest

$sumo_session = new-ContentSession
get-PersonalFolder
```

# docs
 - [collector-upgrade-guide.md](docs/collector-upgrade-guide.md) - step-by-step guide to upgrading collectors
 - [collectors.md](docs/collectors.md)
 - [connection_and_sessions.md](docs/connection_and_sessions.md)
 - [content.md](docs/content.md)
 - [dashboardreports.md](docs/dashboardreports.md)
 - [dashboards.md](docs/dashboards.md)
 - [extractionrules.md](docs/extractionrules.md)
 - [fields.md](docs/fields.md)
 - [folders.md](docs/folders.md)
 - [healthevents.md](docs/healthevents.md)
 - [hierarchies.md](docs/hierarchies.md)
 - [ingestbudgets.md](docs/ingestbudgets.md)
 - [logsearchestimatedusage.md](docs/logsearchestimatedusage.md)
 - [lookuptables.md](docs/lookuptables.md)
 - [metricsearch.md](docs/metricsearch.md)
 - [monitors.md](docs/monitors.md)
 - [partitions.md](docs/partitions.md)
 - [permissions.md](docs/permissions.md)
 - [roles.md](docs/roles.md)
 - [searchjob.md](docs/searchjob.md)
 - [setup.md](docs/setup.md)
 - [slos.md](docs/slos.md)
 - [sources.md](docs/sources.md)
 - [users.md](docs/users.md)
 - [dev notes and plans](docs/dev)

# examples
see ./examples for example scripts

# library
The [library](./library) folder has json files for many common API formats and examples.

# included APIs
Each API has its own .ps1 file in [sumo-content-powershell](./sumo-content-powershell): access keys, account, apps,
collectors (including upgrades and bulk source changes), connections, content, dashboards, field extraction rules,
fields, folders, health events, hierarchies, ingest budgets, log search estimated usage, lookup tables, metric alert
monitors, metric search, monitors, OAuth clients, partitions, permissions, roles, scheduled views, search jobs, SLOs,
sources and users.

# Build notes
## Build the docker container
to build run
```
docker build -t sumologic-content-powershell:latest .
```

## Starting the container
### windows powershell
```
docker run --env SUMO_DEPLOYMENT=us2 --env SUMO_ACCESS_ID=$Env:SUMO_ACCESS_ID --env SUMO_ACCESS_KEY=$Env:SUMO_
ACCESS_KEY -it sumologic-content-powershell:latest
```

### bash
```
docker run --env SUMO_DEPLOYMENT=au --env SUMO_ACCESS_ID=$SUMO_ACCESS_ID --env SUMO_ACCESS_KEY=$SUMO_ACCESS_KEY -it sumologic-content-powershell:latest
```

## dev setups
You can import the module as below. The only folder you need is the [sumo-content-powershell](./sumo-content-powershell) folder.

```
Import-Module ./sumo-content-powershell/sumologic-content.psd1
```

## dot sourcing
An alternative is to 'dot source' the module code directly for example: 
```
foreach ($f in dir ./sumo-content-powershell/*.ps1) { if ($f.name -inotmatch 'build') {. $f.fullname}  }
```

## Tests
Requires Pester 5 or later (tested with 5.3 and 6.3).
- `Invoke-Pester ./sumologic-content.Unit.Tests.ps1` - offline unit tests, no credentials needed.
- `Invoke-Pester ./sumologic-content.Tests.ps1` - live tests against a Sumo Logic org; needs SUMO_ACCESS_ID and SUMO_ACCESS_KEY.

## Endpoints
This folder contains files with sumo api endpoints and automation to bulk generate api code. This generated code in ./src is the basis for most of the module code.

## module rebuild
- update *.ps1 code in ./sumo-content-powershell as required. Never edit `sumologic-content.psm1` by hand; it is generated.
- (ideally) write some pester tests
- ensure tests pass
- run `./sumo-content-powershell/_build.ps1` (works from any folder). This regenerates the psm1 and the
  `FunctionsToExport` list in the psd1. It does **not** change the version.
- functions whose name starts with `_` are private: other module functions can use them but they are not exported.

## lint and CI
- the analyzer rules are in PSScriptAnalyzerSettings.psd1 (VS Code uses them automatically):
  `Invoke-ScriptAnalyzer -Path ./sumo-content-powershell/_core.ps1 -Settings ./PSScriptAnalyzerSettings.psd1`
- unit tests (offline, no credentials): `Invoke-Pester ./sumologic-content.Unit.Tests.ps1`
- GitHub Actions (.github/workflows/ci.yml) runs the analyzer, the unit tests and a build check on every push. The build check fails if the committed psm1/psd1 don't match a fresh `_build.ps1` run.
- live tests run in CI only when started by hand (Actions > CI > Run workflow > live). They need repository secrets SUMO_ACCESS_ID and SUMO_ACCESS_KEY for the AU sandbox org.
- dev notes and the improvement backlog: [docs/dev](docs/dev)

## releasing
Versions follow [semver](https://semver.org): `Patch` for fixes, `Minor` for new features, `Major` for breaking changes.
- move the `## UNRELEASED` notes in CHANGELOG.md under a new version heading
- `./sumo-content-powershell/_build.ps1 -Bump Minor` (or `-Bump Patch`, `-Version 1.2.3`); `-WhatIf` previews
- commit, `git tag vX.Y.Z`, then publish with publish.psm1

# TODO
write more tests!

missing apis such as:
- archive
- transformationrules
- saml
- tokens
- topology
- passwordpolicy
- dynamicparsing
- serviceallowlist

