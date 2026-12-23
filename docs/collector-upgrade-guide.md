# Upgrading Sumo Logic collectors: a step-by-step guide

This guide shows you how to:

1. connect to your Sumo Logic account
2. find your collectors and see which versions they run
3. find the ones that need an upgrade
4. do a practice run that changes nothing
5. upgrade a few collectors first, then the rest
6. check that it worked

You don't need to know PowerShell already. Every command is given in full, and you can copy and paste it.
Commands go into a PowerShell window, one at a time, unless the guide says otherwise.

> Lines that start with `#` are comments. PowerShell ignores them, so you can paste them as well.

---

## Before you start

### What you need

- **PowerShell 7 or later.** On Windows this is "PowerShell 7" (the program is called `pwsh`), not the
  older blue "Windows PowerShell". Download it from <https://aka.ms/powershell>. Mac and Linux are supported too.
- **A Sumo Logic access ID and access key** for a user whose role can manage collectors
  (the **Manage Collectors** capability). In Sumo Logic, go to **Administration > Security > Access Keys**.
- **Your deployment code**, the part of your Sumo Logic web address after `service.`. For example
  `https://service.au.sumologic.com` is `au`. If your address is just `https://service.sumologic.com`, use `us1`.

### Install the module (one time only)

Open PowerShell 7 and run:

```powershell
Install-Module -Name sumologic-content -Scope CurrentUser
```

If it asks whether you trust the repository, answer `Y`. You need version 1.1.0 or later. To update an older copy:

```powershell
Update-Module -Name sumologic-content
```

### Connect to your account (each time you open PowerShell)

Replace the three values in quotes with your own:

```powershell
Import-Module sumologic-content
$env:SUMO_ACCESS_ID  = 'your-access-id'
$env:SUMO_ACCESS_KEY = 'your-access-key'
new-ContentSession -endpoint 'au'
```

If the details are correct, PowerShell prints a few lines about the session (Endpoint, Name, and so on).
If you get an error, check the access ID, the key and the deployment code.

> Keep your access key secret. Don't paste it into emails, tickets or shared documents.

---

## Step 1: look at your collectors

### All collectors

```powershell
get-collectors -All
```

This lists every collector with all of its details, which is a lot of text. The rest of this guide
shows how to cut it down to what you need.

### Count them

```powershell
@(get-collectors -All).Count
```

### Only installed collectors

Collectors come in two kinds. **Installed** collectors are software running on your own servers; these are
the ones that get upgraded. **Hosted** collectors run inside Sumo Logic and have no version to upgrade.

```powershell
get-collectors -All -Filter installed
```

The `-Filter` option can also be `hosted`, `alive` (online) or `dead` (offline).

### Show the details as a table

Add `| Format-Table` and choose the columns you want to see. The `|` character (the "pipe") passes the
result of one command into the next one.

```powershell
get-collectors -All -Filter installed | Format-Table name, collectorVersion, alive, osName
```

Example output:

```text
name        collectorVersion alive osName
----        ---------------- ----- ------
web-01      19.541-5          True Linux
web-02      19.525-63         True Linux
db-01       19.525-63         True Windows Server 2022
old-box     19.418-7         False Linux
```

### The easier way: the version report

`Get-CollectorVersionReport` does the same thing in one command and shows the useful columns, including when
each collector was last online:

```powershell
Get-CollectorVersionReport | Format-Table
```

```text
Name    Id        Version   Category SourceSyncMode Alive LastSeenAlive        OsName
----    --        -------   -------- -------------- ----- -------------        ------
web-01  135992799 19.541-5  prod/web UI              True 23/12/2026 1:36:06   Linux
web-02  135993021 19.525-63 prod/web UI              True 23/12/2026 1:38:15   Linux
db-01   135993028 19.525-63 prod/db  Json            True 23/12/2026 1:38:17   Windows Server 2022
old-box 135993072 19.418-7  test     UI             False 02/11/2026 22:10:41  Linux
```

(`LastSeenAlive` is in UTC.)

### A summary: how many collectors run each version

```powershell
Get-CollectorVersionReport -Summary
```

```text
Version   Count Alive Offline IsLatest
-------   ----- ----- ------- --------
19.541-5      1     1       0     True
19.525-63     2     2       0    False
19.418-7      1     0       1    False
```

`IsLatest` shows which version is the newest one available. Any row where it says `False` is a version
that can be upgraded.

---

## Step 2: filtering, the commands you'll use most

You'll often want just some of your collectors, for example only the online ones or only one version.
`Find-Collector` does this. Put it after a `|` and give it one or more conditions. When you give more than
one condition, a collector has to meet **all** of them.

### By status

```powershell
# online collectors only
get-collectors -All -Filter installed | Find-Collector -Alive $true

# offline collectors only
get-collectors -All -Filter installed | Find-Collector -Alive $false
```

### By version

```powershell
# collectors on exactly this version
get-collectors -All | Find-Collector -Version '19.525-63'

# any 19.525 version: * matches anything
get-collectors -All | Find-Collector -Version '19.525*'

# collectors NOT on the latest version
$latest = Get-CollectorLatestVersion
get-collectors -All -Filter installed | Where-Object collectorVersion -ne $latest
```

### By name or category

`*` works as a wildcard here too.

```powershell
# names starting with web-
get-collectors -All | Find-Collector -Name 'web-*'

# two name patterns: matches either
get-collectors -All | Find-Collector -Name 'web-*', 'app-*'

# by the collector's category
get-collectors -All | Find-Collector -Category 'prod/*'
```

### By operating system

```powershell
get-collectors -All -Filter installed | Find-Collector -FilterScript { $_.osName -like 'Windows*' }
```

### Combining conditions

```powershell
# online Linux collectors named web-*, still on 19.525
get-collectors -All -Filter installed |
    Find-Collector -Name 'web-*' -Alive $true -Version '19.525*' -FilterScript { $_.osName -eq 'Linux' }
```

> A command can run over several lines if each line except the last ends with `|`. Paste all the lines together.

### Collectors not seen for a while

The version report shows dates, which makes this easy:

```powershell
# not seen in the last 7 days
Get-CollectorVersionReport | Where-Object LastSeenAlive -lt (Get-Date).ToUniversalTime().AddDays(-7)
```

Or use the built-in offline list (1 to 100 days):

```powershell
get-offlineCollectors -All -AliveBeforeDays 7 | Format-Table name, collectorVersion, osName
```

### Other useful commands with your results

```powershell
# how many?
@(get-collectors -All | Find-Collector -Version '19.525*').Count

# sort by name
Get-CollectorVersionReport | Sort-Object Name | Format-Table

# count per operating system
Get-CollectorVersionReport | Group-Object OsName | Select-Object Name, Count

# keep the result so you don't have to fetch it again
$web = get-collectors -All | Find-Collector -Name 'web-*'
$web | Format-Table name, collectorVersion, alive
```

### Saving results to a spreadsheet (CSV)

Wherever this guide uses `| Format-Table` to show results on screen, you can use `| Export-Csv` instead to
save them to a file. CSV files open in Excel, Numbers or Google Sheets. They're handy for sharing, for
sorting and filtering in a spreadsheet, or for attaching to a change ticket.

The file is saved in the folder PowerShell is currently in (`./` means "this folder"). Run `Get-Location`
to see which folder that is, or give a full path such as `C:\Temp\collectors.csv`.

**The easiest option is the version report**, because its columns are already tidy:

```powershell
# every installed collector
Get-CollectorVersionReport | Export-Csv -Path ./collectors.csv -NoTypeInformation

# the summary: one row per version
Get-CollectorVersionReport -Summary | Export-Csv -Path ./collector-versions.csv -NoTypeInformation
```

The file looks like this when opened:

```text
"Name","Id","Version","Category","SourceSyncMode","Alive","LastSeenAlive","OsName"
"web-01","135992799","19.541-5","prod/web","UI","True","23/12/2026 1:36:06 AM","Linux"
"web-02","135993021","19.525-63","prod/web","UI","True","23/12/2026 1:38:15 AM","Linux"
```

**Filtered results work the same way.** Put any filter from this step in front:

```powershell
# offline collectors
get-collectors -All -Filter installed | Find-Collector -Alive $false | Get-CollectorVersionReport |
    Export-Csv -Path ./offline-collectors.csv -NoTypeInformation

# collectors not on the latest version
$latest = Get-CollectorLatestVersion
Get-CollectorVersionReport | Where-Object Version -ne $latest |
    Export-Csv -Path ./collectors-to-upgrade.csv -NoTypeInformation

# Windows collectors named web-*
get-collectors -All | Find-Collector -Name 'web-*' -FilterScript { $_.osName -like 'Windows*' } |
    Get-CollectorVersionReport | Export-Csv -Path ./web-windows.csv -NoTypeInformation
```

**When you use `get-collectors` directly, choose the columns with `Select-Object`.** Exported as they are,
`get-collectors` results include columns that don't fit in a spreadsheet: `links` shows as
`System.Object[]`, and `lastSeenAlive` is a large number rather than a date.

```powershell
get-collectors -All -Filter installed | Find-Collector -Version '19.525*' |
    Select-Object name, id, collectorVersion, alive, osName, category |
    Export-Csv -Path ./collectors-19.525.csv -NoTypeInformation
```

Other tips:

- `-NoTypeInformation` keeps a technical first line out of the file. PowerShell 7 leaves it out anyway,
  but it does no harm.
- Export-Csv replaces a file that already exists. Add `-Append` to add rows to it instead, or use a new
  file name each time, for example with today's date:

  ```powershell
  Get-CollectorVersionReport | Export-Csv -Path "./collectors-$(Get-Date -Format yyyy-MM-dd).csv" -NoTypeInformation
  ```

- To open the file straight away: `Invoke-Item ./collectors.csv` on Windows, or `open ./collectors.csv` on a Mac.
- If a command finds nothing, the file is created empty.

---

## Step 3: which collectors can be upgraded now?

```powershell
# the newest version available
Get-CollectorLatestVersion

# the collectors Sumo Logic says can be upgraded to it right now
Get-UpgradableCollector -ToVersion latest | Format-Table name, collectorVersion, osName

# the same list saved to a CSV file
Get-UpgradableCollector -ToVersion latest | Get-CollectorVersionReport |
    Export-Csv -Path ./upgradable-collectors.csv -NoTypeInformation
```

A collector is **not** in this list if:

- it is **already on the latest version**
- it is **offline**. Upgrades are delivered to a running collector, so it has to be online.
- it is **already being upgraded**
- it is a **hosted** collector (these have no version)

If you expected a collector to be in the list and it isn't, check that it is online:

```powershell
get-collectorByName -Name 'db-01' | Format-List name, alive, collectorVersion
```

---

## Step 4: practice run (changes nothing)

Add `-WhatIf` to any upgrade command and it only *reports* what it would do:

```powershell
Invoke-CollectorUpgrade -ToVersion latest -WhatIf | Format-Table Name, FromVersion, ToVersion, Status, Message
```

```text
What if: Performing the operation "Upgrade to 19.541-5 in 1 batch(es) of up to 10" on target "2 collector(s)".

Name   FromVersion ToVersion Status Message
----   ----------- --------- ------ -------
web-02 19.525-63   19.541-5  WhatIf would upgrade from 19.525-63 to 19.541-5
db-01  19.525-63   19.541-5  WhatIf would upgrade from 19.525-63 to 19.541-5
```

You can do the same for any group you picked in step 2. Collectors that can't be upgraded are listed with
the reason:

```powershell
get-collectors -All -Filter installed | Invoke-CollectorUpgrade -ToVersion latest -WhatIf |
    Format-Table Name, FromVersion, Status, Message
```

```text
Name    FromVersion Status  Message
----    ----------- ------  -------
web-01  19.541-5    Skipped already at version 19.541-5
old-box 19.418-7    Skipped not upgradable to 19.541-5 (offline, hosted, already upgrading, or not eligible)
web-02  19.525-63   WhatIf  would upgrade from 19.525-63 to 19.541-5
db-01   19.525-63   WhatIf  would upgrade from 19.525-63 to 19.541-5
```

To save the plan to a CSV file, for example to get it approved before the real upgrade:

```powershell
get-collectors -All -Filter installed | Invoke-CollectorUpgrade -ToVersion latest -WhatIf |
    Export-Csv -Path ./upgrade-plan.csv -NoTypeInformation
```

---

## Step 5: upgrade a few first, then the rest

Start with a small group of collectors that matter least, for example test servers or one or two web
servers. If those go well, do the rest.

### 5a. Pick and upgrade a first small group

```powershell
# 1. choose the first group, and check it is the one you want
$first = Get-UpgradableCollector -ToVersion latest | Find-Collector -Name 'web-02'
$first | Format-Table name, collectorVersion

# 2. upgrade them, keeping the results in $results1
$results1 = $first | Invoke-CollectorUpgrade -ToVersion latest
```

PowerShell asks you to confirm before anything changes:

```text
Are you sure you want to perform this action?
Performing the operation "Upgrade to 19.541-5 in 1 batch(es) of up to 10" on target "1 collector(s)".
[Y] Yes  [A] Yes to All  [N] No  [L] No to All  [S] Suspend  [?] Help (default is "Y"):
```

Type `Y` and press Enter. A progress bar appears while it works.

**What happens next:** each collector downloads the new version and restarts, and there is a short pause in
collection while it does. The command checks each collector's progress every 10 seconds until every one
has finished. **This can take a while: about 10 minutes for one collector is normal.** Sometimes Sumo Logic
upgrades in two steps through a version in between (for example 19.525-63 to 19.533-5 to 19.541-5). If you
look at the collector during the upgrade you may see that version in between. That's expected; the command
keeps waiting until it reaches the final version.

### 5b. Check the first group

```powershell
$results1 | Format-Table Name, FromVersion, ToVersion, Status, Message
```

```text
Name   FromVersion ToVersion Status  Message
----   ----------- --------- ------  -------
web-02 19.525-63   19.541-5  Success
```

Every row should say `Success`. If any don't, see [Something went wrong?](#something-went-wrong) before
going further.

### 5c. Upgrade the rest

```powershell
$results2 = Invoke-CollectorUpgrade -ToVersion latest -BatchSize 10
```

With no list given, it upgrades every collector that can be upgraded. It works through them **10 at a time**
(change that with `-BatchSize`), and waits for each group of 10 to finish before starting the next one.
**If anything in a group fails, it stops** and doesn't start the remaining groups. Those collectors are listed
as `Skipped`, so one problem doesn't spread to all your collectors.

To upgrade only one group, put a filter in front, as in step 2:

```powershell
$results2 = get-collectors -All | Find-Collector -Category 'prod/*' | Invoke-CollectorUpgrade -ToVersion latest
```

### 5d. Keep a record

Save the results to a CSV file you can open in Excel or attach to a change ticket:

```powershell
@($results1) + @($results2) | Export-Csv -Path ./collector-upgrade-results.csv -NoTypeInformation
```

---

## Step 6: check that it worked

### 1. The summary should show your collectors on the latest version

```powershell
Get-CollectorVersionReport -Summary
```

```text
Version   Count Alive Offline IsLatest
-------   ----- ----- ------- --------
19.541-5      3     3       0     True
19.418-7      1     0       1    False
```

Online collectors should now all be on the version marked `IsLatest = True`. Offline collectors are
left as they were; upgrade them once they're back online.

To keep a before-and-after record, save the report again now. Compare it with the `collectors.csv` you
saved in step 2:

```powershell
Get-CollectorVersionReport | Export-Csv -Path ./collectors-after-upgrade.csv -NoTypeInformation
```

### 2. Nothing left to upgrade

```powershell
Get-UpgradableCollector -ToVersion latest
```

If this prints nothing, every online collector is up to date.

### 3. The collectors are back online

```powershell
Get-CollectorVersionReport | Where-Object { -not $_.Alive } | Format-Table Name, Version, LastSeenAlive
```

This lists any collector that is offline. Collectors that were online before the upgrade should not be in
this list. Give them a few minutes after the upgrade to reconnect.

### 4. Results summary

```powershell
@($results1) + @($results2) | Group-Object Status | Select-Object Name, Count
```

```text
Name    Count
----    -----
Success     2
Skipped     2
```

`Skipped` here is fine if those collectors were already up to date or offline (the `Message` column says which).

### 5. In the Sumo Logic web app

Go to **Manage Data > Collection**. The **Version** column shows each collector's version, and the status
icon shows whether it is online.

---

## Something went wrong?

### What each status means

| Status | Meaning | What to do |
| --- | --- | --- |
| Success | Upgraded | Nothing |
| Skipped | Not attempted; the `Message` column says why | Usually nothing (already up to date, offline, or held back because an earlier group failed) |
| Failed | Sumo Logic reported that the upgrade failed | Read `Message`. Check the collector is online and has disk space, then try that collector again |
| TimedOut | Didn't finish within 30 minutes | Check it in the web app; it may still finish. Try again with `-TimeoutMinutes 60` |
| Unresponsive | Its progress couldn't be checked 3 times in a row | Usually a temporary network or API problem. Check the collector's version, then try again |
| NotFound | No collector with that name or id | Check the name |
| WhatIf | Practice run only | Run again without `-WhatIf` to do it for real |

### Show only the problems

```powershell
$results2 | Where-Object Status -notin 'Success', 'Skipped' | Format-Table Name, Status, Message -Wrap
```

### Try one collector again

```powershell
get-collectorByName -Name 'db-01' | Invoke-CollectorUpgrade -ToVersion latest
```

### Go back to an earlier version

Upgrades can also go backwards. List the versions available, then choose one:

```powershell
Get-CollectorUpgradeTarget | Format-Table
get-collectorByName -Name 'db-01' | Invoke-CollectorUpgrade -ToVersion '19.525-63'
```

### Common errors

| You see | Cause |
| --- | --- |
| `accessid and accesskey are required` | `SUMO_ACCESS_ID` / `SUMO_ACCESS_KEY` aren't set in this window. Run the [connect](#connect-to-your-account-each-time-you-open-powershell) commands again |
| `not connected to Sumo Logic` | You haven't connected in this window. Run `new-ContentSession -endpoint 'au'` (with your deployment code) |
| `... returned 401` | Wrong access ID or key, or the wrong deployment code |
| `... returned 403` | Your role doesn't have the Manage Collectors capability |
| `The term 'Invoke-CollectorUpgrade' is not recognized` | The module isn't loaded or is older than 1.1.0. Run `Import-Module sumologic-content`, or `Update-Module sumologic-content` |

---

## Quick reference

```powershell
# connect
Import-Module sumologic-content
$env:SUMO_ACCESS_ID = '...'; $env:SUMO_ACCESS_KEY = '...'
new-ContentSession -endpoint 'au'

# look
Get-CollectorVersionReport -Summary
Get-CollectorVersionReport | Format-Table
Get-UpgradableCollector -ToVersion latest | Format-Table name, collectorVersion

# practice run
Invoke-CollectorUpgrade -ToVersion latest -WhatIf | Format-Table Name, FromVersion, Status, Message

# first group, then the rest
$results1 = Get-UpgradableCollector -ToVersion latest | Find-Collector -Name 'web-02' | Invoke-CollectorUpgrade -ToVersion latest
$results2 = Invoke-CollectorUpgrade -ToVersion latest

# check
@($results1) + @($results2) | Format-Table Name, FromVersion, ToVersion, Status, Message
Get-CollectorVersionReport -Summary
Get-UpgradableCollector -ToVersion latest
```

For every collector command and option, see [collectors.md](collectors.md).
