#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
# Offline unit tests for core functions. No Sumo Logic credentials or network access required:
# Invoke-WebRequest is mocked in every test that would make a call.
# Run with: Invoke-Pester ./sumologic-content.Unit.Tests.ps1

BeforeAll {
    foreach ($f in Get-ChildItem "$PSScriptRoot/sumo-content-powershell/*.ps1") { if ($f.name -inotmatch 'build') { . $f.fullname } }

    function New-FakeResponse([string]$content, [int]$status = 200) {
        [pscustomobject]@{ StatusCode = $status; StatusDescription = 'OK'; Content = $content; RawContentLength = $content.Length }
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
