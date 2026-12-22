## UNRELEASED

## 1.0.16 (Dec 23 2026) - security and maintenance
- security: new-ContentSession now throws on an invalid endpoint instead of continuing and sending credentials to it. Endpoint validation regex tightened (new Resolve-SumoEndpoint).
- security: -Verbose output from invoke-sumo masks keys, secrets and passwords in headers, request bodies and responses (new Hide-SumoSecrets).
- fix: invoke-sumo content-type check was an assignment, so custom content-type headers were overwritten.
- fix: invoke-sumo throws when no valid session is supplied (previously used `break`, which could silently exit callers' scripts or loops).
- deployment shortcuts: added ch, jp, kr and us1; 'jap' kept as an alias for jp.
- manifest declares PowerShellVersion 7.0 / Core edition.
- publish.psm1 uses Publish-PSResource (PSResourceGet).
- Dockerfile: ubuntu:24.04 with pinned, SHA256-verified PowerShell 7.6.11 LTS from the official GitHub release (the mcr.microsoft.com image was amd64-only and shipped 7.5.0). Native amd64 and arm64 builds, runs as a non-root user, OS packages upgraded at build time, added .dockerignore; fixed profile import path.
- removed empty servicewhitelist.ps1 (API is now serviceAllowlist).
- tests: added offline unit tests (sumologic-content.Unit.Tests.ps1); fixed usage forecast tests that passed without running.
- tests: date tests no longer hard-code the NZ timezone, so they pass in UTC containers/CI.
- terraform test config: SumoLogic provider 2.3.0 -> ~> 3.5 (validated and planned with 3.5.2), removed deprecated interpolation syntax.

## 1.0.13 (Sep  22 2022)
refactor get-FolderContent to get-folderGlobalContent
improved docs around admin recommended folder usage.

## 1.1.15 (Jun 21 2024)
added some examples from the Account usge api
