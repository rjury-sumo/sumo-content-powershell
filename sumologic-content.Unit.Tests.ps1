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
