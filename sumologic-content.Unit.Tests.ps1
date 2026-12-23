#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
# Offline unit tests for core functions. No Sumo Logic credentials or network access required:
# Invoke-WebRequest is mocked in every test that would make a call.
# Run with: Invoke-Pester ./sumologic-content.Unit.Tests.ps1

BeforeAll {
    foreach ($f in Get-ChildItem "$PSScriptRoot/sumo-content-powershell/*.ps1") { if ($f.name -inotmatch 'build') { . $f.fullname } }

    function New-FakeResponse([string]$content, [int]$status = 200, [hashtable]$headers = @{}, [string]$description = 'OK') {
        [pscustomobject]@{ StatusCode = $status; StatusDescription = $description; Content = $content; RawContentLength = $content.Length; Headers = $headers }
    }

    $unitSession = [SumoAPISession]::new('https://api.au.sumologic.com', $null, 'unit', 'false', '0000000000000001')

    # collector management test helpers
    function New-FakeCollector([long]$id, [string]$version = '19.500-1', [string]$type = 'Installable', [bool]$alive = $true, [string]$sync = 'UI', [string]$name) {
        if (-not $name) { $name = "c$id" }
        [pscustomobject]@{ id = $id; name = $name; collectorType = $type; collectorVersion = $version; alive = $alive; sourceSyncMode = $sync; category = 'cat' }
    }
    function ConvertTo-FakeJson($obj) { ConvertTo-Json -InputObject $obj -Depth 20 -Compress }
    # query string value from a URI
    function Get-QueryValue([string]$uri, [string]$name) {
        if ($uri -match "[?&]$name=([^&]*)") { return [uri]::UnescapeDataString($Matches[1]) }
        return $null
    }
}

Describe "Resolve-SumoEndpoint" -Tag 'unit' {

    It "maps deployment code '<code>' to <expected>" -ForEach @(
        @{ code = 'au'; expected = 'https://api.au.sumologic.com' }
        @{ code = 'ca'; expected = 'https://api.ca.sumologic.com' }
        @{ code = 'ch'; expected = 'https://api.ch.sumologic.com' }
        @{ code = 'de'; expected = 'https://api.de.sumologic.com' }
        @{ code = 'eu'; expected = 'https://api.eu.sumologic.com' }
        @{ code = 'fed'; expected = 'https://api.fed.sumologic.com' }
        @{ code = 'in'; expected = 'https://api.in.sumologic.com' }
        @{ code = 'jp'; expected = 'https://api.jp.sumologic.com' }
        @{ code = 'kr'; expected = 'https://api.kr.sumologic.com' }
        @{ code = 'us2'; expected = 'https://api.us2.sumologic.com' }
        @{ code = 'prod'; expected = 'https://api.sumologic.com' }
        @{ code = 'us1'; expected = 'https://api.sumologic.com' }
        @{ code = 'jap'; expected = 'https://api.jp.sumologic.com' }
    ) {
        Resolve-SumoEndpoint -endpoint $code | Should -Be $expected
    }

    It "defaults to us2 when no endpoint is given" {
        Resolve-SumoEndpoint -endpoint '' | Should -Be 'https://api.us2.sumologic.com'
    }

    It "accepts a full URL and strips trailing slashes" {
        Resolve-SumoEndpoint -endpoint 'https://api.au.sumologic.com/' | Should -Be 'https://api.au.sumologic.com'
    }

    It "rejects non Sumo Logic or insecure endpoint '<bad>'" -ForEach @(
        @{ bad = 'http://api.au.sumologic.com' }
        @{ bad = 'https://api.au.sumologic.com.evil.com' }
        @{ bad = 'https://api.au.sumologicXcom' }
        @{ bad = 'https://apiXau.sumologic.com' }
        @{ bad = 'https://evil.com/?x=api.au.sumologic.com' }
        @{ bad = 'https://api.au.sumologic.com/api/v1' }
        @{ bad = 'xx' }
    ) {
        { Resolve-SumoEndpoint -endpoint $bad } | Should -Throw '*not a valid Sumo Logic API endpoint*'
    }
}

Describe "new-ContentSession" -Tag 'unit' {

    BeforeEach {
        Mock Invoke-WebRequest { New-FakeResponse '{"id":"00000000000000AB"}' }
    }

    It "never sends credentials when the endpoint is invalid" {
        { new-ContentSession -endpoint 'https://evil.example.com' -accessid 'id' -accesskey 'key' } | Should -Throw
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly
    }

    It "throws without calling the API when credentials are missing" {
        { new-ContentSession -endpoint 'au' -accessid '' -accesskey '' } | Should -Throw '*accessid and accesskey are required*'
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly
    }

    It "resolves a deployment code and calls the personal folder API" {
        $s = new-ContentSession -endpoint 'kr' -accessid 'id' -accesskey 'key'
        $s.Endpoint | Should -Be 'https://api.kr.sumologic.com'
        $s.PersonalFolderId | Should -Be '00000000000000AB'
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Uri -eq 'https://api.kr.sumologic.com/api/v2/content/folders/personal' }
    }
}

Describe "Hide-SumoSecrets" -Tag 'unit' {

    It "masks secret fields in a JSON string and keeps other fields" {
        $out = Hide-SumoSecrets '{"id":"abc","label":"mykey","key":"SuperSecretValue123","clientSecret":"cs-1"}'
        $out | Should -Not -Match 'SuperSecretValue123'
        $out | Should -Not -Match 'cs-1'
        $out | Should -Match '"id":"abc"'
        $out | Should -Match '"label":"mykey"'
    }

    It "masks values containing escaped quotes" {
        $out = Hide-SumoSecrets '{"password":"a\"b\"c","name":"n"}'
        $out | Should -Not -Match 'a\\"b'
        $out | Should -Match '"name":"n"'
    }

    It "masks nested and non-string secret values" {
        $out = Hide-SumoSecrets '{"outer":{"accessKey":12345,"secret":null}}'
        $out | Should -Not -Match '12345'
        ($out | ConvertFrom-Json).outer.accessKey | Should -Be '********'
    }

    It "is case insensitive and handles pretty printed JSON" {
        $out = Hide-SumoSecrets "{`n  `"Password`" :  `"hunter2`"`n}"
        $out | Should -Not -Match 'hunter2'
    }

    It "masks secrets in hashtables" {
        Hide-SumoSecrets @{ 'clientSecret' = 'xyz789'; 'name' = 'ok' } | Should -Not -Match 'xyz789'
    }

    It "does not mask fields that only contain a secret word, e.g. keyName or token pagination" {
        $out = Hide-SumoSecrets '{"keyName":"dashboards","token":"page2"}'
        $out | Should -Match 'dashboards'
        $out | Should -Match 'page2'
    }

    It "returns empty string for null" {
        Hide-SumoSecrets $null | Should -Be ''
    }
}

Describe "invoke-sumo" -Tag 'unit' {

    It "throws when no valid session is supplied" {
        { invoke-sumo -path 'dashboards' -session $null } | Should -Throw '*valid session*'
    }

    It "converts an object body to JSON with default headers" {
        Mock Invoke-WebRequest { New-FakeResponse '{"ok":true}' }
        invoke-sumo -path 'dashboards' -method POST -session $unitSession -body @{ title = 't' } | Out-Null
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Body -is [string] -and ($Body | ConvertFrom-Json).title -eq 't' }
    }

    It "does not overwrite a custom content-type header" {
        Mock Invoke-WebRequest { New-FakeResponse '{"ok":true}' }
        $h = @{ 'content-type' = 'multipart/form-data; boundary=abc' }
        invoke-sumo -path 'lookupTables/1/upload' -method POST -session $unitSession -body 'raw' -headers $h | Out-Null
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Headers['content-type'] -eq 'multipart/form-data; boundary=abc' -and $Body -eq 'raw' }
    }

    It "passes a non-JSON object body through unchanged when content-type is not JSON" {
        Mock Invoke-WebRequest { New-FakeResponse '{"ok":true}' }
        $form = @{ field = 'value' }
        invoke-sumo -path 'x' -method POST -session $unitSession -body $form -headers @{ 'content-type' = 'application/x-www-form-urlencoded' } | Out-Null
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Body -is [hashtable] }
    }

    It "builds the URI with api version and query string" {
        Mock Invoke-WebRequest { New-FakeResponse '[]' }
        invoke-sumo -path 'accessKeys' -v 'v1' -session $unitSession -params @{ limit = 10 } | Out-Null
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Uri -eq 'https://api.au.sumologic.com/api/v1/accessKeys?limit=10' }
    }

    It "does not write secrets from the request body or response to verbose output" {
        Mock Invoke-WebRequest { New-FakeResponse '{"id":"k1","label":"l","key":"ResponseSecretABC"}' }
        $verbose = invoke-sumo -path 'accessKeys' -v 'v1' -method POST -session $unitSession -body @{ label = 'l'; password = 'BodySecretXYZ' } -Verbose 4>&1 |
            Where-Object { $_ -is [System.Management.Automation.VerboseRecord] } | ForEach-Object Message
        ($verbose -join "`n") | Should -Not -Match 'ResponseSecretABC'
        ($verbose -join "`n") | Should -Not -Match 'BodySecretXYZ'
        ($verbose -join "`n") | Should -Match 'response: 200'
    }

    It "still returns the unredacted response data to the caller" {
        Mock Invoke-WebRequest { New-FakeResponse '{"id":"k1","key":"ResponseSecretABC"}' }
        (invoke-sumo -path 'accessKeys' -v 'v1' -method POST -session $unitSession -body @{ label = 'l' }).key | Should -Be 'ResponseSecretABC'
    }

    It "logs non-text responses by size rather than content" {
        Mock Invoke-WebRequest { [pscustomobject]@{ StatusCode = 200; StatusDescription = 'OK'; Content = [byte[]](1, 2, 3); RawContentLength = 3 } }
        $verbose = invoke-sumo -path 'x' -session $unitSession -returnResponse $true -Verbose 4>&1 |
            Where-Object { $_ -is [System.Management.Automation.VerboseRecord] } | ForEach-Object Message
        ($verbose -join "`n") | Should -Match '3 bytes non-text content'
    }
}

Describe "invoke-sumo API errors (BP-12)" -Tag 'unit' {

    BeforeEach { Mock Start-Sleep {} }

    It "writes ONE structured error with status, API code, message and request id" {
        Mock Invoke-WebRequest { New-FakeResponse '{"status":404,"id":"ABCDE-12345","code":"collector.notFound","message":"Collector not found"}' 404 -description 'Not Found' }
        $null = invoke-sumo -path 'collectors/1' -v 'v1' -session $unitSession -ErrorAction SilentlyContinue -ErrorVariable ev
        $ev.Count | Should -Be 1
        $ev[0].FullyQualifiedErrorId | Should -BeLike 'SumoApi.404*'
        $ev[0].CategoryInfo.Category | Should -Be 'ObjectNotFound'
        $ev[0].Exception.Message | Should -Match 'GET https://api.au.sumologic.com/api/v1/collectors/1 returned 404'
        $ev[0].Exception.Message | Should -Match 'collector.notFound'
        $ev[0].Exception.Message | Should -Match 'Collector not found'
        $ev[0].Exception.Message | Should -Match 'ABCDE-12345'
    }

    It "reads the errors[] error format" {
        Mock Invoke-WebRequest { New-FakeResponse '{"id":"X1","errors":[{"code":"content:invalid","message":"bad name"},{"code":"content:other","message":"second"}]}' 400 }
        $null = invoke-sumo -path 'content' -session $unitSession -ErrorAction SilentlyContinue -ErrorVariable ev
        $ev[0].CategoryInfo.Category | Should -Be 'InvalidArgument'
        $ev[0].Exception.Message | Should -Match 'content:invalid'
        $ev[0].Exception.Message | Should -Match 'bad name; second'
    }

    It "copes with a non JSON error body" {
        Mock Invoke-WebRequest { New-FakeResponse '<html>Bad gateway</html>' 502 }
        $null = invoke-sumo -path 'x' -method POST -session $unitSession -ErrorAction SilentlyContinue -ErrorVariable ev
        $ev.Count | Should -Be 1
        $ev[0].Exception.Message | Should -Match 'Bad gateway'
    }

    It "still returns the response object on error (backwards compatible)" {
        Mock Invoke-WebRequest { New-FakeResponse '{"message":"nope"}' 403 }
        $r = invoke-sumo -path 'x' -session $unitSession -ErrorAction SilentlyContinue
        $r.StatusCode | Should -Be 403
    }

    It "throws a catchable error with the response as TargetObject under -ErrorAction Stop" {
        Mock Invoke-WebRequest { New-FakeResponse '{"message":"nope"}' 403 }
        $caught = $null
        try { invoke-sumo -path 'x' -session $unitSession -ErrorAction Stop } catch { $caught = $_ }
        $caught | Should -Not -BeNullOrEmpty
        $caught.TargetObject.StatusCode | Should -Be 403
    }
}

Describe "invoke-sumo retries (BP-13)" -Tag 'unit' {

    BeforeEach {
        Mock Start-Sleep {}
        $script:calls = 0
    }

    It "retries a 429 and returns the successful result" {
        Mock Invoke-WebRequest { $script:calls++; if ($script:calls -eq 1) { New-FakeResponse '{"message":"rate limited"}' 429 } else { New-FakeResponse '{"ok":"yes"}' } }
        (invoke-sumo -path 'x' -session $unitSession).ok | Should -Be 'yes'
        Should -Invoke Invoke-WebRequest -Times 2 -Exactly
    }

    It "retries a 429 for POST too (the request was rejected, not applied)" {
        Mock Invoke-WebRequest { $script:calls++; if ($script:calls -eq 1) { New-FakeResponse '{}' 429 } else { New-FakeResponse '{"ok":"yes"}' } }
        (invoke-sumo -path 'x' -method POST -body @{ a = 1 } -session $unitSession).ok | Should -Be 'yes'
        Should -Invoke Invoke-WebRequest -Times 2 -Exactly
    }

    It "waits for the Retry-After header" {
        Mock Invoke-WebRequest { $script:calls++; if ($script:calls -eq 1) { New-FakeResponse '{}' 429 @{ 'Retry-After' = @('2') } } else { New-FakeResponse '{}' } }
        $null = invoke-sumo -path 'x' -session $unitSession
        Should -Invoke Start-Sleep -Times 1 -Exactly -ParameterFilter { $Milliseconds -eq 2000 }
    }

    It "retries 503 for GET up to maxRetries, then writes the error" {
        Mock Invoke-WebRequest { New-FakeResponse '{"message":"unavailable"}' 503 }
        $null = invoke-sumo -path 'x' -session $unitSession -maxRetries 2 -ErrorAction SilentlyContinue -ErrorVariable ev
        Should -Invoke Invoke-WebRequest -Times 3 -Exactly
        $ev[0].FullyQualifiedErrorId | Should -BeLike 'SumoApi.503*'
    }

    It "does not retry 503 for POST (it may already have been applied)" {
        Mock Invoke-WebRequest { New-FakeResponse '{}' 503 }
        $null = invoke-sumo -path 'x' -method POST -session $unitSession -ErrorAction SilentlyContinue
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly
    }

    It "does not retry other client errors" {
        Mock Invoke-WebRequest { New-FakeResponse '{}' 400 }
        $null = invoke-sumo -path 'x' -session $unitSession -ErrorAction SilentlyContinue
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly
    }

    It "-maxRetries 0 disables retries" {
        Mock Invoke-WebRequest { New-FakeResponse '{}' 429 }
        $null = invoke-sumo -path 'x' -session $unitSession -maxRetries 0 -ErrorAction SilentlyContinue
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly
    }

    It "retries a network error for GET" {
        Mock Invoke-WebRequest { $script:calls++; if ($script:calls -eq 1) { throw [System.Net.Http.HttpRequestException]::new('connection reset') } else { New-FakeResponse '{"ok":"yes"}' } }
        (invoke-sumo -path 'x' -session $unitSession).ok | Should -Be 'yes'
        Should -Invoke Invoke-WebRequest -Times 2 -Exactly
    }

    It "does not retry a network error for POST, and writes the error without throwing" {
        Mock Invoke-WebRequest { throw [System.Net.Http.HttpRequestException]::new('connection reset') }
        $r = invoke-sumo -path 'x' -method POST -session $unitSession -ErrorAction SilentlyContinue -ErrorVariable ev
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly
        $ev.Exception.Message | Should -Contain 'connection reset'
        @($r).Count | Should -Be 0
    }
}

Describe "_GetSumoRetryDelay" -Tag 'unit' {

    It "uses Retry-After seconds" {
        _GetSumoRetryDelay -response (New-FakeResponse '' 429 @{ 'Retry-After' = @('5') }) -attempt 1 | Should -Be 5
    }

    It "uses a Retry-After HTTP date" {
        $when = [datetimeoffset]::UtcNow.AddSeconds(10).ToString('r')
        $d = _GetSumoRetryDelay -response (New-FakeResponse '' 429 @{ 'Retry-After' = @($when) }) -attempt 1
        $d | Should -BeGreaterThan 7
        $d | Should -BeLessOrEqual 10
    }

    It "backs off exponentially without Retry-After" {
        $d1 = _GetSumoRetryDelay -response (New-FakeResponse '' 503) -attempt 1
        $d3 = _GetSumoRetryDelay -response (New-FakeResponse '' 503) -attempt 3
        $d1 | Should -BeGreaterOrEqual 1
        $d1 | Should -BeLessThan 2
        $d3 | Should -BeGreaterOrEqual 4
        $d3 | Should -BeLessThan 5
    }

    It "never waits longer than MaxDelaySeconds" {
        _GetSumoRetryDelay -response (New-FakeResponse '' 429 @{ 'Retry-After' = @('3600') }) -attempt 1 | Should -Be 30
    }
}

Describe "copy-proppy (BUG-01, BUG-02)" -Tag 'unit' {

    It "returns a clone of -to with -props copied from -from" {
        $from = [pscustomobject]@{ name = 'FROM'; category = 'a' }
        $to = [pscustomobject]@{ name = 'TO'; category = 'b' }
        $o = copy-proppy -from $from -to $to -props @('name')
        $o.name | Should -Be 'FROM'
        $o.category | Should -Be 'b'
    }

    It "does not modify the inputs" {
        $from = [pscustomobject]@{ name = 'FROM' }
        $to = [pscustomobject]@{ name = 'TO' }
        $null = copy-proppy -from $from -to $to -props @('name')
        $to.name | Should -Be 'TO'
    }

    It "only copies properties that exist on -from" {
        $o = copy-proppy -from ([pscustomobject]@{ name = 'n' }) -to ([pscustomobject]@{ name = 'x' })   # default props include filters, description ...
        $o.PSObject.Properties.Name | Should -Not -Contain 'filters'
        $o.name | Should -Be 'n'
    }

    It "replaces text in string properties of a clone of -to" {
        (copy-proppy -to ([pscustomobject]@{ category = 'test/labs' }) -replace_props @('category') -replace_pattern 'test' -with 'prod').category | Should -Be 'prod/labs'
    }

    It "replaces text inside non-string properties via JSON" {
        $o = copy-proppy -to ([pscustomobject]@{ panels = @(@{ query = 'test | count' }) }) -replace_props @('panels') -replace_pattern 'test' -with 'prod'
        $o.panels[0].query | Should -Be 'prod | count'
    }

    It "skips replacement for a missing property instead of failing" {
        { copy-proppy -to ([pscustomobject]@{ a = 1 }) -replace_props @('missing') -replace_pattern 'x' -with 'y' } | Should -Not -Throw
    }

    It "keeps objects nested deeper than 10 levels" {
        $deep = [pscustomobject]@{ v = 'bottom' }
        1..14 | ForEach-Object { $deep = [pscustomobject]@{ child = $deep } }
        $o = copy-proppy -to $deep -WarningAction SilentlyContinue
        $node = $o
        1..14 | ForEach-Object { $node = $node.child }
        $node.v | Should -Be 'bottom'
    }

    It "clones -from when -to is not given" {
        (copy-proppy -from ([pscustomobject]@{ name = 'only' })).name | Should -Be 'only'
    }

    It "throws when neither -from nor -to is given" {
        { copy-proppy } | Should -Throw '*supply -to*'
    }
}

Describe "job polling stops on failure (BUG-04)" -Tag 'unit' {

    BeforeEach { Mock Start-Sleep {} }

    It "content export stops at the first Failed status and reports the API reason" {
        Mock start-ContentExportJob { @{ contentId = 'C1'; jobId = 'J1' } }
        Mock get-ContentExportJobStatus { [pscustomobject]@{ status = 'Failed'; error = [pscustomobject]@{ code = 'x'; message = 'content is locked' } } }
        Mock get-ContentExportJobResult {}
        $null = get-ExportContent -id 'C1' -sumo_session $unitSession -max_tries 15 -ErrorAction SilentlyContinue -ErrorVariable ev
        Should -Invoke get-ContentExportJobStatus -Times 1 -Exactly
        Should -Invoke get-ContentExportJobResult -Times 0 -Exactly
        "$ev" | Should -Match "status 'Failed': content is locked"
    }

    It "content export reports a timeout separately from a failure" {
        Mock start-ContentExportJob { @{ contentId = 'C1'; jobId = 'J1' } }
        Mock get-ContentExportJobStatus { [pscustomobject]@{ status = 'InProgress' } }
        $null = get-ExportContent -id 'C1' -sumo_session $unitSession -max_tries 3 -ErrorAction SilentlyContinue -ErrorVariable ev
        Should -Invoke get-ContentExportJobStatus -Times 3 -Exactly
        "$ev" | Should -Match 'timed out after 3 polls'
    }

    It "folder job stops at the first Failed status" {
        Mock get-GlobalFolder { 'J2' }
        Mock get-folderJobStatus { [pscustomobject]@{ status = 'Failed'; statusMessage = 'no access' } }
        $r = get-folderGlobalContent -sumo_session $unitSession -ErrorAction SilentlyContinue -ErrorVariable ev
        $r | Should -BeFalse
        Should -Invoke get-folderJobStatus -Times 1 -Exactly
        "$ev" | Should -Match 'no access'
    }

    It "search job stops polling when the job is CANCELLED" {
        Mock get-SearchJobStatus { [pscustomobject]@{ state = 'CANCELLED' } }
        { get-SearchJobResult -jobid 'S1' -sumo_session $unitSession -max_tries 50 } | Should -Throw "*status 'CANCELLED'*"
        Should -Invoke get-SearchJobStatus -Times 1 -Exactly
    }

    It "dashboard report stops polling when the job Failed" {
        Mock New-DashboardReportJob { [pscustomobject]@{ id = 'R1' } }
        Mock Get-DashboardReportJobsStatusById { [pscustomobject]@{ status = 'Failed'; error = [pscustomobject]@{ message = 'render error' } } }
        { Export-DashboardReport -id 'D1' -sumo_session $unitSession -maxTries 50 } | Should -Throw '*render error*'
        # one call before the loop, one inside it
        Should -Invoke Get-DashboardReportJobsStatusById -Times 2 -Exactly
    }
}

Describe "Export-DashboardReport result check (BUG-06)" -Tag 'unit' {

    It "reports a failed download as an error instead of calling Pester's Should" {
        Mock Start-Sleep {}
        Mock New-DashboardReportJob { [pscustomobject]@{ id = 'R1' } }
        Mock Get-DashboardReportJobsStatusById { [pscustomobject]@{ status = 'Success' } }
        Mock Get-DashboardReportJobsResultById { @{ http_status = 500; filepath = $null } }
        $null = Export-DashboardReport -id 'D1' -sumo_session $unitSession -ErrorAction SilentlyContinue -ErrorVariable ev
        "$ev" | Should -Match 'returned HTTP 500'
    }

    It "has no Pester commands in module source" {
        $hits = Select-String -Path "$PSScriptRoot/sumo-content-powershell/*.ps1" -Pattern '\|\s*Should\s+-' -Exclude '_build.ps1'
        $hits | Should -BeNullOrEmpty
    }
}

# ---------------------------------------------------------------- collector management (collectors.ps1, sources.ps1)
# helpers New-FakeCollector, ConvertTo-FakeJson and Get-QueryValue are defined in the top BeforeAll

Describe "collector helpers" -Tag 'unit', 'collectors' {

    Context "_ConvertToSumoBody" {
        It "wraps a bare object" {
            (_ConvertToSumoBody -InputObject ([pscustomobject]@{ name = 'a' }) -Root source).source.name | Should -Be 'a'
        }
        It "keeps an already wrapped object" {
            $b = _ConvertToSumoBody -InputObject @{ source = @{ name = 'a' } } -Root source
            $b.source.name | Should -Be 'a'
            $b.source.PSObject.Properties.Name | Should -Not -Contain 'source'
        }
        It "parses a JSON string and a file" {
            (_ConvertToSumoBody -InputObject '{"name":"j"}' -Root source).source.name | Should -Be 'j'
            $f = Join-Path $TestDrive 's.json'
            '{"api.version":"v1","source":{"name":"f"}}' | Set-Content $f
            (_ConvertToSumoBody -Path $f -Root source).source.name | Should -Be 'f'
        }
        It "rejects arrays and 'sources' lists" {
            { _ConvertToSumoBody -InputObject '[{"name":"a"},{"name":"b"}]' -Root source } | Should -Throw '*one source per call*'
            { _ConvertToSumoBody -InputObject @(@{ name = 'a' }, @{ name = 'b' }) -Root source } | Should -Throw '*one source per call*'
            { _ConvertToSumoBody -InputObject '{"sources":[{"name":"a"}]}' -Root source } | Should -Throw "*'sources' list*"
        }
        It "throws on a missing file or invalid JSON" {
            { _ConvertToSumoBody -Path (Join-Path $TestDrive 'nope.json') -Root source } | Should -Throw '*file not found*'
            { _ConvertToSumoBody -InputObject '{not json' -Root source } | Should -Throw '*not valid JSON*'
        }
        It "does not modify the caller's object" {
            $o = [pscustomobject]@{ name = 'a' }
            $b = _ConvertToSumoBody -InputObject $o -Root source
            $b.source.name = 'changed'
            $o.name | Should -Be 'a'
        }
    }

    Context "_InvokeSumoV1" {
        It "returns Ok, parsed content and the ETag" {
            Mock Invoke-WebRequest { New-FakeResponse '{"collector":{"id":1}}' -headers @{ ETag = @('"abc"') } }
            $r = _InvokeSumoV1 -session $unitSession -path 'collectors/1'
            $r.Ok | Should -BeTrue
            $r.Content.collector.id | Should -Be 1
            $r.ETag | Should -Be '"abc"'
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Uri -eq 'https://api.au.sumologic.com/api/v1/collectors/1' }
        }
        It "sends If-Match together with the default headers" {
            Mock Invoke-WebRequest { New-FakeResponse '{}' }
            $null = _InvokeSumoV1 -session $unitSession -path 'collectors/1' -method PUT -body @{ a = 1 } -etag '"e1"'
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter {
                $Headers['If-Match'] -eq '"e1"' -and $Headers['content-type'] -eq 'application/json' -and $Headers['isAdminMode'] -eq 'false'
            }
        }
        It "throws a clear message when there is no session" {
            { _InvokeSumoV1 -session $null -path 'collectors' } | Should -Throw '*run new-ContentSession first*'
            { Get-CollectorLatestVersion -sumo_session $null } | Should -Throw '*run new-ContentSession first*'
        }
        It "returns Ok = false with the API message instead of throwing" {
            Mock Invoke-WebRequest { New-FakeResponse '{"id":"R1","code":"collectors.invalid","message":"bad thing"}' -status 400 -description 'Bad Request' }
            $r = $null
            { $script:r = _InvokeSumoV1 -session $unitSession -path 'collectors/1' -ErrorAction Stop } | Should -Not -Throw
            $script:r.Ok | Should -BeFalse
            $script:r.StatusCode | Should -Be 400
            $script:r.Message | Should -Match 'bad thing'
        }
    }

    Context "_GetSumoV1Paged and listing" {
        BeforeEach {
            $script:fleet = 1..2500 | ForEach-Object { New-FakeCollector $_ }
            Mock Invoke-WebRequest {
                $offset = [int](Get-QueryValue $Uri 'offset')
                $limit = [int](Get-QueryValue $Uri 'limit')
                $page = @($script:fleet | Select-Object -Skip $offset -First $limit)
                New-FakeResponse (ConvertTo-FakeJson @{ collectors = $page })
            }
        }
        It "get-collectors -All pages through 2,500 collectors in 3 calls" {
            $all = @(get-collectors -All -sumo_session $unitSession)
            $all.Count | Should -Be 2500
            Should -Invoke Invoke-WebRequest -Times 3 -Exactly
            foreach ($o in 0, 1000, 2000) {
                Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { (Get-QueryValue $Uri 'offset') -eq "$o" -and (Get-QueryValue $Uri 'limit') -eq '1000' }
            }
        }
        It "get-collectors -All -Filter passes the API filter" {
            $null = get-collectors -All -Filter installed -sumo_session $unitSession
            Should -Invoke Invoke-WebRequest -Times 3 -Exactly -ParameterFilter { (Get-QueryValue $Uri 'filter') -eq 'installed' }
        }
        It "get-collectors with no arguments still makes one call with limit 100" {
            @(get-collectors -sumo_session $unitSession).Count | Should -Be 100
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { (Get-QueryValue $Uri 'limit') -eq '100' -and (Get-QueryValue $Uri 'offset') -eq '0' }
        }
        It "throws instead of returning a partial list when a page fails" {
            Mock Invoke-WebRequest {
                if ((Get-QueryValue $Uri 'offset') -eq '1000') { return New-FakeResponse '{"message":"boom"}' -status 400 }
                New-FakeResponse (ConvertTo-FakeJson @{ collectors = @($script:fleet | Select-Object -First 1000) })
            }
            { get-collectors -All -sumo_session $unitSession } | Should -Throw '*boom*'
        }
    }

    Context "get-offlineCollectors" {
        It "returns the collectors (the old version returned nothing when there were any) and passes aliveBeforeDays" {
            Mock Invoke-WebRequest { New-FakeResponse (ConvertTo-FakeJson @{ collectors = @((New-FakeCollector 1 -alive $false), (New-FakeCollector 2 -alive $false)) }) }
            $r = @(get-offlineCollectors -AliveBeforeDays 30 -sumo_session $unitSession)
            $r.Count | Should -Be 2
            $r[0].id | Should -Be 1
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { (Get-QueryValue $Uri 'aliveBeforeDays') -eq '30' }
        }
        It "makes a call with no query parameters by default, as before" {
            Mock Invoke-WebRequest { New-FakeResponse '{"collectors":[]}' }
            @(get-offlineCollectors -sumo_session $unitSession).Count | Should -Be 0
            Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Uri -eq 'https://api.au.sumologic.com/api/v1/collectors/offline' }
        }
    }
}

Describe "Find-Collector" -Tag 'unit', 'collectors' {
    BeforeAll {
        $script:set = @(
            (New-FakeCollector 1 -name 'prod-web' -version '19.500-1')
            (New-FakeCollector 2 -name 'prod-db' -version '19.541-5')
            (New-FakeCollector 3 -name 'dev-web' -version '19.500-1' -alive $false)
            (New-FakeCollector 4 -name 'prod-hosted' -type 'Hosted' -version '')
        )
    }
    It "combines every condition with AND" {
        $r = @($script:set | Find-Collector -Name 'prod-*' -Version '19.500-1')
        $r.Count | Should -Be 1
        $r[0].id | Should -Be 1
    }
    It "emits each collector once even when it matches several patterns" {
        @($script:set | Find-Collector -Name 'prod-*', '*-web' -Alive $true).id | Should -Be @(1, 2, 4)
        @($script:set + $script:set | Find-Collector -Name '*web*').Count | Should -Be 2
    }
    It "filters by id, type, alive = false and a script block" {
        @($script:set | Find-Collector -Id 2, 4).id | Should -Be @(2, 4)
        @($script:set | Find-Collector -CollectorType Hosted).id | Should -Be @(4)
        @($script:set | Find-Collector -Alive $false).id | Should -Be @(3)
        @($script:set | Find-Collector -FilterScript { $_.id -gt 2 }).id | Should -Be @(3, 4)
    }
}

Describe "collector upgrades" -Tag 'unit', 'collectors', 'upgrade' {
    BeforeEach {
        # two release lines, each with a latest, and a duplicated version: as the live API returns
        $script:targetsJson = '{"targets":[{"version":"19.525-63","latest":true},{"version":"19.500-1","latest":false},{"version":"19.541-5","latest":false},{"version":"19.541-5","latest":true}]}'
        Mock Start-Sleep {}
        $script:upgradable = @()
        $script:statusCode = { param($collectorId) 2 }   # Succeeded
        $script:statusHttp = 200
        $script:postHttp = 202
        Mock Invoke-WebRequest {
            switch -Wildcard ($Uri) {
                '*/collectors/upgrades/targets' { return New-FakeResponse $script:targetsJson }
                '*/collectors/upgrades/collectors*' { return New-FakeResponse (ConvertTo-FakeJson @{ collectors = @($script:upgradable) }) }
                '*/collectors/upgrades' {
                    if ($script:postHttp -ne 202) { return New-FakeResponse '{"message":"cannot upgrade"}' -status $script:postHttp }
                    $cid = ($Body | ConvertFrom-Json).collectorId
                    return New-FakeResponse "{`"id`":`"up-$cid`",`"link`":{}}" -status 202
                }
                '*/collectors/upgrades/up-*' {
                    if ($script:statusHttp -ne 200) { return New-FakeResponse '{"message":"status error"}' -status $script:statusHttp }
                    $cid = ($Uri -split 'up-')[-1]
                    $code = & $script:statusCode $cid
                    return New-FakeResponse "{`"upgrade`":{`"id`":`"up-$cid`",`"collectorId`":$cid,`"status`":$code,`"message`":`"m$code`"}}"
                }
                default { throw "unexpected call $Method $Uri" }
            }
        }
    }

    It "Get-CollectorUpgradeTarget lists each version once" {
        $t = @(Get-CollectorUpgradeTarget -sumo_session $unitSession)
        $t.Count | Should -Be 3
        $t.version | Should -Be @('19.500-1', '19.525-63', '19.541-5')
        ($t | Where-Object version -eq '19.541-5').latest | Should -BeTrue
    }
    It "Get-CollectorLatestVersion returns the highest version marked latest" {
        Get-CollectorLatestVersion -sumo_session $unitSession | Should -Be '19.541-5'
    }
    It "Get-CollectorLatestVersion throws when no version is latest" {
        $script:targetsJson = '{"targets":[{"version":"19.500-1","latest":false}]}'
        { Get-CollectorLatestVersion -sumo_session $unitSession } | Should -Throw '*did not mark any version as latest*'
    }
    It "Get-UpgradableCollector resolves latest and passes toVersion" {
        $script:upgradable = @(New-FakeCollector 1)
        @(Get-UpgradableCollector -ToVersion latest -sumo_session $unitSession).Count | Should -Be 1
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Uri -like '*/upgrades/collectors*' -and (Get-QueryValue $Uri 'toVersion') -eq '19.541-5' }
    }
    It "Start-CollectorUpgrade returns the upgrade id and pipes to Get-CollectorUpgradeStatus" {
        $s = Start-CollectorUpgrade -Id 7 -ToVersion latest -sumo_session $unitSession | Get-CollectorUpgradeStatus -sumo_session $unitSession
        $s.id | Should -Be 'up-7'
        $s.StatusName | Should -Be 'Succeeded'
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Method -eq 'POST' -and ($Body | ConvertFrom-Json).toVersion -eq '19.541-5' }
    }

    It "upgrades 23 collectors in batches of 10, 10 and 3" {
        $script:upgradable = 1..23 | ForEach-Object { New-FakeCollector $_ }
        $r = @(Invoke-CollectorUpgrade -ToVersion latest -BatchSize 10 -Force -sumo_session $unitSession)
        $r.Count | Should -Be 23
        @($r | Where-Object Status -eq 'Success').Count | Should -Be 23
        ($r | Group-Object Batch | ForEach-Object Count) | Should -Be @(10, 10, 3)
        $r[0].FromVersion | Should -Be '19.500-1'
        $r[0].ToVersion | Should -Be '19.541-5'
        Should -Invoke Invoke-WebRequest -Times 23 -Exactly -ParameterFilter { $Method -eq 'POST' }
    }
    It "skips collectors at the version and ones that are not upgradable, without a POST" {
        $script:upgradable = @(New-FakeCollector 1)
        $in = @((New-FakeCollector 1), (New-FakeCollector 2 -version '19.541-5'), (New-FakeCollector 3))
        $r = @($in | Invoke-CollectorUpgrade -ToVersion '19.541-5' -Force -sumo_session $unitSession)
        ($r | Where-Object Id -eq 1).Status | Should -Be 'Success'
        ($r | Where-Object Id -eq 2).Message | Should -Match 'already at version'
        ($r | Where-Object Id -eq 3).Message | Should -Match 'not upgradable'
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Method -eq 'POST' }
    }
    It "-WhatIf sends no POST and reports WhatIf" {
        $script:upgradable = 1..3 | ForEach-Object { New-FakeCollector $_ }
        $r = @(Invoke-CollectorUpgrade -ToVersion latest -WhatIf -sumo_session $unitSession)
        $r.Status | Should -Be @('WhatIf', 'WhatIf', 'WhatIf')
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }
    }
    It "marks upgrades that don't finish in time as TimedOut" {
        $script:upgradable = @(New-FakeCollector 1)
        $script:statusCode = { param($c) 6 }   # Progressing forever
        $script:clock = [datetime]'2026-01-01'
        Mock _GetSumoUtcNow { $script:clock = $script:clock.AddMinutes(1); $script:clock }
        $r = Invoke-CollectorUpgrade -ToVersion latest -TimeoutMinutes 5 -Force -sumo_session $unitSession
        $r.Status | Should -Be 'TimedOut'
        $r.Message | Should -Match 'Progressing'
    }
    It "marks a task Unresponsive only after 3 failed status checks in a row" {
        $script:upgradable = @(New-FakeCollector 1)
        $script:statusHttp = 500
        $r = Invoke-CollectorUpgrade -ToVersion latest -Force -sumo_session $unitSession
        $r.Status | Should -Be 'Unresponsive'
        Should -Invoke Invoke-WebRequest -Times 3 -Exactly -ParameterFilter { $Uri -like '*/upgrades/up-*' }
    }
    It "reports a failed upgrade and stops after that batch" {
        $script:upgradable = 1..3 | ForEach-Object { New-FakeCollector $_ }
        $script:statusCode = { param($c) 3 }   # Failed
        $r = @(Invoke-CollectorUpgrade -ToVersion latest -BatchSize 1 -Force -sumo_session $unitSession -WarningAction SilentlyContinue)
        ($r | Where-Object Id -eq 1).Status | Should -Be 'Failed'
        ($r | Where-Object Id -eq 1).Message | Should -Match 'm3'
        @($r | Where-Object Status -eq 'Skipped').Count | Should -Be 2
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Method -eq 'POST' }
    }
    It "-ContinueOnBatchFailure carries on after a failed batch" {
        $script:upgradable = 1..3 | ForEach-Object { New-FakeCollector $_ }
        $script:statusCode = { param($c) if ($c -eq '1') { 3 } else { 2 } }
        $r = @(Invoke-CollectorUpgrade -ToVersion latest -BatchSize 1 -ContinueOnBatchFailure -Force -sumo_session $unitSession)
        $r.Status | Should -Be @('Failed', 'Success', 'Success')
    }
    It "reports a rejected upgrade request as Failed with the API message" {
        $script:upgradable = @(New-FakeCollector 1)
        $script:postHttp = 400
        $r = Invoke-CollectorUpgrade -ToVersion latest -Force -sumo_session $unitSession
        $r.Status | Should -Be 'Failed'
        $r.Message | Should -Match 'cannot upgrade'
    }
}

Describe "collector version report" -Tag 'unit', 'collectors' {
    It "reports installed collectors only and summarises by version" {
        Mock Invoke-WebRequest { New-FakeResponse '{"targets":[{"version":"19.541-5","latest":true}]}' } -ParameterFilter { $Uri -like '*/upgrades/targets' }
        $in = @((New-FakeCollector 1 -version '19.541-5'), (New-FakeCollector 2 -version '19.500-1' -alive $false), (New-FakeCollector 3 -version '19.541-5'), (New-FakeCollector 4 -type Hosted -version ''))
        @($in | Get-CollectorVersionReport -sumo_session $unitSession).Count | Should -Be 3
        $s = @($in | Get-CollectorVersionReport -Summary -sumo_session $unitSession)
        $s[0].Version | Should -Be '19.541-5'
        $s[0].Count | Should -Be 2
        $s[0].IsLatest | Should -BeTrue
        $s[1].Offline | Should -Be 1
        ($s | Measure-Object Count -Sum).Sum | Should -Be 3
    }
}

Describe "sources" -Tag 'unit', 'collectors', 'sources' {
    BeforeEach {
        Mock Start-Sleep {}
        $script:sources = @([pscustomobject]@{ id = 11; name = 'web'; sourceType = 'HTTP'; category = 'old' })
        Mock Invoke-WebRequest {
            if ($Method -eq 'GET' -and $Uri -match '/collectors/\d+/sources/(\d+)$') {
                $s = $script:sources | Where-Object id -eq ([int]$Matches[1])
                return New-FakeResponse (ConvertTo-FakeJson @{ source = $s }) -headers @{ ETag = @('"e1"') }
            }
            if ($Method -eq 'GET' -and $Uri -match '/collectors/\d+/sources') { return New-FakeResponse (ConvertTo-FakeJson @{ sources = @($script:sources) }) }
            if ($Method -eq 'PUT') { return New-FakeResponse $Body }
            if ($Method -eq 'POST') { return New-FakeResponse '{"source":{"id":99,"name":"new"}}' -status 201 }
            if ($Method -eq 'DELETE') { return New-FakeResponse '' }
            throw "unexpected call $Method $Uri"
        }
    }

    It "Set-Source sends If-Match and the source id" {
        $r = Set-Source -CollectorId 1 -SourceId 11 -Body @{ name = 'web'; sourceType = 'HTTP'; category = 'new' } -sumo_session $unitSession
        $r.category | Should -Be 'new'
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter {
            $Method -eq 'PUT' -and $Headers['If-Match'] -eq '"e1"' -and ($Body | ConvertFrom-Json).source.id -eq 11 -and $Uri -like '*/v1/collectors/1/sources/11'
        }
    }
    It "Set-Source -WhatIf sends nothing" {
        Set-Source -CollectorId 1 -SourceId 11 -Body @{ name = 'web' } -WhatIf -sumo_session $unitSession
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly
    }
    It "New-Source posts the wrapped body" {
        (New-Source -CollectorId 1 -Body @{ name = 'new'; sourceType = 'HTTP' } -sumo_session $unitSession).id | Should -Be 99
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Method -eq 'POST' -and ($Body | ConvertFrom-Json).source.name -eq 'new' }
    }
    It "Remove-Source deletes, and takes Get-CollectorSource output from the pipeline" {
        New-FakeCollector 1 -type Hosted | Get-CollectorSource -sumo_session $unitSession | Remove-Source -Force -sumo_session $unitSession
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Method -eq 'DELETE' -and $Uri -like '*/collectors/1/sources/11' }
    }
    It "get-sources -Download asks for local configuration format" {
        $null = get-sources -id 1 -Download -sumo_session $unitSession
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { (Get-QueryValue $Uri 'download') -eq 'true' }
    }

    It "Get-CollectorSource outputs one flat row per source" {
        $r = @(New-FakeCollector 1 -type Hosted | Get-CollectorSource -IncludeDefinition -sumo_session $unitSession)
        $r.Count | Should -Be 1
        $r[0].CollectorName | Should -Be 'c1'
        $r[0].SourceId | Should -Be 11
        $r[0].Definition.category | Should -Be 'old'
    }

    It "Update-SourceOnCollector does the ETag GET/PUT per matching source" {
        $r = New-FakeCollector 1 | Update-SourceOnCollector -SourceName 'web' -Body @{ name = 'web'; sourceType = 'HTTP'; category = 'new' } -Force -sumo_session $unitSession
        $r.Status | Should -Be 'Success'
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Method -eq 'PUT' -and $Headers['If-Match'] -eq '"e1"' -and ($Body | ConvertFrom-Json).source.id -eq 11 }
    }
    It "Update-SourceOnCollector reports NotFound when no source matches, and supports wildcards" {
        (New-FakeCollector 1 | Update-SourceOnCollector -SourceName 'nope' -Body @{ name = 'x' } -Force -sumo_session $unitSession).Status | Should -Be 'NotFound'
        (New-FakeCollector 1 | Update-SourceOnCollector -SourceName 'w*' -Match Wildcard -Body @{ name = 'x' } -Force -sumo_session $unitSession).Status | Should -Be 'Success'
    }
    It "bulk source changes skip ineligible collectors: <case>" -ForEach @(
        @{ case = 'local JSON config'; c = { New-FakeCollector 1 -sync 'Json' }; match = 'local JSON' }
        @{ case = 'offline'; c = { New-FakeCollector 1 -alive $false }; match = 'offline' }
    ) {
        $col = & $c
        ($col | Update-SourceOnCollector -SourceName 'web' -Body @{ name = 'web' } -Force -sumo_session $unitSession).Message | Should -Match $match
        ($col | Add-SourceToCollector -Body @{ name = 'new' } -Force -sumo_session $unitSession).Status | Should -Be 'Skipped'
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly
    }
    It "Add-SourceToCollector adds to eligible collectors and skips ones that already have the name" {
        $r = @((New-FakeCollector 1), (New-FakeCollector 2 -type Hosted)) | Add-SourceToCollector -Body @{ name = 'new'; sourceType = 'HTTP' } -Force -sumo_session $unitSession
        $r.Status | Should -Be @('Success', 'Success')
        $r[0].SourceId | Should -Be 99
        (New-FakeCollector 1 | Add-SourceToCollector -Body @{ name = 'web' } -Force -sumo_session $unitSession).Message | Should -Match 'exists'
        $null = New-FakeCollector 3 | Add-SourceToCollector -Body @{ name = 'web' } -AllowDuplicateName -Force -sumo_session $unitSession
        Should -Invoke Invoke-WebRequest -Times 3 -Exactly -ParameterFilter { $Method -eq 'POST' }
    }
    It "Add-SourceToCollector -WhatIf sends no POST" {
        (New-FakeCollector 1 | Add-SourceToCollector -Body @{ name = 'new' } -WhatIf -sumo_session $unitSession).Status | Should -Be 'WhatIf'
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly -ParameterFilter { $Method -eq 'POST' }
    }
}

Describe "collector CRUD" -Tag 'unit', 'collectors' {
    BeforeEach {
        Mock Start-Sleep {}
        Mock Invoke-WebRequest {
            if ($Method -eq 'GET' -and $Uri -like '*/collectors/offline*') { return New-FakeResponse (ConvertTo-FakeJson @{ collectors = @((New-FakeCollector 5 -alive $false), (New-FakeCollector 6 -alive $false)) }) }
            if ($Method -eq 'GET') { return New-FakeResponse (ConvertTo-FakeJson @{ collector = (New-FakeCollector 1 -type Hosted) }) -headers @{ ETag = @('"c1"') } }
            if ($Method -eq 'PUT') { return New-FakeResponse $Body }
            if ($Method -eq 'POST') { return New-FakeResponse $Body -status 201 }
            if ($Method -eq 'DELETE' -and $Uri -like '*/collectors/404') { return New-FakeResponse '{"message":"not found"}' -status 404 }
            if ($Method -eq 'DELETE') { return New-FakeResponse '' }
            throw "unexpected call $Method $Uri"
        }
    }
    It "Set-Collector sends If-Match and the collector id" {
        $r = Set-Collector -Id 1 -Body @{ name = 'c1'; category = 'new' } -sumo_session $unitSession
        $r.category | Should -Be 'new'
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Method -eq 'PUT' -and $Headers['If-Match'] -eq '"c1"' -and ($Body | ConvertFrom-Json).collector.id -eq 1 }
    }
    It "New-HostedCollector posts a Hosted collector" {
        (New-HostedCollector -Name 'h1' -Category 'x' -sumo_session $unitSession).collectorType | Should -Be 'Hosted'
    }
    It "Remove-Collector takes collectors from the pipeline and reports each one" {
        $r = @((New-FakeCollector 1), (New-FakeCollector 404)) | Remove-Collector -Force -sumo_session $unitSession
        $r.Status | Should -Be @('Success', 'NotFound')
        $r[0].Name | Should -Be 'c1'
    }
    It "Remove-Collector -WhatIf sends no DELETE" {
        (New-FakeCollector 1 | Remove-Collector -WhatIf -sumo_session $unitSession).Status | Should -Be 'WhatIf'
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly
    }
    It "Remove-OfflineCollectors -WhatIf lists the collectors and sends no DELETE" {
        $r = @(Remove-OfflineCollectors -AliveBeforeDays 30 -WhatIf -sumo_session $unitSession)
        $r.Count | Should -Be 2
        $r.Status | Should -Be @('WhatIf', 'WhatIf')
        Should -Invoke Invoke-WebRequest -Times 0 -Exactly -ParameterFilter { $Method -eq 'DELETE' }
    }
    It "Remove-OfflineCollectors deletes with aliveBeforeDays" {
        $r = @(Remove-OfflineCollectors -AliveBeforeDays 30 -Force -sumo_session $unitSession)
        $r.Status | Should -Be @('Success', 'Success')
        Should -Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter { $Method -eq 'DELETE' -and (Get-QueryValue $Uri 'aliveBeforeDays') -eq '30' }
    }
}
