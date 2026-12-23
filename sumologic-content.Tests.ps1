#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }


BeforeAll {

    if ($env:SUMO_ACCESS_ID -notmatch '[a-zA-Z0-9]{14}') { write-error "SUMO_ACCESS_ID is not set"; exit }
    if ($env:SUMO_ACCESS_KEY -notmatch '[a-zA-Z0-9]{64}') { write-error "SUMO_ACCESS_KEY is not set"; exit }
    $endpoint = 'https://api.au.sumologic.com'
    
    foreach ($f in Get-ChildItem ./sumo-content-powershell/*.ps1) { if ($f.name -inotmatch 'build') {. $f.fullname}  }

    $sumo = new-ContentSession -endpoint $endpoint    
    $sumo_admin = new-ContentSession -endpoint $endpoint  -isadminmode 'true'

    $resource = @{}

    foreach ($f in Get-ChildItem ./library/*.json ) {
        $json = Get-Content -Path "$($f.FullName)" 
        $name = $f.Name -replace "\.json",""
        $resource["$name"] = $json | convertfrom-json -depth 100
    }

}

Describe "sumo-content-apis-tests" {

    Context "environment" -Tag "env" {

        It "endpoint format" {
            $endpoint | Should -Match 'https:..[^ ]+.sumologic.com'
        }

    }

    Context "connection" -Tag "connection" {

        It "endpoint"  {
            $sumo.endpoint | Should -Be $endpoint
        }

        It "deployment shortcut 'au' resolves to the same endpoint"  {
            (new-ContentSession -endpoint 'au').endpoint | Should -Be $endpoint
        }

        It "websession"  {
            $sumo.WebSession.gettype().name | Should -Be 'WebRequestSession'
        }

        It "websesssion has valid personal folder property" {
            $sumo.PersonalFolderId | Should -Match '^[0-9A-F]{16}$'
        }
    }

    Context "core" -Tag "core" {

        It "invoke-sumo returns response object with 404 status code for invalid request" {
            ( invoke-sumo -path "dashboards/abc" -session $sumo_session -ErrorAction SilentlyContinue).StatusCode | Should -Be 404
        }
    }

    Context "functions" -tag "functions" {

        It "getquerystring returns urlencoded string"  {
            getQueryString @{ 'a' = 'b'; 'c' = 'a b c ' } | Should -Be 'a=b&c=a+b+c+'
        }

        It "copy-proppy returns cloned object with replace text in category property" -Tag 'unit' {
            (copy-proppy -to $resource['source'] -replace_props @('category') -replace_pattern 'test' -with 'prod').category | Should -Be 'prod/labs/default'
        }

        It "source2 property returns cloned 'to' object with copied name property from 'from'" -Tag "unit" {
            
            (copy-proppy -from $resource['source'] -to $resource['source2'] -props @("name") ).name | Should -Be $resource['source'].name
        }

        It "convertSumoDecimalContentIdToHexId converts decimal to 16 digit hex string" -Tag "unit" {
            convertSumoDecimalContentIdToHexId -id 14487342 | Should -Be '0000000000DD0F2E'
        }
    }

    Context "folders" -tag "folders" {


        It "get-PersonalFolder"  {
            (get-personalfolder).name | Should -Match 'Personal|[rR]ick'
        }

        It "get-folderGlobalContent global defaults to global"  {
            ((get-folderGlobalContent) | where {$_.name -match 'Personal|[rR]ick'}).count | Should -BeGreaterOrEqual 1

        }

        It "get-folderGlobalContent global defaults to global"  {
            (get-folderGlobalContent -type global)[0].itemType | Should -Be 'Folder'
            ((get-folderGlobalContent -type global -sumo_session $sumo ) | where {$_.name -match 'Personal|[rR]ick'}).count  | Should -BeGreaterOrEqual 1

        }

        It "get-folderGlobalContent adminRecommended returns adminRecommended"  {
            $f = get-folder -id (get-PersonalFolder -sumo_session $sumo).id
            $f.id| Should -Match '[A-F0-9]{16}'
            $f.itemType | Should -Be 'Folder'
        }

    }

    Context "content" -tag "content" {

        It "get-contentpath returns path for personalfolder"  {
            get-contentpath -id (get-personalfolder)[0].id | Should -match '/library/Users/.+'
        }
    }


    Context "collectors" -tag "collectors" {

        It "get-collectorByName -Name 'test' returns test collector"  {
            (get-collectorByName -Name 'test' ).name | Should -Be 'test'
        }

        It "get-collectors -All returns at least the first page" {
            @(get-collectors -All).Count | Should -BeGreaterOrEqual @(get-collectors).Count
        }

        It "Find-Collector -Name 'test' finds the test collector once" {
            $r = @(get-collectors -All | Find-Collector -Name 'test')
            $r.Count | Should -Be 1
            $r[0].name | Should -Be 'test'
        }

        It "Get-CollectorLatestVersion is the highest version marked latest" {
            $latest = @(Get-CollectorUpgradeTarget | Where-Object latest)
            $latest.Count | Should -BeGreaterOrEqual 1
            Get-CollectorLatestVersion | Should -BeIn $latest.version
        }

        It "Get-CollectorVersionReport -Summary totals equal the installed count" {
            $installed = @(get-collectors -All -Filter installed | Find-Collector -CollectorType Installable)
            (Get-CollectorVersionReport -Summary | Measure-Object Count -Sum).Sum | Should -Be $installed.Count
        }

        It "get-offlineCollectors -AliveBeforeDays 100 runs without error" {
            { get-offlineCollectors -All -AliveBeforeDays 100 -ErrorAction Stop } | Should -Not -Throw
        }

        It "Remove-OfflineCollectors -WhatIf deletes nothing" {
            # never run for real: it is account wide
            $before = @(get-offlineCollectors -All -AliveBeforeDays 1).Count
            $r = @(Remove-OfflineCollectors -AliveBeforeDays 1 -WhatIf)
            $r.Count | Should -Be $before
            @($r | Where-Object Status -ne 'WhatIf').Count | Should -Be 0
            @(get-offlineCollectors -All -AliveBeforeDays 1).Count | Should -Be $before
        }
    }

    Context "collector create, update, sources and delete" -tag "collectors", "sources" {
        BeforeAll {
            $script:pesterName = "pester-$([guid]::NewGuid())"
            $script:hc = New-HostedCollector -Name $script:pesterName -Category 'pester/create'
        }
        AfterAll {
            # clean up even when an assertion failed
            if ($script:hc) { $null = Remove-Collector -Id $script:hc.id -Force -ErrorAction SilentlyContinue }
        }

        It "New-HostedCollector creates a hosted collector" {
            $script:hc.name | Should -Be $script:pesterName
            $script:hc.collectorType | Should -Be 'Hosted'
        }

        It "Set-Collector changes its category (ETag / If-Match)" {
            $c = get-collectorById -id $script:hc.id
            $c.category = 'pester/updated'
            (Set-Collector -Id $script:hc.id -Body $c).category | Should -Be 'pester/updated'
            (get-collectorById -id $script:hc.id).category | Should -Be 'pester/updated'
        }

        It "New-Source adds an HTTP source" {
            $script:src = New-Source -CollectorId $script:hc.id -Body @{ sourceType = 'HTTP'; name = $script:pesterName; category = 'pester/source' }
            $script:src.id | Should -Not -BeNullOrEmpty
            $script:src.sourceType | Should -Be 'HTTP'
        }

        It "Update-SourceOnCollector changes the source category" {
            $def = get-sourceById -id $script:hc.id -sourceid $script:src.id
            $def.category = 'pester/source-updated'
            $r = $script:hc | Update-SourceOnCollector -SourceName $script:pesterName -Body $def -Force
            $r.Status | Should -Be 'Success'
            $r.SourceId | Should -Be $script:src.id
        }

        It "Get-CollectorSource sees the change" {
            $r = @($script:hc | Get-CollectorSource)
            ($r | Where-Object SourceId -eq $script:src.id).Category | Should -Be 'pester/source-updated'
        }

        It "Add-SourceToCollector skips a source name that already exists" {
            ($script:hc | Add-SourceToCollector -Body @{ sourceType = 'HTTP'; name = $script:pesterName } -Force).Status | Should -Be 'Skipped'
        }

        It "Remove-Source removes it" {
            Remove-Source -CollectorId $script:hc.id -SourceId $script:src.id -Force -ErrorAction Stop
            @($script:hc | Get-CollectorSource).Count | Should -Be 0
        }

        It "Remove-Collector deletes the collector" {
            (Remove-Collector -Id $script:hc.id -Name $script:hc.name -Force).Status | Should -Be 'Success'
            $script:hc = $null
        }
    }

    Context "collector upgrades" -tag "collectors", "upgrade" {
        # needs an installed, alive collector that is not at the latest version. Upgrades it for real.
        BeforeAll {
            $script:latestVersion = Get-CollectorLatestVersion
            $script:upTarget = @(Get-UpgradableCollector -ToVersion $script:latestVersion) | Select-Object -First 1
        }

        It "Invoke-CollectorUpgrade -WhatIf changes nothing" {
            if (-not $script:upTarget) { Set-ItResult -Skipped -Because 'no collector is upgradable to the latest version'; return }
            $r = $script:upTarget | Invoke-CollectorUpgrade -ToVersion latest -WhatIf
            $r.Status | Should -Be 'WhatIf'
            (get-collectorById -id $script:upTarget.id).collectorVersion | Should -Be $script:upTarget.collectorVersion
        }

        It "Invoke-CollectorUpgrade upgrades one collector to latest" {
            if (-not $script:upTarget) { Set-ItResult -Skipped -Because 'no collector is upgradable to the latest version'; return }
            $r = $script:upTarget | Invoke-CollectorUpgrade -ToVersion latest -Force -PollSeconds 15 -TimeoutMinutes 20
            $r.FromVersion | Should -Be $script:upTarget.collectorVersion
            $r.ToVersion | Should -Be $script:latestVersion
            $r.Status | Should -Be 'Success' -Because $r.Message
            (get-collectorById -id $script:upTarget.id).collectorVersion | Should -Be $script:latestVersion
        }
    }

    Context "sources" -tag "sources" {
        It "get-sources by id returns list of sources" -tag "sources" {
            (get-sources -id (get-collectorByName -Name 'test' ).id)[0].sourceType | Should -Be 'HTTP'
        }
    }

    Context "dashboards" -tag "dashboards" {

        It "get-dashboards limit 1 returns 1 dashboard" {
            $dashboards=get-dashboards -limit 1
            $dashboards.Count | Should -Be 1
        }

        It "return clone of 'to' dashboard copying properties from 'from' object"  {
            $d1 = $resource['dashboard']
            $d1.title = 'old'
            $d2 = $resource['dashboard']
            
            (copy-proppy -from $d1 -to $d2 -props @('title') ).title | Should -match 'old'
        }

        It "return clone of 'to' dashboard copying title from 'from' object, and replace a string"  {
            $d1 = $resource['dashboard']
            $d1.title = 'A BB C'
            $d2 = $resource['dashboard']
            
            (copy-proppy -from $d1 -to $d2 -props @('title') -replace_props @('title') -replace_pattern 'BB' -with 'XX' ).title | Should -match 'A XX C'
        }

        It "return clone of 'to' dashboard copying title from 'from' object, and replace a string using text mode"  {
            $d1 = $resource['dashboard']
            $d1.title = 'A B|B C'
            $d2 = $resource['dashboard']
            
            (copy-proppy -from $d1 -to $d2 -props @('title') -replace_props @('title') -replace_pattern 'B|B' -with 'XX' -replace_mode 'text' ).title | Should -match 'A XX C'
        }

        It "return clone of 'to' dashboard copying title from 'from' object, and replace a string using text mode"  {
            $d1 = $resource['dashboard']
            $d1.title = 'A B|B C'
            $d2 = $resource['dashboard']
            
            (copy-proppy -from $d1 -to $d2 -props @('title') -replace_props @('title') -replace_pattern 'B|B' -with 'XX' -replace_mode 'text' ).title | Should -match 'A XX C'
        }

        It "return clone of 'to' dashboard by replace panels object query in JSON mode"  {
            $d1 = $resource['dashboardapi-exported']
            (copy-proppy -to $d1 -replace_props @('panels') -replace_pattern 'latitude' -with 'XX' ).panels[0].queries.queryString | Should -Be 'ip ip_address=* | count by ip_address | lookup XX, longitude, country_name from geo://location on ip=ip_address'
        }
    }

    Context "searchjob" -tag "searchjob" {

        # date strings are interpreted as local time, so expected values are derived from the local timezone
        # (e.g. 1617582360000 in NZ, 1617625560000 in UTC)
        It "get-epochDate -epochDate '04/05/2021 12:26:00' -format 'MM/dd/yyyy HH:mm:ss' returns local epoch ms"  {
            $expected = ([DateTimeOffset][datetime]::ParseExact('04/05/2021 12:26:00', 'MM/dd/yyyy HH:mm:ss', $null)).ToUnixTimeMilliseconds()
            get-epochDate -epochDate '04/05/2021 12:26:00'  -format 'MM/dd/yyyy HH:mm:ss'| Should -Be $expected
        }

        It "get-epochDate retuns ms same as get-date to utc epoch" {
           get-epochDate | Should -Be (([int][double]::Parse((Get-Date (get-date).touniversaltime() -UFormat %s))) * 1000)
           
        }

        It "get-epochDate -epochDate '04/05/2021 12:26:00' auto returns local epoch ms"  {
            $expected = ([DateTimeOffset][datetime]::ParseExact('04/05/2021 12:26:00', 'MM/dd/yyyy HH:mm:ss', $null)).ToUnixTimeMilliseconds()
            get-epochDate -epochDate '04/05/2021 12:26:00' -format 'auto' | Should -Be $expected
        }

        It "get-DateStringFromEpoch  -epoch 1620176608000 returns local time string (05/05/2021 13:03:28 in NZ)" {
            $expected = [DateTimeOffset]::FromUnixTimeMilliseconds(1620176608000).LocalDateTime.ToString('MM/dd/yyyy HH:mm:ss', [cultureinfo]::InvariantCulture)
            get-DateStringFromEpoch  -epoch 1620176608000 | Should -Be $expected
        }

        It "get-epochDate and get-DateStringFromEpoch round trip" {
            get-DateStringFromEpoch -epoch (get-epochDate -epochDate '04/05/2021 12:26:00' -format 'MM/dd/yyyy HH:mm:ss') | Should -Be '04/05/2021 12:26:00'
        }

        It "get-timeslices returns valid timeslice array" {
            $sample = '[{"start":1617537600000,"startString":"04/05/2021 00:00:00","intervalms":3600000,"end":1617541200000,"endString":"04/05/2021 01:00:00"},{"start":1617541200000,"startString":"04/05/2021 01:00:00","intervalms":3600000,"end":1617544800000,"endString":"04/05/2021 02:00:00"}]' | ConvertFrom-Json
            $ts = (get-timeslices -start '04/05/2021 00:00:00' -end '04/05/2021 02:00:00' | convertto-json | ConvertFrom-Json ) 
            (Compare-Object -ReferenceObject $sample -DifferenceObject $ts ).count  | Should -Be 0

        }
    }

    Context "heirarchies" -tag "hierarchies" {
        It "get awso name should be 'AWS Observability'" {
            (Get-hierarchies | where {$_.name -eq 'AWS Observability'}).name | Should -Be 'AWS Observability'

        }
    }

    Context "heirarchies" -tag "hierarchies" {
        It "get hierarchy by id returns a hierarchy" {
            $id = (Get-hierarchies | where {$_.name -eq 'AWS Observability'}).id
            (Get-hierarchyById -id $id ).name | Should -Be 'AWS Observability'
        }
    }
    
    Context "dashboard-export" -tag "dashboard-export" {

        $resource = @{}

        foreach ($f in Get-ChildItem ./library/*.json ) {
            $json = Get-Content -Path "$($f.FullName)" 
            $name = $f.Name -replace "\.json",""
            $resource["$name"] = $json | convertfrom-json -depth 100
        }

        
        It "can trigger a dashboard pdf export job by id and poll status" {
            $script:exportbody = $resource['dashboard-export-template']
            $script:exportbody.template | Add-Member -NotePropertyName id -NotePropertyValue 'TlVzZzMS2yRowxt3VdZah2uMXTDDKCLUVPvAG4pe5u32ywgDLJ2i3cBPHLbB'
            $exportJob = New-DashboardReportJob -body $exportbody -sumo_session $sumo_session #-verbose
            $script:jobid = $exportjob.id
            write-host "export: $jobid "
            $jobid | Should -Match '.+'
        }

        It "can poll status of a job by id" {
            #write-host "export: $jobid "

            $exportstatus=Get-DashboardReportJobsStatusById -jobid $jobid -sumo_session $sumo_session #-verbose
            Write-verbose "status: $($exportstatus | out-string)"
            $exportstatus.status | Should -Match '.+'
        }

        It "can poll a job to completion" {
            $max_tries = 30
            $poll_secs =1
            $tries = 1
            $last = "none"
            write-verbose "job id is: $jobid"
            
            While ($jobid -and ($max_tries -gt $tries)) {
                $tries = $tries + 1     
                Write-Verbose "polling export job $jobid try: $tries of $max_tries"
                
                try {
                    $job_state = Get-DashboardReportJobsStatusById -jobid $jobid -sumo_session $sumo_session
                    if ($last -ne $job_state.status) {
                        Write-Verbose "change status: from: $last to $($job_state.status) at $($tries * $poll_secs) seconds."
                        $last = "$($job_state.status)"
                    }
                    else {
                        Write-Verbose  ($job_state.status)
                    }
            
                    if ($job_state.status -eq 'Success') {
                        write-host "job: $jobid $($job_state.status) after $($tries * $poll_secs) seconds."
                        break
                    }
                    else {
                        Start-Sleep -Seconds $poll_secs
                    }
                }
                catch {
                    Write-Error "Job status poll error: $jobid `n $($job_state | out-string)"
                    Write-Error $_.ScriptStackTrace
                }
            }   
            Write-Verbose "job poll completed: status: $($job_state.status) jobId: $jobid"
            if ($job_state.status -ne 'Success') {
                Write-Error "Job failed or timed out for job: $jobid `n $($job_state | out-string) after $($tries * $poll_secs) seconds." -ErrorAction Stop; 
                return 
            } else {
                write-host "export job $jobid is: ($job_state.status) after $($tries * $poll_secs) seconds)"
            }
        
        $job_state.status | Should -Be 'Success'
        
        }

        It "can return an export job result" {
            $export_result = Get-DashboardReportJobsResultById -jobid $jobid -sumo_session $sumo_session
            $export_result.http_status | Should -Be 200
            write-host "exported: $($export_result.filepath)"
        }

    }

    Context "slos" -tag "slos" {
        It "Get-SlosRootFolder returns and id" {
            (Get-SlosRootFolder).id | Should -not -BeNullOrEmpty
        }

        It "Get-SloTree returns at least one object" {
            (Get-SloTree ).Count | Should -BeGreaterThan 0
        }
    }

    Context "account" -tag "account" {
        It "get accounts status returns pricingModel" {
            (Get-AccountStatus).pricingModel | Should -Be 'credits'
        }
    }

    Context "account" -tag "account" {
        It "get accounts status returns numeric credits" {
            (Get-AccountStatus).totalCredits | Should -BeGreaterThan 0
        }
    }

    Context "account" -tag "account" {
        It "get account subdomain retuns a domain" {
            (Get-AccountSubdomain).subdomain | Should -Match '[a-zA-Z]+'
        }
    }

    Context "account" -tag "account" {
        It "get usageforecast returns number of days > 0" {
            (Get-AccountUsageForecast -sumo_session $sumo -numberOfDays 7).remainingDays | Should -BeGreaterThan 0
        }

        It "get usageforecast returns number of days > 0 with no number specified" {
            (Get-AccountUsageForecast -sumo_session $sumo ).remainingDays | Should -BeGreaterThan 0
        }

    }
}
