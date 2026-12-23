# ---------------------------------------------------------------------------------------------
# GENERATED FILE - do not edit. Edit the .ps1 files in this folder and run ./_build.ps1
# ---------------------------------------------------------------------------------------------

#region _core.ps1
<#
    .SYNOPSIS
    Powershell functions to export content from sumologic content and folder apis. https://api.sumologic.com/docs/#tag/contentManagement
 
    .DESCRIPTION
    Powershell wrapper to get, export or import content from Sumo Logic Library.

    .EXAMPLE
    Start the default single session, using SUMO_ACCESS_ID and KEY variables but a custom endpoint
    $s1 = new-ContentSession -endpoint 'https://api.au.sumologic.com' 
    $FolderNameToExport = "test"
    $parent_folder = get-PersonalFolder 
    $export_id = ($parent_folder.children | where {$_.ItemType -eq "Folder" -and $_.name -eq $FolderNameToExport}).id
    $export_item_path = get-ContentPath -id $export_id
    $item_by_path = get-ContentByPath -path $export_item_path
    $export_item =  get-ExportContent -id $export_id
    $export_item |  ConvertTo-Json -Depth 100 | Out-File -FilePath ./temp.json -Encoding ascii -Force -ErrorAction Stop

    .EXAMPLE
    Two sessions s1 and s2. Provide -sumo_session param to commands to specify instance.
    $s1 =  new-ContentSession -endpoint 'https://api.au.sumologic.com' 
    $s2 =  new-ContentSession -accessid $env:SUMO_ACCESS_ID_BE -accesskey $env:SUMO_ACCESS_KEY_BE  
    $parent_folder = get-PersonalFolder -sumo_session $s1 
    $parent_folder = get-PersonalFolder -sumo_session $s2
    
#>

#if (-not ([System.Management.Automation.PSTypeName]'SumoAPISession').Type) {
try { [SumoAPISession] | Out-Null } catch {
    Add-Type -TypeDefinition  @"
public class SumoAPISession
{
    public SumoAPISession(string Endpoint, object WebSession, string Name, string isAdminMode, string PersonalFolderId) {
        this.Endpoint = Endpoint;
        this.WebSession = WebSession;
        this.Name = Name;
        this.isAdminMode = isAdminMode;
        this.PersonalFolderId = PersonalFolderId;
    }
    public string Endpoint;
    public object WebSession;
    public string Name;
    public string isAdminMode;
    public string PersonalFolderId;
}
"@ 
}

$global:scriptDir = Split-Path -Path $MyInvocation.MyCommand.Definition -Parent

<#
    .DESCRIPTION
    Create a new sumo session object.

    .PARAMETER endpoint
    API endpoint such as https://api.us2.sumologic.com.
    defaults to: $env:SUMO_DEPLOYMENT

    .PARAMETER accessid
    API endpoint such as https://api.us2.sumologic.com
    defaults to: $env:SUMO_ACCESS_ID

    .PARAMETER accesskey
    API endpoint such as https://api.us2.sumologic.com
    defaults to: $env:SUMO_ACCESS_KEY

    .PARAMETER name
    Optional name property. 
    defaults to: accessid

    .EXAMPLE
    $s = new-ContentSession -endpoint https://api.au.sumologic.com

    .EXAMPLE
    $instance1 = new-ContentSession -endpoint https://api.au.sumologic.com -accessid 'xxxxx' -accesskey 'yyyy' -name 'InstanceA'
    $instance2 = new-ContentSession -endpoint https://api.au.sumologic.com -accessid 'aaaa' -accesskey 'bbbb' -name 'InstanceB'

    .OUTPUTS
    SumoAPISession. Contains endpoint, Name, isAdminMode and WebSession properties
#>
function new-ContentSession() {
    # the access key arrives as plain text (parameter or SUMO_ACCESS_KEY env var); see BP-25 in docs/dev/best-practice-improvements.md
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingConvertToSecureStringWithPlainText', '', Justification = 'key is supplied as plain text by design until -Credential support (BP-25)')]
    Param(
        [parameter(Mandatory = $false)][string] $endpoint = $env:SUMO_DEPLOYMENT,
        [parameter(Mandatory = $false)][string] $accessid = $env:SUMO_ACCESS_ID,
        [parameter(Mandatory = $false)][string] $accesskey = $env:SUMO_ACCESS_KEY,
        [parameter(Mandatory = $false)][string] $name = $accessid,
        [parameter(Mandatory = $false)][ValidateSet('true', 'false')][string] $isAdminMode = "false"

    )
    $endpoint = Resolve-SumoEndpoint -endpoint $endpoint

    if (-not $accessid -or -not $accesskey) {
        throw "accessid and accesskey are required (or set SUMO_ACCESS_ID and SUMO_ACCESS_KEY)"
    }
    $Credential = New-Object System.Management.Automation.PSCredential $accessid, ($accesskey | ConvertTo-SecureString -AsPlainText -Force )

    $uri = (@($endpoint, 'api/v2', 'content/folders/personal') -join "/") -replace '//v2', '/v2'
    Write-Verbose "establish session to: $uri for $accessid"
    $res = Invoke-WebRequest -Uri $uri -method Get -Credential $Credential -SessionVariable webSession
    if ($res) {
        # export the default session object to shell
        $Script:sumo_session = [SumoAPISession]::new($endpoint, $webSession, $name, $isAdminMode, ($res.Content | convertfrom-json -depth 10).id)
        return $sumo_session
    }
    else {
        Write-Error "session failed." ; 
        #exit 1
    }
}


<#
    .DESCRIPTION
    Resolve a deployment shortcut (au, ca, ch, de, eu, fed, in, jp, kr, us2, prod/us1) or full URL
    to a Sumo Logic API endpoint. Throws if the result is not an https://api.*.sumologic.com endpoint,
    so credentials are never sent to a non Sumo Logic host.

    .EXAMPLE
    Resolve-SumoEndpoint -endpoint au    # https://api.au.sumologic.com
#>
function Resolve-SumoEndpoint {
    Param(
        [parameter(Mandatory = $false)][string] $endpoint
    )
    $endpoint = "$endpoint".Trim()

    # legacy alias kept for backwards compatibility
    if ($endpoint -eq 'jap') { $endpoint = 'jp' }

    if ($endpoint -match '^(au|ca|ch|de|eu|fed|in|jp|kr|us2)$') {
        $endpoint = "https://api.$($endpoint.ToLower()).sumologic.com"
    }
    elseif ($endpoint -match '^(prod|us1)$') {
        $endpoint = "https://api.sumologic.com"
    }
    elseif (-not $endpoint) {
        $endpoint = "https://api.us2.sumologic.com"
    }

    $endpoint = $endpoint -replace '/+$', ''
    if ($endpoint -notmatch '^https://api(\.[a-z0-9-]+)*\.sumologic\.com$') {
        throw "endpoint: '$endpoint' is not a valid Sumo Logic API endpoint (expected https://api[.<deployment>].sumologic.com or a deployment code)"
    }
    return $endpoint
}

<#
    .DESCRIPTION
    Returns a copy of a JSON string, hashtable or object as JSON with secret values masked.
    Used so -Verbose output never prints keys, secrets or passwords.
#>
function Hide-SumoSecrets {
    Param(
        [parameter()] $in
    )
    if ($null -eq $in) { return '' }
    $text = if ($in -is [string]) { $in } else { $in | ConvertTo-Json -Depth 100 -Compress }
    $secretKeys = 'key|accessKey|accesskey|clientSecret|secret|password|privateKey|authToken|token_value|credentials?|apiKey'
    # mask "name": "value" (and "name": value for non strings) in JSON
    $text = $text -replace "(?i)(`"(?:$secretKeys)`"\s*:\s*)(`"(?:[^`"\\]|\\.)*`"|[^,}\]\s]+)", '$1"********"'
    return $text
}

function getQueryString([hashtable]$form) {
    $sections = $form.GetEnumerator() | Sort-Object -Property Name | ForEach-Object {
        "{0}={1}" -f ([System.Web.HttpUtility]::UrlEncode($_.Name)), ([System.Web.HttpUtility]::UrlEncode($_.Value))
    }
    $sections -join "&"
}

# private: error text for an async job (content export, folder, dashboard report, search) that did not
# succeed. Distinguishes a job the API reported as failed (with its reason) from one that ran out of polls.
function _GetSumoJobFailureMessage {
    param([string] $what, $jobState, [int] $tries, [string] $status)
    if (-not $status) { $status = "$($jobState.status)" }
    $reason = @($jobState.error.message, $jobState.statusMessage, $jobState.error.code) | Where-Object { $_ } | Select-Object -First 1
    if ($status -and $status -notmatch '^(InProgress|NOT STARTED|GATHERING RESULTS.*)$') {
        return "$what ended with status '$status'" + $(if ($reason) { ": $reason" } else { '' })
    }
    return "$what timed out after $tries polls (last status: '$status'). Increase the max tries / poll interval parameters."
}

# Retry settings used by invoke-sumo. Override per call with invoke-sumo -maxRetries.
$script:SumoRetryPolicy = @{
    MaxRetries       = 3
    BaseDelaySeconds = 1
    MaxDelaySeconds  = 30
}

# private: seconds to wait before retry number $attempt (1-based).
# Uses the Retry-After header (seconds or an HTTP date) when present, otherwise exponential backoff with jitter.
function _GetSumoRetryDelay {
    param($response, [int] $attempt)
    $policy = $script:SumoRetryPolicy
    $delay = $null

    if ($response -and $response.Headers -and $response.Headers.ContainsKey('Retry-After')) {
        $retryAfter = "$(@($response.Headers['Retry-After'])[0])".Trim()
        $seconds = 0
        $date = [datetimeoffset]::MinValue
        if ([int]::TryParse($retryAfter, [ref]$seconds)) {
            $delay = $seconds
        }
        elseif ([datetimeoffset]::TryParse($retryAfter, [ref]$date)) {
            $delay = ($date - [datetimeoffset]::UtcNow).TotalSeconds
        }
    }

    if ($null -eq $delay) {
        $base = $policy.BaseDelaySeconds * [math]::Pow(2, $attempt - 1)
        $delay = $base + (Get-Random -Minimum 0.0 -Maximum ([math]::Max($policy.BaseDelaySeconds, 0.001) * 0.25))
    }
    return [math]::Min([math]::Max($delay, 0), $policy.MaxDelaySeconds)
}

# private: sends the request, retrying rate limits (429) for any method, and 502/503/504 or network errors
# for idempotent methods only. Returns the final response, or $null after writing the error for a network
# failure (the same outcome as before retries were added).
function _InvokeSumoWebRequestWithRetry {
    param([hashtable] $request, [int] $maxRetries)
    $idempotent = "$($request.Method)".ToUpper() -in @('GET', 'HEAD', 'PUT', 'DELETE', 'OPTIONS')
    $attempt = 0

    while ($true) {
        $response = $null
        $networkError = $null
        try {
            $response = Invoke-WebRequest @request
        }
        catch {
            $networkError = $_
        }

        $retryable = if ($networkError) { $idempotent }
        else { $response.StatusCode -eq 429 -or ($idempotent -and $response.StatusCode -in @(502, 503, 504)) }

        if (-not $retryable -or $attempt -ge $maxRetries) {
            if ($networkError) {
                Write-Error -ErrorRecord $networkError
                return $null
            }
            return $response
        }

        $attempt++
        $delay = _GetSumoRetryDelay -response $response -attempt $attempt
        $reason = if ($networkError) { "network error: $($networkError.Exception.Message)" } else { "HTTP $($response.StatusCode)" }
        Write-Verbose ("retry {0} of {1} for {2} {3} after {4}; waiting {5:N1}s" -f $attempt, $maxRetries, $request.Method, $request.Uri, $reason, $delay)
        Start-Sleep -Milliseconds ([int]($delay * 1000))
    }
}

# private: builds Write-Error parameters for an HTTP error response, so invoke-sumo can write ONE structured
# error record. Handles both Sumo error formats: { id, code, message } and { id, errors: [ { code, message } ] },
# and non JSON bodies (e.g. an HTML 502 page from a proxy).
function _GetSumoApiErrorInfo {
    param($response, [string] $method, [string] $uri)
    $status = [int]$response.StatusCode
    $apiCode = $null
    $apiMessage = $null
    $requestId = $null

    if ($response.Content -is [string] -and $response.Content) {
        $r = $null
        # only parse what looks like JSON: errors from a failed parse, even caught ones, show up in the
        # caller's -ErrorVariable, which would make one API error look like several
        if ($response.Content -match '^\s*[\{\[]') {
            try { $r = $response.Content | ConvertFrom-Json -Depth 100 -ErrorAction Stop } catch { $r = $null }
        }
        if ($r) {
            $requestId = $r.id
            if ($r.errors) {
                $apiCode = (@($r.errors) | ForEach-Object { $_.code } | Where-Object { $_ }) -join ', '
                $apiMessage = (@($r.errors) | ForEach-Object { if ($_.message) { $_.message } else { "$_" } }) -join '; '
            }
            if (-not $apiCode) { $apiCode = $r.code }
            if (-not $apiMessage) { $apiMessage = $r.message }
        }
        else {
            $text = $response.Content.Trim()
            $apiMessage = if ($text.Length -gt 200) { $text.Substring(0, 200) + '...' } else { $text }
        }
    }

    $parts = @("$method $uri returned $status $($response.StatusDescription)".Trim())
    if ($apiCode) { $parts += "code: $apiCode" }
    if ($apiMessage) { $parts += "message: $apiMessage" }
    if ($requestId) { $parts += "request id: $requestId" }

    $category = switch ($status) {
        400 { 'InvalidArgument' }
        401 { 'AuthenticationError' }
        403 { 'PermissionDenied' }
        404 { 'ObjectNotFound' }
        409 { 'ResourceExists' }
        422 { 'InvalidData' }
        429 { 'LimitsExceeded' }
        default { if ($status -ge 500) { 'ConnectionError' } else { 'NotSpecified' } }
    }

    return @{
        Message      = "Sumo API error: " + ($parts -join '. ')
        ErrorId      = "SumoApi.$status"
        Category     = $category
        TargetObject = $response
    }
}


<#
    .DESCRIPTION
    Wrapper to make calls to Sumo Logic API
        
    .SYNOPSIS
    Simplifies making calls to the sumologic content api.
    By default returns the .Content object converted from JSON
    
    .PARAMETER path
    Path to be appended to 'https://endpoint/api/v2'
    
    .PARAMETER session
    Specify a session. Defaults to global sumo_session object from last New-ContentSession call.
    
    .PARAMETER method
    HTTP method default GET
    
    .PARAMETER params
    hashtable query params (optional)
    
    .PARAMETER body
    body. You can pass either an object or a string of JSON.

    .PARAMETER returnResponse
    boolean - if set to true will return the whole response object rather than .Content converted to JSON

    .PARAMETER filePath
    path of a file to execute where required action is -outfile to this path.

    .PARAMETER keyName
    Many API objects return one top level key containing an array of the actual objects. To simplify later coding we can just return the children of this object. For exmaple 'dashboards'

    .PARAMETER maxRetries
    How many times to retry a request that was rate limited (HTTP 429), or, for GET/HEAD/PUT/DELETE/OPTIONS only,
    one that failed with 502/503/504 or a network error. Waits for the Retry-After header if the API sends one,
    otherwise backs off exponentially (1, 2, 4 ... seconds, max 30). Default: $SumoRetryPolicy.MaxRetries (3). 0 disables retries.
    POST/PATCH are not retried on 5xx or network errors because the request may already have been applied.

    .NOTES
    Errors: an HTTP status of 400 or more writes ONE error record (ErrorId 'SumoApi.<status>', with the API's
    error code and message, and the response as TargetObject) and, for backwards compatibility, still returns
    the response object. Use -ErrorAction Stop or try/catch to stop on API errors.

    .EXAMPLE
    try { invoke-sumo -path "dashboards/doesnotexist" -ErrorAction Stop } catch { $_.FullyQualifiedErrorId; $_.TargetObject.StatusCode }

    .EXAMPLE
    invoke-sumo -path "content/folders/personal"

    .EXAMPLE
    invoke-sumo -path "content/folders/personal"  -session $s1

    .EXAMPLE
    invoke-sumo -path "content/path" -params @{ 'path' = $path;}

    .EXAMPLE
    invoke-sumo -path "dashboards" -parans @{ 'limit' = 10} -keyName 'dashboards'
#>
function invoke-sumo {
    param(
        [parameter()][SumoAPISession]$session,
        [parameter(Mandatory)][string] $path,
        [parameter()][string] $method = 'GET',
        [parameter()][Hashtable] $params,
        [parameter()]$body,
        [parameter()][string] $v = "v2",
        [parameter()][Hashtable] $headers,
        [parameter()][bool]$returnResponse = $false, #,
        [parameter()][string] $keyName,
        [parameter()][ValidateRange(0, 10)][int] $maxRetries = $script:SumoRetryPolicy.MaxRetries
    )

    if (-not ($session -and $session.endpoint)) {
        throw "you must supply a valid session object to invoke-sumo"
    }

    if (-not $headers) {
        $headers = @{
            "content-type" = "application/json";
            "accept"       = "*/*";
            "isAdminMode"  = $session.isAdminMode
        }
    }

    $uri = (@($session.endpoint, "api/$v", $path) -join "/") -replace '//v', '/v'
    write-verbose "session: $($session.name) invoke_sumo $uri $method isAdminMode: $($session.isAdminMode)"
    if ($params) {
        $qStr = getQueryString($params)
        $uri += "?" + $qStr
    }

    Write-Verbose "headers:`n$(Hide-SumoSecrets $headers)"
    $request = @{
        Uri                = $uri
        Method             = $method
        WebSession         = $session.WebSession
        Headers            = $headers
        SkipHttpErrorCheck = $true
    }
    if ($body) {
        if ($body.gettype().Name -ne "String") {
            $contentType = $headers['content-type']
            if (-not $contentType -or $contentType -match '^application/json') {
                $body = $body | ConvertTo-Json -Depth 100 -Compress
            }
            else {
                Write-Verbose "custom body content passed as is due to content-type: $($headers['content-type'])"
            }
        }
        write-verbose "body: `n$(Hide-SumoSecrets $body)"
        $request['Body'] = $body
    }

    $response = _InvokeSumoWebRequestWithRetry -request $request -maxRetries $maxRetries

    if ($response.Content -is [string]) {
        Write-Verbose "response: $($response.StatusCode) $($response.StatusDescription)`n$(Hide-SumoSecrets $response.Content)"
    }
    else {
        Write-Verbose "response: $($response.StatusCode) $($response.StatusDescription) ($($response.RawContentLength) bytes non-text content)"
    }

    if ($response.statuscode -gt 399) {
        $errorInfo = _GetSumoApiErrorInfo -response $response -method $method -uri $uri
        Write-Error @errorInfo
        # backwards compatibility: callers have always received the response object on error
        return $response
    }

    if ($returnResponse) {
        Write-Verbose "returning whole response object"
        return $response
    }
    else {
        $r = $response.content | ConvertFrom-Json -Depth 100

        if ($r) {

            #Write-Verbose "`nResponse Content: `n$($response.content)"
            Write-Verbose "return object type: $($r.GetType().BaseType.name)"
            # often there is an embedded data object
            If ($r.GetType().BaseType.name -match "Array") { 
                return $r
            }
            elseif ( ($keyName) -and $r.$keyName) {
                Write-Verbose ('using keyName: ' + $keyName)
                return $r.$keyName
            }
            # TODO... convert all the upstream calls below here to -keyName 'key'
            # and remove this nasty code here.
            elseif ($r.data) { 
                return $r.data 
            }
            elseif ($r.collector) {
                return $r.collector
            }
            elseif ($r.collectors) {
                return $r.collectors
            }
            elseif ($r.sources) {
                return $r.sources
            }
            elseif ($r.source) {
                return $r.source
            }
            elseif ($r.apps) {
                return $r.apps
            }
            else {
                return $r
            }
        }
        else {
            Write-Verbose "null content object"
            return @()
        }
    }
    
}

<#
    .DESCRIPTION
    Returns a new object: a deep clone of -to (or of -from when -to is not given), optionally with
    properties copied from -from and with text substitutions applied. The inputs are never modified.

    with -from and -to
    copies the -props properties that exist on -from onto the clone of -to.

    with -replace_props, -replace_pattern, -with
    Text substitution of the properties listed, in regex mode (default) or with -replace_mode 'text' a plain text mode.
    If the property is a string the replace is vs the string value.
    Otherwise the replace is vs a 'json-ified' string of the property, which is then converted back from json.

    .PARAMETER from
    source object to copy -props from (typically a dashboard, source or collector).
    If -to is not given, -from is cloned as the base.

    .PARAMETER to
    target object to clone as the base of the result.

    .PARAMETER props
    properties to copy from -from to the clone of -to. Only properties that exist on -from are copied.

    .PARAMETER replace_props
    optional: property array in which to replace using replace_pattern and with.

    .PARAMETER replace_pattern
    requires replace_props
    pattern of text to replace. if property is string replacement is vs string, if not is vs a 'json-ified' verion of the object.

    .PARAMETER replace_mode
    requires replace_props
    'regex' (default) or any other value for plain text mode, e.g. 'text'

    .PARAMETER with
    requires replace_props
    text to replace with

    .EXAMPLE
    copy-proppy -to $my_dashboard -replace_props @('title','description') -replace_pattern 'test' -with 'prod'
    clone the dashboard and return a new object with replacements of text in title and description properties.

    .EXAMPLE
    copy-proppy -from $resource['source'] -to $resource['source2'] -props @("name")
    returns a clone of source2 with the name property copied from source.

    .OUTPUTS
    PSCustomObject.
#>
function copy-proppy {
    param (
        [Parameter(Mandatory = $false)] $from,
        [Parameter(Mandatory = $false)] $to,
        [Parameter(Mandatory = $false)] $props = @("filters", "manualPrefixRegexp", "defaultDateFormats", "name", "description"),
        [Parameter(Mandatory = $false)] $replace_props = @(),
        [Parameter(Mandatory = $false)] $replace_pattern,
        [Parameter(Mandatory = $false)] $replace_mode = 'regex',
        [Parameter(Mandatory = $false)] $with
    )

    if ($null -eq $from -and $null -eq $to) {
        throw "copy-proppy: supply -to (the object to clone) and/or -from"
    }

    # deep clone via JSON. -Depth 100 matches the rest of the module: nested objects such as dashboard
    # panels and layouts are deeper than 10 levels and would otherwise be silently truncated.
    $base = if ($null -ne $to) { $to } else { $from }
    $out = $base | ConvertTo-Json -Depth 100 | ConvertFrom-Json -Depth 100

    # copy properties from -from onto the clone of -to
    if ($null -ne $from -and $null -ne $to -and $props) {
        $source = $from | ConvertTo-Json -Depth 100 | ConvertFrom-Json -Depth 100
        $sourceNames = @($source.PSObject.Properties.Name)
        foreach ($p in $props) {
            if ($p -in $sourceNames) {
                $out | Add-Member -NotePropertyName $p -NotePropertyValue $source.$p -Force
            }
        }
    }

    # do replacements on properties if requested.
    foreach ($p in $replace_props) {
        if ($null -eq $out.$p) {
            Write-Verbose "copy-proppy: property '$p' is empty or missing, no replacement done"
            continue
        }
        if ($out.$p -is [string]) {
            if ($replace_mode -eq 'regex') {
                $out.$p = ($out.$p) -replace $replace_pattern, $with
            }
            else {
                $out.$p = ($out.$p).replace($replace_pattern, $with)
            }
        }
        else {
            Write-Verbose "copy-proppy: json replace on non-string property $p"
            $json = $out.$p | ConvertTo-Json -Depth 100
            $json = if ($replace_mode -eq 'regex') { $json -replace $replace_pattern, $with } else { $json.replace($replace_pattern, $with) }
            $out.$p = $json | ConvertFrom-Json -Depth 100
        }
    }

    # return a new object
    return $out
}

function convertSumoDecimalContentIdToHexId {
    param (
        [Parameter(Mandatory = $true)]$id
    )
    return ('{0:X16}' -f $id)
}


function New-MultipartBoundary {
    $boundary = [System.Guid]::NewGuid().ToString(); 
    return $boundary
}
function New-MultipartContent {
    param(
        [Parameter(Mandatory)]
        $FilePath,
        [string]$HeaderName = 'file',
        $boundary = [System.Guid]::NewGuid().ToString()
    )
    
    $fileBytes = [System.IO.File]::ReadAllBytes($FilePath);
    $fileEnc = [System.Text.Encoding]::GetEncoding('UTF-8').GetString($fileBytes);
   
    $LF = "`r`n";

    $bodyLines = ( 
        "--$boundary",
        "Content-Disposition: form-data; name=`"file`"; filename=`"$((Get-ChildItem $filepath).Name)`"",
        "Content-Type: application/octet-stream$LF",
        $fileEnc,
        "--$boundary--$LF" 
    ) -join $LF
    return (@{ "multipartBody" = $bodyLines; "boundary" = $boundary })
}

# returns the index of an array using name pattern for a list of objects or hashes.
function getArrayIndex ($array, $namePattern) {
    $i = -1
    foreach ($element in $array) { 
        $i = $i + 1
        If ($element.name -match $namePattern) {
            return $i
        }
    }
    return -1
}


<#
    .DESCRIPTION
    Sometimes it's handy to convert something to jaon and replace all occurrences of pattern A with string B
    That is what this function does.

    .PARAMETER in
    source string or PS Object. This will be converted to JSON before running substitutions.

    .PARAMETER substitutions
    an array of substitution hashes. Each hash should have a replace and with key.
    replace is the regular expression to match the replace text
    with is the string to substitute for the matching pattern.

    .EXAMPLE
    replace both foo with bar and red with blue in the object.
    batchReplace -in 'foo bar i have a red apple' -substitutions @(@{'replace'='foo';'with'='bar'},@{'replace'='red';'with'='blue'};)
    
    .OUTPUTS
    PSCustomObject.
#>

function batchReplace {
    param (
        [Parameter(Mandatory = $true)] $in,
        [Parameter(Mandatory = $true)][array]$substitutions
    )
    
    $json = $in | convertto-json -depth 100
    foreach ($sub in $substitutions) {
        if (-not $sub.contains('replace')) { 
            Write-Error "sub object missing replace in $($sub | out-string)"
            return $in
        }
        if (-not $sub.contains('with')) { 
            Write-Error "sub object missing with in $($sub | out-string)"
            return $in
        }

        $json = $json -replace $sub['replace'], $sub['with']
    }

    $out = $json | ConvertFrom-Json -Depth 100
    return $out
}
#endregion _core.ps1

#region accesskeys.ps1
# auto generated by srcgen accessKeys 11/17/2020 2:22:04 PM 


<#
    .DESCRIPTION
    /v1/accessKeys,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>


function Get-AccessKey {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "accessKeys" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/accessKeys,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function New-AccessKey {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "accessKeys" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/accessKeys/personal,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-AccessKeyPersonal {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "accessKeys/personal" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/accessKeys/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Remove-AccessKeyById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "accessKeys/$id" -method DELETE -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/accessKeys/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-AccessKeyById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "accessKeys/$id" -method PUT -session $sumo_session -v 'v1' -body $body )
 }
#endregion accesskeys.ps1

#region account.ps1
<#
    .DESCRIPTION
    /v1/account/status,get
    Get information related to the account's plan, pricing model, expiration and payment status.

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>


function Get-AccountStatus {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "account/status" -method GET -session $sumo_session -v 'v1')
 }

 <#
    .DESCRIPTION
    /v1/account/subdomain,get
    Get the configured subdomain.

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>

function Get-AccountSubdomain {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "account/subdomain" -method GET -session $sumo_session -v 'v1')
 }


  <#
    .DESCRIPTION
    /v1/account/usageForecast,get
    Get usage forecast with respect to last number of days specified. If nothing is provided for last number of days, the average of term period will be taken to do the forecast.

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>

function Get-AccountUsageForecast {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $numberOfDays 
    )

    if ($numberOfDays) {
        return (invoke-sumo -path "account/usageForecast" -method GET -session $sumo_session -v 'v1' -params @{ 'numberOfDays' = $numberOfDays })
    } else {
        return (invoke-sumo -path "account/usageForecast" -method GET -session $sumo_session -v 'v1')
    }
 }


<#
    .DESCRIPTION
    Start a content usage export job

    .PARAMETER startDate
    Start date, without the time, of the usage data to fetch. If no value is provided startDate is used as the start of the subscription.

    .PARAMETER endDate
    End date, without the time, of usage data to fetch. If no value is provided endDate is used as the end of the subscription.

    .PARAMETER groupBy
    specific grouping according to day, week, month. Day is default.

    .PARAMETER reportType
    standard|detailed|childDetailed

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER includeDeploymentCharge
    Default: False 
    Deployment charges will be applied to the returned usages csv if this is set to true and the organization is a part of Sumo Organizations as a child.

    .OUTPUTS
    jobId such as -2107214432225550922
#>
function Start-AccountUsageReport {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $false)][string] $startDate,
        [parameter(Mandatory = $false)][string] $endDate,        
        [parameter(Mandatory = $false)][string] $groupBy = 'day', 
        [parameter(Mandatory = $false)][string] $reportType = 'standard', 
        [parameter(Mandatory = $false)][string] $includeDeploymentCharge = 'false'
    )

    $p = @{}
    
    if ( $startDate) {
        $p['startDate'] = $startDate
    }

    if ( $endDate) {
        $p['endDate'] = $endDate
    }

    if ( $groupBy) {
        $p['groupBy'] = $groupBy
    }

    if ( $reportType) {
        $p['reportType'] = $reportType
    }

    if ( $includeDeploymentCharge) {
        $p['includeDeploymentCharge'] = $includeDeploymentCharge
    }

    return ( (invoke-sumo -path "account/usage/report" -method 'POST' -session $sumo_session -body $p -v 'v1').jobId)

}

 <#
    .DESCRIPTION
    /v1/account/usage/report/{jobId}/staus,get
    Get the report download URL and status using Job Id.
    If job is complete the returned object reportDownloadURL will contain the download link.

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER jobId
    id from start-AccountUsageReport job

    .OUTPUTS
    PSCustomObject.
#>

function Get-AccountUsageReportJobStatus {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $jobId 
    )

        return (invoke-sumo -path "account/usage/report/$jobId/status" -method GET -session $sumo_session -v 'v1')

 }
#endregion account.ps1

#region apps.ps1
# auto generated by srcgen apps 11/17/2020 2:22:04 PM 


<#
    .DESCRIPTION
    /v1/apps,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>


function Get-Apps {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "apps" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/apps/install/{jobId}/status,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER jobId
     jobId for get
 
     .EXAMPLE
     Get-AppInstallStatusById -jobId 87CDEA205F005A01

     .OUTPUTS
     PSCustomObject. with properties status, statusMessage,error
 #>
 
 
 function Get-AppInstallStatusById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$jobId
     )
     return (invoke-sumo -path "apps/install/$jobId/status" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/apps/{uuid},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER uuid
     uuid for get

     .EXAMPLE
     Get-AppById -uuid deadca25-5fa9-4620-812d-dced60b59ff8
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-AppById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$uuid
     )
     return (invoke-sumo -path "apps/$uuid" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/apps/{uuid}/install,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER uuid
     uuid for post
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
<#
    .DESCRIPTION
    /v1/apps/{uuid}/install,post

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER uuid
    uuid for post

    .PARAMETER body
    PSCustomObject body for post

    .OUTPUTS
    PSCustomObject.
#>

function New-AppInstallById {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$uuid,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "apps/$uuid/install" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
##################################  NON api-gen code ##################################################
<#
    .DESCRIPTION
    /v1/apps/{uuid}/install,post
    Starts a app install job by supplying params rather than a -body via New-AppInstallById 
    To see what apps can be installed use Get-apps and Get-appbyid

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER uuid
    uuid of the app.

    .PARAMETER name
    optional name, defaults to app name defined by uuid

    .PARAMETER description
    app description, defaults to appManifest.description defined by uuid

    .PARAMETER destinationFolderId
    destinationFolderId, defealts to personal folder

    .PARAMETER dataSourceValues
    required parameters for the app such as @{'Log data source' = '_sourcecategory=*'}

    .EXAMPLE
    Install the log analysis quickstart to your personal folder
    Install-SumoApp -uuid deadca25-5fa9-4620-812d-dced60b59ff8 -dataSourceValues @{'Log data source' = '_sourcecategory=*' }

    .OUTPUTS
    PSCustomObject containing ID of install job
#>

function Install-SumoApp {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$uuid,
        [parameter(mandatory = $false)]$name,
        [parameter(mandatory = $false)]$description,
        [parameter(mandatory = $false)]$destinationFolderId,
        [parameter(mandatory = $false)][hashtable]$dataSourceValues = @{'Log data source' = '_sourcecategory=*' }
    )

    # get the app by uuid first
    $app = (Get-AppById -uuid $uuid)
    if ($app.appDefinition) {
        $appDefinition =$app.appDefinition
        $appDefinition | Add-Member -NotePropertyName description -NotePropertyValue $app.appManifest.description
    } else {
        throw "get-appbyid for app $uuid failed. cannot continue with app install."
    }

    # construct the custom body object
    if ($name) { $appDefinition.name = $name }
    if ($description) { $appDefinition.description = $description }
    if ($dataSourceValues) { $appDefinition | Add-Member -NotePropertyName dataSourceValues -NotePropertyValue $dataSourceValues } 
    if ($destinationFolderId) {
        $appDefinition | Add-Member -NotePropertyName destinationFolderId -NotePropertyValue $destinationFolderId 
    }
    else {
        $appDefinition | Add-Member -NotePropertyName destinationFolderId -NotePropertyValue (Get-PersonalFolder).id
    }

    Write-Verbose ($appDefinition |ConvertTo-Json)
    return (invoke-sumo -path "apps/$uuid/install" -method POST -session $sumo_session -v 'v1' -body $appDefinition )
}
#endregion apps.ps1

#region collectors.ps1
# Collector Management API (v1): collectors, upgrades and bulk source changes.
# Single-source functions (New-Source, Set-Source, Remove-Source) are in sources.ps1.
# See docs/collectors.md for usage, and docs/dev/collectors-enhancement-plan.md for the design.

# ================================================================ private helpers
# Functions whose name starts with '_' are not exported by _build.ps1.

# private: calls invoke-sumo for a v1 API and returns a result object with a reliable success flag.
# Returns [pscustomobject]@{ Ok; StatusCode; Content (parsed JSON or $null); ETag; Message; Response }.
# Sends the full default header set plus If-Match when -etag is given (invoke-sumo replaces all default
# headers when -headers is passed). Retries (429/5xx) and error parsing come from invoke-sumo itself.
function _InvokeSumoV1 {
    param(
        [SumoAPISession] $session,
        [Parameter(Mandatory)][string] $path,
        [string] $method = 'GET',
        [hashtable] $params,
        $body,
        [hashtable] $headers,
        [string] $etag
    )
    if (-not ($session -and $session.endpoint)) {
        throw 'not connected to Sumo Logic: run new-ContentSession first, or pass -sumo_session'
    }
    $h = @{
        'content-type' = 'application/json'
        'accept'       = '*/*'
        'isAdminMode'  = $session.isAdminMode
    }
    if ($headers) { foreach ($k in $headers.Keys) { $h[$k] = $headers[$k] } }
    if ($etag) { $h['If-Match'] = $etag }

    $call = @{ session = $session; path = $path; method = $method; v = 'v1'; headers = $h; returnResponse = $true }
    if ($params -and $params.Count) { $call['params'] = $params }
    if ($null -ne $body) { $call['body'] = $body }

    $apiErrors = $null
    $response = invoke-sumo @call -ErrorAction SilentlyContinue -ErrorVariable apiErrors

    $status = if ($response) { [int]$response.StatusCode } else { 0 }
    $content = $null
    if ($response -and $response.Content -is [string] -and $response.Content -match '^\s*[\{\[]') {
        try { $content = $response.Content | ConvertFrom-Json -Depth 100 -ErrorAction Stop } catch { $content = $null }
    }
    $etagValue = $null
    if ($response -and $response.Headers) {
        foreach ($k in @($response.Headers.Keys)) {
            if ($k -ieq 'ETag') { $etagValue = "$(@($response.Headers[$k])[0])"; break }
        }
    }
    $ok = $status -ge 200 -and $status -lt 300
    $message = $null
    if (-not $ok) {
        $message = if ($apiErrors) { $apiErrors[0].Exception.Message } elseif ($status) { "$method $path returned HTTP $status" } else { "$method $path failed: no response" }
    }
    [pscustomobject]@{
        Ok         = $ok
        StatusCode = $status
        Content    = $content
        ETag       = $etagValue
        Message    = $message
        Response   = $response
    }
}

# private: GET a v1 object and its ETag. Returns @{ Object; ETag } and throws on error.
# -key is the wrapper property to unwrap, e.g. 'collector' or 'source'.
function _GetSumoV1WithEtag {
    param(
        [SumoAPISession] $session,
        [Parameter(Mandatory)][string] $path,
        [Parameter(Mandatory)][string] $key
    )
    $r = _InvokeSumoV1 -session $session -path $path
    if (-not $r.Ok) { throw $r.Message }
    if (-not $r.ETag) { throw "GET $path did not return an ETag header, which is needed for the update (If-Match)" }
    return @{ Object = $r.Content.$key; ETag = $r.ETag }
}

# private: returns the body in the wrapped form the v1 API expects, e.g. { "source": { ... } }.
# Accepts a wrapped or bare object or hashtable, a JSON string, or -Path to a .json file. The input is
# deep cloned, so callers' objects are never modified. Arrays are rejected: the API takes one item per call.
function _ConvertToSumoBody {
    param(
        $InputObject,
        [string] $Path,
        [Parameter(Mandatory)][ValidateSet('source', 'collector')][string] $Root
    )
    if ($Path) {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "file not found: $Path" }
        $InputObject = Get-Content -LiteralPath $Path -Raw
    }
    if ($null -eq $InputObject) { throw "a $Root body is required (-Body or -Path)" }

    if ($InputObject -is [string]) {
        try { $obj = ConvertFrom-Json -InputObject $InputObject -Depth 100 -NoEnumerate -ErrorAction Stop }
        catch { throw "the $Root body is not valid JSON: $($_.Exception.Message)" }
    }
    elseif ($InputObject -is [System.Collections.IList]) {
        $obj = $InputObject
    }
    else {
        $obj = ConvertTo-Json -InputObject $InputObject -Depth 100 | ConvertFrom-Json -Depth 100 -NoEnumerate
    }
    if ($obj -is [System.Collections.IList]) {
        throw "the $Root body is an array. The API takes one $Root per call; pass a single object."
    }

    $names = @($obj.PSObject.Properties.Name)
    if ($names -contains "${Root}s") {
        throw "the $Root body has a '${Root}s' list. The API takes one $Root per call; pass a single '$Root' object."
    }
    $inner = if ($names -contains $Root -and $obj.$Root -is [pscustomobject]) { $obj.$Root } else { $obj }
    return [pscustomobject]@{ $Root = $inner }
}

# private: pages through a v1 list endpoint with limit/offset until a short page is returned, emitting
# each item. -key is the property that holds the list, e.g. 'collectors'. Throws on an API error, so
# callers never act on a silently truncated list.
function _GetSumoV1Paged {
    param(
        [SumoAPISession] $session,
        [Parameter(Mandatory)][string] $path,
        [hashtable] $params = @{},
        [string] $key = 'collectors',
        [ValidateRange(1, 1000)][int] $pageSize = 1000
    )
    $offset = 0
    $total = 0
    try {
        while ($true) {
            $p = @{} + $params
            $p['limit'] = $pageSize
            $p['offset'] = $offset
            Write-Progress -Id 1 -Activity "GET $path" -Status "$total items so far (offset $offset)"
            $r = _InvokeSumoV1 -session $session -path $path -params $p
            if (-not $r.Ok) { throw $r.Message }
            $items = @($r.Content.$key | Where-Object { $null -ne $_ })
            $total += $items.Count
            $items
            if ($items.Count -lt $pageSize) { break }
            $offset += $pageSize
        }
    }
    finally {
        Write-Progress -Id 1 -Activity "GET $path" -Completed
    }
}

# private: upgrade task status code to name. Anything not in the map is treated as failed by callers.
function _UpgradeStatusName {
    param([int] $code)
    switch ($code) {
        0 { 'NotStarted' }
        1 { 'Pending' }
        2 { 'Succeeded' }
        3 { 'Failed' }
        6 { 'Progressing' }
        default { "Unknown($code)" }
    }
}

# private: '19.541-5' -> [version]'19.541.5' so versions sort numerically. $null if not in that format.
function _ConvertToCollectorVersion {
    param([string] $version)
    if ($version -match '^(\d+)\.(\d+)-(\d+)$') { return [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])" }
    return $null
}

# private: the current UTC time. A function so unit tests can mock the clock.
function _GetSumoUtcNow { [datetime]::UtcNow }

# private: returns a collector object for pipeline input that is either a collector or an id.
# Returns $null (and the reason in -reason) when an id can't be found.
function _ResolveCollector {
    param(
        [SumoAPISession] $session,
        $InputObject,
        [ref] $reason
    )
    if ($null -eq $InputObject) { $reason.Value = 'empty input'; return $null }
    if ($InputObject.PSObject.Properties['id'] -and $InputObject.PSObject.Properties['collectorType']) { return $InputObject }
    $id = if ($InputObject.PSObject.Properties['id']) { $InputObject.id } else { "$InputObject" }
    $r = _InvokeSumoV1 -session $session -path "collectors/$id"
    if ($r.Ok -and $r.Content.collector) { return $r.Content.collector }
    $reason.Value = $r.Message
    return $null
}

# private: why a collector can't have its sources changed by the API, or $null if it can.
function _GetSourceIneligibleReason {
    param($collector)
    switch ("$($collector.collectorType)") {
        'Hosted' { return $null }
        'Installable' {
            if (-not $collector.alive) { return 'collector is offline' }
            if ("$($collector.sourceSyncMode)" -ne 'UI') {
                return "collector sources are managed by local JSON configuration (sourceSyncMode: $($collector.sourceSyncMode)), not the API"
            }
            return $null
        }
        default { return "collector type '$($collector.collectorType)' is not supported" }
    }
}

# private: result object for the bulk source functions.
function _NewSourceResult {
    param($collector, [string] $sourceName, $sourceId, [string] $status, [string] $message)
    [pscustomobject]@{
        CollectorName = $collector.name
        CollectorId   = $collector.id
        SourceName    = $sourceName
        SourceId      = $sourceId
        Status        = $status
        Message       = $message
    }
}

# private: millisecond pause between calls in bulk loops (rate limiting).
function _WaitThrottle {
    param([int] $ms)
    if ($ms -gt 0) { Start-Sleep -Milliseconds $ms }
}

# ================================================================ listing and selection

<#
    .DESCRIPTION
    GET /v1/collectors. Without -All, returns one page (default limit 100), as before.

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER limit
    Page size, max 1000. Ignored with -All.

    .PARAMETER offset
    Page offset. Ignored with -All.

    .PARAMETER All
    Page through and return every collector.

    .PARAMETER Filter
    API side filter: installed, hosted, dead or alive.

    .EXAMPLE
    get-collectors -All -Filter installed

    .OUTPUTS
    PSCustomObject. returns list
#>
function get-collectors {
    [CmdletBinding()]
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $v = "v1",
        [parameter()][ValidateRange(1, 1000)][int] $limit = 100,
        [parameter()][ValidateRange(0, [int]::MaxValue)][int] $offset = 0,
        [parameter()][switch] $All,
        [parameter()][ValidateSet('installed', 'hosted', 'dead', 'alive')][string] $Filter
    )
    $params = @{}
    if ($Filter) { $params['filter'] = $Filter }
    if ($All) {
        return _GetSumoV1Paged -session $sumo_session -path 'collectors' -params $params -key 'collectors'
    }
    $params['limit'] = $limit
    $params['offset'] = $offset
    return (invoke-sumo -path "collectors" -session $sumo_session -v $v -params $params)
}


<#
    .DESCRIPTION
    GET /v1/collectors/offline: installed collectors that are offline.

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER AliveBeforeDays
    Only collectors last seen alive more than this many days ago (1-100). API default 100.

    .PARAMETER limit
    Page size, max 1000. Ignored with -All.

    .PARAMETER offset
    Page offset. Ignored with -All.

    .PARAMETER All
    Page through and return every offline collector.

    .EXAMPLE
    get-offlineCollectors -All -AliveBeforeDays 30

    .OUTPUTS
    PSCustomObject. returns list
#>
function get-offlineCollectors {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'existing public name, kept for compatibility')]
    [CmdletBinding()]
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $v = "v1",
        [parameter()][ValidateRange(1, 100)][int] $AliveBeforeDays,
        [parameter()][ValidateRange(1, 1000)][int] $limit,
        [parameter()][ValidateRange(0, [int]::MaxValue)][int] $offset,
        [parameter()][switch] $All
    )
    $params = @{}
    if ($PSBoundParameters.ContainsKey('AliveBeforeDays')) { $params['aliveBeforeDays'] = $AliveBeforeDays }
    if ($All) {
        return _GetSumoV1Paged -session $sumo_session -path 'collectors/offline' -params $params -key 'collectors'
    }
    if ($PSBoundParameters.ContainsKey('limit')) { $params['limit'] = $limit }
    if ($PSBoundParameters.ContainsKey('offset')) { $params['offset'] = $offset }
    $r = _InvokeSumoV1 -session $sumo_session -path 'collectors/offline' -params $params
    if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)"; return }
    return @($r.Content.collectors)
}

<#
    .DESCRIPTION
    get /v1/collectors/{id}

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>
function get-collectorById {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $v = "v1",
        [parameter(Mandatory = $true)] $id

    )
    return (invoke-sumo -path "collectors/$id" -session $sumo_session -v $v ) #.collector
}


<#
    .DESCRIPTION
    get /v1/collectors/name/[name]

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>
function get-collectorByName {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $v = "v1",
        [parameter(Mandatory = $true)][string] $Name

    )
    $encodedName = [System.Web.HttpUtility]::UrlEncode($name)
    return (invoke-sumo -path "collectors/name/$encodedName/" -session $sumo_session -v $v )
}

<#
    .DESCRIPTION
    Filters collectors from the pipeline on the client side. Every parameter given must match (AND),
    and each collector is output at most once. Name, Category and Version accept -like wildcards.

    .PARAMETER Collector
    Collector objects, usually from get-collectors -All.

    .PARAMETER Name
    Collector name, wildcards allowed, e.g. 'prod-*'. Several values match any of them.

    .PARAMETER Category
    Collector category, wildcards allowed.

    .PARAMETER Version
    collectorVersion, wildcards allowed, e.g. '19.4*'.

    .PARAMETER Id
    One or more collector ids.

    .PARAMETER CollectorType
    Installable or Hosted.

    .PARAMETER Alive
    $true for online collectors, $false for offline ones.

    .PARAMETER SourceSyncMode
    UI (cloud managed) or Json (local configuration file).

    .PARAMETER FilterScript
    Any other test, with the collector as $_, e.g. { $_.osName -like 'Windows*' }

    .EXAMPLE
    get-collectors -All | Find-Collector -Name 'prod-*' -Alive $true

    .EXAMPLE
    get-collectors -All | Find-Collector -Id 1234567,1726010

    .OUTPUTS
    PSCustomObject. The matching collectors, unchanged.
#>
function Find-Collector {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline)][object[]] $Collector,
        [string[]] $Name,
        [string[]] $Category,
        [string[]] $Version,
        [string[]] $Id,
        [ValidateSet('Installable', 'Hosted')][string] $CollectorType,
        [bool] $Alive,
        [ValidateSet('UI', 'Json')][string] $SourceSyncMode,
        [scriptblock] $FilterScript
    )
    begin {
        $seen = [System.Collections.Generic.HashSet[string]]::new()
        $checkAlive = $PSBoundParameters.ContainsKey('Alive')
        function likeAny($value, [string[]] $patterns) {
            foreach ($p in $patterns) { if ("$value" -like $p) { return $true } }
            return $false
        }
    }
    process {
        foreach ($c in $Collector) {
            if ($null -eq $c) { continue }
            if ($Name -and -not (likeAny $c.name $Name)) { continue }
            if ($Category -and -not (likeAny $c.category $Category)) { continue }
            if ($Version -and -not (likeAny $c.collectorVersion $Version)) { continue }
            if ($Id -and "$($c.id)" -notin $Id) { continue }
            if ($CollectorType -and "$($c.collectorType)" -ne $CollectorType) { continue }
            if ($checkAlive -and [bool]$c.alive -ne $Alive) { continue }
            if ($SourceSyncMode -and "$($c.sourceSyncMode)" -ne $SourceSyncMode) { continue }
            if ($FilterScript -and -not (@($c | Where-Object -FilterScript $FilterScript).Count)) { continue }
            # all conditions passed; emit each collector once
            if ($seen.Add("$($c.id)")) { $c }
        }
    }
}

<#
    .DESCRIPTION
    Version report for installed collectors (sumo_mgmt.py -listVersions). Uses the collectors from the
    pipeline, or every installed collector if there is no pipeline input. Hosted collectors are ignored.

    .PARAMETER Collector
    Collector objects. Default: get-collectors -All -Filter installed.

    .PARAMETER Summary
    Output one row per version with counts, and whether it is the latest version (Get-CollectorLatestVersion).

    .EXAMPLE
    Get-CollectorVersionReport | Format-Table

    .EXAMPLE
    Get-CollectorVersionReport -Summary

    .OUTPUTS
    PSCustomObject. Name, Id, Version, Category, SourceSyncMode, Alive, LastSeenAlive, OsName.
    With -Summary: Version, Count, Alive, Offline, IsLatest.
#>
function Get-CollectorVersionReport {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline)][object[]] $Collector,
        [switch] $Summary,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin { $list = [System.Collections.Generic.List[object]]::new() }
    process { foreach ($c in $Collector) { if ($null -ne $c) { $list.Add($c) } } }
    end {
        if (-not $MyInvocation.ExpectingInput -and -not $PSBoundParameters.ContainsKey('Collector')) {
            $list.AddRange([object[]]@(get-collectors -All -Filter installed -sumo_session $sumo_session))
        }
        $rows = foreach ($c in $list) {
            if ("$($c.collectorType)" -ne 'Installable') { continue }
            [pscustomobject]@{
                Name           = $c.name
                Id             = $c.id
                Version        = $c.collectorVersion
                Category       = $c.category
                SourceSyncMode = $c.sourceSyncMode
                Alive          = $c.alive
                LastSeenAlive  = if ($c.lastSeenAlive) { [DateTimeOffset]::FromUnixTimeMilliseconds([long]$c.lastSeenAlive).UtcDateTime } else { $null }
                OsName         = $c.osName
            }
        }
        if (-not $Summary) { return $rows }

        $latest = Get-CollectorLatestVersion -sumo_session $sumo_session
        $rows | Group-Object Version | ForEach-Object {
            [pscustomobject]@{
                Version  = $_.Name
                Count    = $_.Count
                Alive    = @($_.Group | Where-Object Alive).Count
                Offline  = @($_.Group | Where-Object { -not $_.Alive }).Count
                IsLatest = $_.Name -eq $latest
            }
        } | Sort-Object { _ConvertToCollectorVersion $_.Version } -Descending
    }
}

# ================================================================ upgrades

<#
    .DESCRIPTION
    GET /v1/collectors/upgrades/targets: versions installed collectors can be upgraded or downgraded to.
    The API can list a version more than once (one list per release line); the output has each version
    once, sorted oldest first, with latest = $true if any entry for it is marked latest.

    .EXAMPLE
    Get-CollectorUpgradeTarget | Where-Object latest

    .OUTPUTS
    PSCustomObject. version, latest
#>
function Get-CollectorUpgradeTarget {
    [CmdletBinding()]
    param([SumoAPISession] $sumo_session = $sumo_session)
    $r = _InvokeSumoV1 -session $sumo_session -path 'collectors/upgrades/targets'
    if (-not $r.Ok) { throw $r.Message }
    @($r.Content.targets) | Group-Object version | ForEach-Object {
        [pscustomobject]@{
            version = $_.Name
            latest  = [bool](@($_.Group | Where-Object latest).Count)
        }
    } | Sort-Object { _ConvertToCollectorVersion $_.version }, version
}

<#
    .DESCRIPTION
    Returns the latest collector version (the upgrade target marked latest). When more than one version
    is marked latest (the API can return two release lines), the highest is returned. Throws if none is.

    .EXAMPLE
    Get-CollectorLatestVersion

    .OUTPUTS
    String. e.g. 19.541-5
#>
function Get-CollectorLatestVersion {
    [CmdletBinding()]
    [OutputType([string])]
    param([SumoAPISession] $sumo_session = $sumo_session)
    $latest = @(Get-CollectorUpgradeTarget -sumo_session $sumo_session | Where-Object latest)
    if (-not $latest) { throw "the collector upgrade targets API did not mark any version as latest" }
    return ($latest | Sort-Object { _ConvertToCollectorVersion $_.version } | Select-Object -Last 1).version
}

<#
    .DESCRIPTION
    GET /v1/collectors/upgrades/collectors: installed collectors that can be upgraded (or downgraded) now.
    The API only returns collectors that are alive, installable and not already upgrading.

    .PARAMETER ToVersion
    Only collectors that can move to this version. A version, or 'latest'. API default: the latest version.

    .EXAMPLE
    Get-UpgradableCollector -ToVersion latest

    .OUTPUTS
    PSCustomObject. collectors
#>
function Get-UpgradableCollector {
    [CmdletBinding()]
    param(
        [string] $ToVersion,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    $params = @{}
    if ($ToVersion) {
        if ($ToVersion -eq 'latest') { $ToVersion = Get-CollectorLatestVersion -sumo_session $sumo_session }
        $params['toVersion'] = $ToVersion
    }
    _GetSumoV1Paged -session $sumo_session -path 'collectors/upgrades/collectors' -params $params -key 'collectors'
}

<#
    .DESCRIPTION
    POST /v1/collectors/upgrades: starts an upgrade (or downgrade) of one collector. Does not wait.
    Pipe the output to Get-CollectorUpgradeStatus to check progress, or use Invoke-CollectorUpgrade
    to upgrade many collectors in batches and wait for them.

    .PARAMETER Id
    Collector id. Accepts collector objects from the pipeline.

    .PARAMETER ToVersion
    A version, or 'latest'.

    .EXAMPLE
    Start-CollectorUpgrade -Id 123 -ToVersion latest | Get-CollectorUpgradeStatus

    .OUTPUTS
    PSCustomObject. UpgradeId, CollectorId, ToVersion
#>
function Start-CollectorUpgrade {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, ValueFromPipelineByPropertyName)][Alias('CollectorId')] $Id,
        [Parameter(Mandatory)][string] $ToVersion,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin {
        $version = if ($ToVersion -eq 'latest') { Get-CollectorLatestVersion -sumo_session $sumo_session } else { $ToVersion }
    }
    process {
        if (-not $PSCmdlet.ShouldProcess("collector $Id", "upgrade to $version")) { return }
        $r = _InvokeSumoV1 -session $sumo_session -path 'collectors/upgrades' -method POST -body @{ collectorId = [long]$Id; toVersion = $version }
        if (-not $r.Ok -or -not $r.Content.id) {
            Write-Error -Message $(if ($r.Message) { $r.Message } else { "upgrade of collector $Id returned no upgrade id" }) -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $Id
            return
        }
        [pscustomobject]@{ UpgradeId = $r.Content.id; CollectorId = $Id; ToVersion = $version }
    }
}

<#
    .DESCRIPTION
    GET /v1/collectors/upgrades/{upgradeId}: the state of an upgrade task, with StatusName added
    (NotStarted, Pending, Succeeded, Failed, Progressing).

    .PARAMETER UpgradeId
    Upgrade task id. Accepts Start-CollectorUpgrade output from the pipeline.

    .EXAMPLE
    Start-CollectorUpgrade -Id 123 -ToVersion latest | Get-CollectorUpgradeStatus

    .OUTPUTS
    PSCustomObject. id, collectorId, toVersion, requestTime, status, message, StatusName
#>
function Get-CollectorUpgradeStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipelineByPropertyName)] $UpgradeId,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    process {
        $r = _InvokeSumoV1 -session $sumo_session -path "collectors/upgrades/$UpgradeId"
        if (-not $r.Ok -or -not $r.Content.upgrade) {
            Write-Error -Message $(if ($r.Message) { $r.Message } else { "no upgrade object returned for $UpgradeId" }) -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $UpgradeId
            return
        }
        $u = $r.Content.upgrade
        $u | Add-Member -NotePropertyName StatusName -NotePropertyValue (_UpgradeStatusName ([int]$u.status)) -Force -PassThru
    }
}

<#
    .DESCRIPTION
    Upgrades (or downgrades) installed collectors in batches and waits for each batch to finish
    (sumo_mgmt.py -upgrade). Outputs one result object per collector.

    Steps: resolves 'latest' once; skips collectors already at the version and collectors the API does not
    list as upgradable to it; asks for confirmation once for the whole job; then for each batch starts the
    upgrades and polls them until they finish or -TimeoutMinutes passes. After a batch with any failures it
    stops (the remaining collectors are reported as Skipped) unless -ContinueOnBatchFailure is set, so a
    first small batch acts as a canary.

    .PARAMETER Collector
    Collectors (objects or ids) from the pipeline. Default: every upgradable collector.

    .PARAMETER ToVersion
    A version such as 19.541-5, or 'latest'.

    .PARAMETER BatchSize
    Collectors per batch, 1-100. Default 10.

    .PARAMETER PollSeconds
    Seconds between status checks. Default 10.

    .PARAMETER TimeoutMinutes
    Maximum wait per batch. Unfinished upgrades are reported as TimedOut. Default 30.

    .PARAMETER ThrottleMs
    Pause between API calls, to stay under the API rate limit. Default 250.

    .PARAMETER ContinueOnBatchFailure
    Carry on with the next batch even if a batch had Failed, TimedOut or Unresponsive upgrades.

    .PARAMETER Force
    Don't ask for confirmation (same as -Confirm:$false).

    .EXAMPLE
    Invoke-CollectorUpgrade -ToVersion latest -WhatIf

    .EXAMPLE
    get-collectors -All | Find-Collector -Name 'canary-*' | Invoke-CollectorUpgrade -ToVersion latest -BatchSize 5

    .EXAMPLE
    Get-UpgradableCollector | Invoke-CollectorUpgrade -ToVersion 19.541-5 -Force | Export-Csv ./upgrade-results.csv

    .OUTPUTS
    PSCustomObject. Name, Id, FromVersion, ToVersion, UpgradeId, Status, Message, Batch, StartedAt, CompletedAt.
    Status is Success, Failed, Skipped, NotFound, Unresponsive, TimedOut or WhatIf. Times are UTC.
#>
function Invoke-CollectorUpgrade {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(ValueFromPipeline)][object[]] $Collector,
        [Parameter(Mandatory)][string] $ToVersion,
        [ValidateRange(1, 100)][int] $BatchSize = 10,
        [ValidateRange(1, 3600)][int] $PollSeconds = 10,
        [ValidateRange(1, 1440)][int] $TimeoutMinutes = 30,
        [ValidateRange(0, 60000)][int] $ThrottleMs = 250,
        [switch] $ContinueOnBatchFailure,
        [switch] $Force,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin {
        if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
        $version = if ($ToVersion -eq 'latest') { Get-CollectorLatestVersion -sumo_session $sumo_session } else { $ToVersion }
        Write-Verbose "target version: $version"
        $inputList = [System.Collections.Generic.List[object]]::new()
    }
    process { foreach ($c in $Collector) { if ($null -ne $c) { $inputList.Add($c) } } }
    end {
        $upgradable = @(Get-UpgradableCollector -ToVersion $version -sumo_session $sumo_session)
        $upgradableById = @{}
        foreach ($u in $upgradable) { $upgradableById["$($u.id)"] = $u }
        if (-not $MyInvocation.ExpectingInput -and -not $PSBoundParameters.ContainsKey('Collector')) {
            $inputList = [System.Collections.Generic.List[object]]::new([object[]]$upgradable)
        }

        $results = [System.Collections.Generic.List[object]]::new()
        $todo = [System.Collections.Generic.List[object]]::new()
        $seen = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($item in $inputList) {
            $c = $null
            $idText = if ($item.PSObject.Properties['id']) { "$($item.id)" } else { "$item" }
            if ($upgradableById.ContainsKey($idText)) { $c = $upgradableById[$idText] }
            else { $reason = ''; $c = _ResolveCollector -session $sumo_session -InputObject $item -reason ([ref]$reason) }
            $result = [pscustomobject]@{
                Name        = $c.name
                Id          = if ($c) { $c.id } else { $idText }
                FromVersion = $c.collectorVersion
                ToVersion   = $version
                UpgradeId   = $null
                Status      = $null
                Message     = $null
                Batch       = $null
                StartedAt   = $null
                CompletedAt = $null
            }
            if (-not $seen.Add("$($result.Id)")) { continue }
            if (-not $c) { $result.Status = 'NotFound'; $result.Message = $reason }
            elseif ("$($c.collectorVersion)" -eq $version) { $result.Status = 'Skipped'; $result.Message = "already at version $version" }
            elseif (-not $upgradableById.ContainsKey("$($c.id)")) {
                $result.Status = 'Skipped'; $result.Message = "not upgradable to $version (offline, hosted, already upgrading, or not eligible)"
            }
            else { $todo.Add($result); continue }
            $results.Add($result)
        }
        # report the skipped ones straight away
        $results

        if (-not $todo.Count) { Write-Verbose 'no collectors to upgrade'; return }
        $batchCount = [math]::Ceiling($todo.Count / $BatchSize)
        if (-not $PSCmdlet.ShouldProcess("$($todo.Count) collector(s)", "Upgrade to $version in $batchCount batch(es) of up to $BatchSize")) {
            foreach ($t in $todo) {
                if ($WhatIfPreference) { $t.Status = 'WhatIf'; $t.Message = "would upgrade from $($t.FromVersion) to $version" }
                else { $t.Status = 'Skipped'; $t.Message = 'not confirmed' }
                $t
            }
            return
        }

        $stop = $false
        $terminal = @('Success', 'Failed', 'TimedOut', 'Unresponsive')
        for ($b = 0; $b -lt $batchCount; $b++) {
            $batch = @($todo | Select-Object -Skip ($b * $BatchSize) -First $BatchSize)
            if ($stop) {
                foreach ($t in $batch) { $t.Status = 'Skipped'; $t.Message = 'not started: an earlier batch had failures (see -ContinueOnBatchFailure)'; $t }
                continue
            }
            $activity = "Upgrading collectors to $version"
            Write-Progress -Id 2 -Activity $activity -Status "batch $($b + 1) of $batchCount" -PercentComplete ([int](100 * $b / $batchCount))

            foreach ($t in $batch) {
                $t.Batch = $b + 1
                $t.StartedAt = _GetSumoUtcNow
                $r = _InvokeSumoV1 -session $sumo_session -path 'collectors/upgrades' -method POST -body @{ collectorId = [long]$t.Id; toVersion = $version }
                if ($r.Ok -and $r.Content.id) {
                    $t.UpgradeId = $r.Content.id
                    $t.Status = 'InProgress'
                    Write-Verbose "$(_GetSumoUtcNow) batch $($b + 1): started upgrade $($t.UpgradeId) for $($t.Name) ($($t.Id))"
                }
                else {
                    $t.Status = 'Failed'
                    $t.Message = if ($r.Message) { $r.Message } else { 'upgrade request returned no upgrade id' }
                    $t.CompletedAt = _GetSumoUtcNow
                }
                _WaitThrottle $ThrottleMs
            }

            $deadline = (_GetSumoUtcNow).AddMinutes($TimeoutMinutes)
            $errorCounts = @{}
            $pending = @($batch | Where-Object Status -eq 'InProgress')
            while ($pending) {
                Start-Sleep -Seconds $PollSeconds
                foreach ($t in $pending) {
                    $s = _InvokeSumoV1 -session $sumo_session -path "collectors/upgrades/$($t.UpgradeId)"
                    if (-not $s.Ok -or -not $s.Content.upgrade) {
                        $errorCounts[$t.UpgradeId] = 1 + [int]$errorCounts[$t.UpgradeId]
                        Write-Verbose "status check $($errorCounts[$t.UpgradeId]) failed for $($t.Name): $($s.Message)"
                        if ($errorCounts[$t.UpgradeId] -ge 3) {
                            $t.Status = 'Unresponsive'
                            $t.Message = "3 status checks in a row failed; last error: $($s.Message)"
                            $t.CompletedAt = _GetSumoUtcNow
                        }
                    }
                    else {
                        $errorCounts[$t.UpgradeId] = 0
                        $u = $s.Content.upgrade
                        $code = [int]$u.status
                        $name = _UpgradeStatusName $code
                        switch ($code) {
                            2 { $t.Status = 'Success'; $t.Message = $u.message; $t.CompletedAt = _GetSumoUtcNow }
                            { $_ -in 0, 1, 6 } { $t.Message = $name }
                            default {
                                $t.Status = 'Failed'
                                $t.Message = (@($name, $u.message) | Where-Object { $_ }) -join ': '
                                $t.CompletedAt = _GetSumoUtcNow
                            }
                        }
                        Write-Verbose "$(_GetSumoUtcNow) $($t.Name): $name $($u.message)"
                    }
                    _WaitThrottle $ThrottleMs
                }
                $pending = @($batch | Where-Object Status -eq 'InProgress')
                $done = @($batch | Where-Object { $_.Status -in $terminal }).Count
                Write-Progress -Id 3 -ParentId 2 -Activity "batch $($b + 1)" -Status "$done of $($batch.Count) finished" -PercentComplete ([int](100 * $done / $batch.Count))
                if ($pending -and (_GetSumoUtcNow) -ge $deadline) {
                    foreach ($t in $pending) {
                        $t.Status = 'TimedOut'
                        $t.Message = "not finished after $TimeoutMinutes minute(s); last state: $($t.Message)"
                        $t.CompletedAt = _GetSumoUtcNow
                    }
                    $pending = @()
                }
            }
            Write-Progress -Id 3 -Activity "batch $($b + 1)" -Completed
            $batch

            if (-not $ContinueOnBatchFailure -and @($batch | Where-Object { $_.Status -in 'Failed', 'TimedOut', 'Unresponsive' }).Count) {
                if ($b -lt $batchCount - 1) { Write-Warning "batch $($b + 1) had failures; stopping. Use -ContinueOnBatchFailure to carry on." }
                $stop = $true
            }
        }
        Write-Progress -Id 2 -Activity "Upgrading collectors to $version" -Completed
    }
}

# ================================================================ sources on many collectors

<#
    .DESCRIPTION
    Lists the sources on each collector from the pipeline (sumo_mgmt.py -getSources), one flat row per source.

    .PARAMETER Collector
    Collectors (objects or ids) from the pipeline.

    .PARAMETER IncludeDefinition
    Add the full source object as a Definition property.

    .PARAMETER ThrottleMs
    Pause between collectors. Default 250.

    .EXAMPLE
    get-collectors -All | Find-Collector -Name 'web-*' | Get-CollectorSource | Format-Table

    .OUTPUTS
    PSCustomObject. CollectorId, CollectorName, SourceId, Name, SourceType, Category, Alive (and Definition)
#>
function Get-CollectorSource {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)][object[]] $Collector,
        [switch] $IncludeDefinition,
        [ValidateRange(0, 60000)][int] $ThrottleMs = 250,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin { $first = $true }
    process {
        foreach ($item in $Collector) {
            if (-not $first) { _WaitThrottle $ThrottleMs }
            $first = $false
            $reason = ''
            $c = _ResolveCollector -session $sumo_session -InputObject $item -reason ([ref]$reason)
            if (-not $c) { Write-Error -Message "collector $item not found: $reason" -TargetObject $item; continue }
            $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$($c.id)/sources"
            if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $c; continue }
            foreach ($s in @($r.Content.sources)) {
                if ($null -eq $s) { continue }
                $row = [ordered]@{
                    CollectorId   = $c.id
                    CollectorName = $c.name
                    SourceId      = $s.id
                    Name          = $s.name
                    SourceType    = $s.sourceType
                    Category      = $s.category
                    Alive         = $s.alive
                }
                if ($IncludeDefinition) { $row['Definition'] = $s }
                [pscustomobject]$row
            }
        }
    }
}

<#
    .DESCRIPTION
    Adds one source to each collector from the pipeline (sumo_mgmt.py -addSource). Outputs one result per collector.

    Only collectors whose sources the API can change are used: hosted collectors, and installed collectors
    that are alive with sourceSyncMode UI (cloud managed). Others are reported as Skipped with the reason.
    A collector that already has a source with the same name is Skipped unless -AllowDuplicateName is set.

    .PARAMETER Collector
    Collectors (objects or ids) from the pipeline.

    .PARAMETER Body
    The source: an object, hashtable or JSON string, wrapped ({ "source": {...} }) or bare.

    .PARAMETER Path
    A .json file with the source.

    .PARAMETER AllowDuplicateName
    Add the source even if the collector already has a source with that name.

    .PARAMETER ThrottleMs
    Pause between API calls. Default 250.

    .PARAMETER Force
    Don't ask for confirmation.

    .EXAMPLE
    get-collectors -All | Find-Collector -Name 'web-*' | Add-SourceToCollector -Path ./library/source-hostmetrics.json -WhatIf

    .OUTPUTS
    PSCustomObject. CollectorName, CollectorId, SourceName, SourceId, Status, Message
#>
function Add-SourceToCollector {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Path')]
    param(
        [Parameter(Mandatory, ValueFromPipeline)][object[]] $Collector,
        [Parameter(Mandatory, ParameterSetName = 'Body')] $Body,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string] $Path,
        [switch] $AllowDuplicateName,
        [ValidateRange(0, 60000)][int] $ThrottleMs = 250,
        [switch] $Force,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin {
        if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
        $wrapped = _ConvertToSumoBody -InputObject $Body -Path $Path -Root source
        $sourceName = "$($wrapped.source.name)"
        if (-not $sourceName) { throw 'the source body has no name' }
    }
    process {
        foreach ($item in $Collector) {
            $reason = ''
            $c = _ResolveCollector -session $sumo_session -InputObject $item -reason ([ref]$reason)
            if (-not $c) { _NewSourceResult ([pscustomobject]@{ id = "$item" }) $sourceName $null 'NotFound' $reason; continue }
            $why = _GetSourceIneligibleReason $c
            if ($why) { _NewSourceResult $c $sourceName $null 'Skipped' $why; continue }

            if (-not $AllowDuplicateName) {
                $existing = _InvokeSumoV1 -session $sumo_session -path "collectors/$($c.id)/sources"
                _WaitThrottle $ThrottleMs
                if (-not $existing.Ok) { _NewSourceResult $c $sourceName $null 'Failed' $existing.Message; continue }
                $dup = @($existing.Content.sources | Where-Object { $_.name -eq $sourceName }) | Select-Object -First 1
                if ($dup) { _NewSourceResult $c $sourceName $dup.id 'Skipped' 'exists: the collector already has a source with this name'; continue }
            }

            if (-not $PSCmdlet.ShouldProcess("collector $($c.name) ($($c.id))", "add source '$sourceName'")) {
                _NewSourceResult $c $sourceName $null $(if ($WhatIfPreference) { 'WhatIf' } else { 'Skipped' }) $(if ($WhatIfPreference) { 'would add source' } else { 'not confirmed' })
                continue
            }
            $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$($c.id)/sources" -method POST -body $wrapped
            _WaitThrottle $ThrottleMs
            if ($r.Ok) { _NewSourceResult $c $sourceName $r.Content.source.id 'Success' 'added' }
            else { _NewSourceResult $c $sourceName $null 'Failed' $r.Message }
        }
    }
}

<#
    .DESCRIPTION
    Replaces the source(s) called -SourceName on each collector from the pipeline with the given definition
    (sumo_mgmt.py -updateSource). For each match it gets the source's ETag and sends a PUT with If-Match and
    the existing source id. Outputs one result per updated source, NotFound for collectors with no match,
    and Skipped for collectors whose sources the API can't change (see Add-SourceToCollector).

    .PARAMETER Collector
    Collectors (objects or ids) from the pipeline.

    .PARAMETER SourceName
    Name of the source to replace.

    .PARAMETER Match
    Exact (default) or Wildcard (-like, e.g. 'Host_*').

    .PARAMETER Body
    The new source definition: an object, hashtable or JSON string, wrapped or bare.

    .PARAMETER Path
    A .json file with the new source definition.

    .PARAMETER ThrottleMs
    Pause between API calls. Default 250.

    .PARAMETER Force
    Don't ask for confirmation.

    .EXAMPLE
    get-collectors -All | Find-Collector -Name 'web-*' | Update-SourceOnCollector -SourceName 'Host_Metrics' -Path ./library/source-hostmetrics.json

    .OUTPUTS
    PSCustomObject. CollectorName, CollectorId, SourceName, SourceId, Status, Message
#>
function Update-SourceOnCollector {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Path')]
    param(
        [Parameter(Mandatory, ValueFromPipeline)][object[]] $Collector,
        [Parameter(Mandatory)][string] $SourceName,
        [ValidateSet('Exact', 'Wildcard')][string] $Match = 'Exact',
        [Parameter(Mandatory, ParameterSetName = 'Body')] $Body,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string] $Path,
        [ValidateRange(0, 60000)][int] $ThrottleMs = 250,
        [switch] $Force,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin {
        if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
        $wrapped = _ConvertToSumoBody -InputObject $Body -Path $Path -Root source
    }
    process {
        foreach ($item in $Collector) {
            $reason = ''
            $c = _ResolveCollector -session $sumo_session -InputObject $item -reason ([ref]$reason)
            if (-not $c) { _NewSourceResult ([pscustomobject]@{ id = "$item" }) $SourceName $null 'NotFound' $reason; continue }
            $why = _GetSourceIneligibleReason $c
            if ($why) { _NewSourceResult $c $SourceName $null 'Skipped' $why; continue }

            $list = _InvokeSumoV1 -session $sumo_session -path "collectors/$($c.id)/sources"
            _WaitThrottle $ThrottleMs
            if (-not $list.Ok) { _NewSourceResult $c $SourceName $null 'Failed' $list.Message; continue }
            $matched = @($list.Content.sources | Where-Object {
                    if ($Match -eq 'Wildcard') { $_.name -like $SourceName } else { $_.name -eq $SourceName }
                })
            if (-not $matched) { _NewSourceResult $c $SourceName $null 'NotFound' "no source named '$SourceName'"; continue }

            foreach ($s in $matched) {
                if (-not $PSCmdlet.ShouldProcess("source $($s.name) ($($s.id)) on collector $($c.name)", 'replace source definition')) {
                    _NewSourceResult $c $s.name $s.id $(if ($WhatIfPreference) { 'WhatIf' } else { 'Skipped' }) $(if ($WhatIfPreference) { 'would update source' } else { 'not confirmed' })
                    continue
                }
                $g = _InvokeSumoV1 -session $sumo_session -path "collectors/$($c.id)/sources/$($s.id)"
                _WaitThrottle $ThrottleMs
                if (-not $g.Ok -or -not $g.ETag) {
                    _NewSourceResult $c $s.name $s.id 'Failed' $(if ($g.Message) { $g.Message } else { 'no ETag returned' }); continue
                }
                $newBody = ConvertTo-Json -InputObject $wrapped -Depth 100 | ConvertFrom-Json -Depth 100
                $newBody.source | Add-Member -NotePropertyName id -NotePropertyValue $s.id -Force
                $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$($c.id)/sources/$($s.id)" -method PUT -body $newBody -etag $g.ETag
                _WaitThrottle $ThrottleMs
                if ($r.Ok) { _NewSourceResult $c $s.name $s.id 'Success' 'updated' }
                else { _NewSourceResult $c $s.name $s.id 'Failed' $r.Message }
            }
        }
    }
}

# ================================================================ collector CRUD

<#
    .DESCRIPTION
    PUT /v1/collectors/{id}: updates a collector. Gets the current ETag first and sends it as If-Match,
    so the update fails (HTTP 412) if the collector changed in the meantime.

    .PARAMETER Id
    Collector id.

    .PARAMETER Body
    The collector: object, hashtable or JSON string, wrapped ({ "collector": {...} }) or bare. Usually a
    collector from get-collectorById with properties changed.

    .PARAMETER Path
    A .json file with the collector.

    .EXAMPLE
    $c = get-collectorById -id 123; $c.category = 'prod/web'; Set-Collector -Id 123 -Body $c

    .OUTPUTS
    PSCustomObject. the updated collector
#>
function Set-Collector {
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Body')]
    param(
        [Parameter(Mandatory)] $Id,
        [Parameter(Mandatory, ParameterSetName = 'Body')] $Body,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string] $Path,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    $wrapped = _ConvertToSumoBody -InputObject $Body -Path $Path -Root collector
    $wrapped.collector | Add-Member -NotePropertyName id -NotePropertyValue $Id -Force
    if (-not $PSCmdlet.ShouldProcess("collector $Id", 'update')) { return }
    $current = _GetSumoV1WithEtag -session $sumo_session -path "collectors/$Id" -key collector
    $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$Id" -method PUT -body $wrapped -etag $current.ETag
    if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $Id; return }
    return $r.Content.collector
}

<#
    .DESCRIPTION
    DELETE /v1/collectors/{id}. Accepts collector objects from the pipeline and outputs one result per collector.

    .PARAMETER Id
    Collector id.

    .PARAMETER Name
    Optional, shown in the confirmation prompt and the result. Bound from piped collectors.

    .PARAMETER ThrottleMs
    Pause between deletes. Default 250.

    .PARAMETER Force
    Don't ask for confirmation.

    .EXAMPLE
    Remove-Collector -Id 123

    .EXAMPLE
    get-offlineCollectors -All -AliveBeforeDays 30 | Find-Collector -Name 'tmp-*' | Remove-Collector

    .OUTPUTS
    PSCustomObject. Name, Id, Status, Message
#>
function Remove-Collector {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory, ValueFromPipelineByPropertyName)][Alias('CollectorId')] $Id,
        [Parameter(ValueFromPipelineByPropertyName)][string] $Name,
        [ValidateRange(0, 60000)][int] $ThrottleMs = 250,
        [switch] $Force,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin {
        if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
        $first = $true
    }
    process {
        $label = if ($Name) { "collector $Name ($Id)" } else { "collector $Id" }
        if (-not $PSCmdlet.ShouldProcess($label, 'delete')) {
            [pscustomobject]@{ Name = $Name; Id = $Id; Status = $(if ($WhatIfPreference) { 'WhatIf' } else { 'Skipped' }); Message = $(if ($WhatIfPreference) { 'would delete' } else { 'not confirmed' }) }
            return
        }
        if (-not $first) { _WaitThrottle $ThrottleMs }
        $first = $false
        $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$Id" -method DELETE
        [pscustomobject]@{
            Name    = $Name
            Id      = $Id
            Status  = if ($r.Ok) { 'Success' } elseif ($r.StatusCode -eq 404) { 'NotFound' } else { 'Failed' }
            Message = if ($r.Ok) { 'deleted' } else { $r.Message }
        }
    }
}

<#
    .DESCRIPTION
    DELETE /v1/collectors/offline: deletes EVERY installed collector that has been offline for more than
    -AliveBeforeDays days (sumo_mgmt.py -deleteOfflineCollectors). This is account wide; it can't be
    narrowed by name or any other filter. To delete only some offline collectors use:
    get-offlineCollectors -All -AliveBeforeDays 30 | Find-Collector -Name 'tmp-*' | Remove-Collector

    The matching collectors are listed first; the confirmation prompt shows how many there are. The API
    deletes whatever matches when the DELETE runs, which can differ slightly from the list.

    .PARAMETER AliveBeforeDays
    1-100.

    .PARAMETER Force
    Don't ask for confirmation.

    .EXAMPLE
    Remove-OfflineCollectors -AliveBeforeDays 30 -WhatIf

    .OUTPUTS
    PSCustomObject. Name, Id, LastSeenAlive, Status, Message for each collector that was listed.
#>
function Remove-OfflineCollectors {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'deletes a set of collectors in one API call; matches get-offlineCollectors')]
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory)][ValidateRange(1, 100)][int] $AliveBeforeDays,
        [switch] $Force,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
    $offline = @(get-offlineCollectors -All -AliveBeforeDays $AliveBeforeDays -sumo_session $sumo_session)
    foreach ($c in $offline) { Write-Verbose "offline more than $AliveBeforeDays days: $($c.name) ($($c.id))" }
    if (-not $offline) { Write-Verbose "no collectors offline for more than $AliveBeforeDays days"; return }

    $toResult = {
        param($c, $status, $message)
        [pscustomobject]@{
            Name          = $c.name
            Id            = $c.id
            LastSeenAlive = if ($c.lastSeenAlive) { [DateTimeOffset]::FromUnixTimeMilliseconds([long]$c.lastSeenAlive).UtcDateTime } else { $null }
            Status        = $status
            Message       = $message
        }
    }
    if (-not $PSCmdlet.ShouldProcess("$($offline.Count) collector(s) offline for more than $AliveBeforeDays days (whole account)", 'delete')) {
        foreach ($c in $offline) { & $toResult $c $(if ($WhatIfPreference) { 'WhatIf' } else { 'Skipped' }) $(if ($WhatIfPreference) { 'would delete' } else { 'not confirmed' }) }
        return
    }
    $r = _InvokeSumoV1 -session $sumo_session -path 'collectors/offline' -method DELETE -params @{ aliveBeforeDays = $AliveBeforeDays }
    foreach ($c in $offline) { & $toResult $c $(if ($r.Ok) { 'Success' } else { 'Failed' }) $(if ($r.Ok) { 'deleted' } else { $r.Message }) }
}

<#
    .DESCRIPTION
    POST /v1/collectors: creates a hosted collector.

    .PARAMETER Name
    Collector name. Ignored if -Body or -Path is given.

    .PARAMETER Category
    Optional default source category.

    .PARAMETER Description
    Optional description.

    .PARAMETER Body
    A full collector definition (object, hashtable or JSON), wrapped or bare.

    .PARAMETER Path
    A .json file with the collector definition.

    .EXAMPLE
    New-HostedCollector -Name 'my-hosted' -Category 'prod/app'

    .OUTPUTS
    PSCustomObject. the new collector
#>
function New-HostedCollector {
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Name')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Name')][string] $Name,
        [Parameter(ParameterSetName = 'Name')][string] $Category,
        [Parameter(ParameterSetName = 'Name')][string] $Description,
        [Parameter(Mandatory, ParameterSetName = 'Body')] $Body,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string] $Path,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    if ($PSCmdlet.ParameterSetName -eq 'Name') {
        $Body = @{ name = $Name }
        if ($Category) { $Body['category'] = $Category }
        if ($Description) { $Body['description'] = $Description }
    }
    $wrapped = _ConvertToSumoBody -InputObject $Body -Path $Path -Root collector
    $wrapped.collector | Add-Member -NotePropertyName collectorType -NotePropertyValue 'Hosted' -Force
    if (-not $PSCmdlet.ShouldProcess("hosted collector $($wrapped.collector.name)", 'create')) { return }
    $r = _InvokeSumoV1 -session $sumo_session -path 'collectors' -method POST -body $wrapped
    if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)"; return }
    return $r.Content.collector
}
#endregion collectors.ps1

#region connections.ps1
# auto generated by srcgen connections 11/17/2020 2:22:04 PM 


<#
    .DESCRIPTION
    /v1/connections,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>


function Get-Connections {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "connections" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/connections,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function New-Connection {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "connections" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/connections/test,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function New-ConnectionTest {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "connections/test" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/connections/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Remove-ConnectionById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)][ValidateSet('WebhookConnection','ServiceNowConnection')]$type 
         
     )
     return (invoke-sumo -path "connections/$id" -method DELETE -session $sumo_session -v 'v1' -params @{'type' = $type})
 }
 
 <#
     .DESCRIPTION
     /v1/connections/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-ConnectionById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "connections/$id" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/connections/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-ConnectionById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "connections/$id" -method PUT -session $sumo_session -v 'v1' -body $body )
 }
#endregion connections.ps1

#region content.ps1

<#
    .DESCRIPTION
    get content item using path.
    NOTE: getting a folder by path does NOT return the chidren property.
    If you want to recurse folders use get by 'get-Folder -id $id' instead!

    .PARAMETER path
    content path

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    get-ContentByPath -path '/Library/Users/user@acme.com/folder/item' 

    .OUTPUTS
    PSCustomObject. returns content object
#>

function get-ContentByPath {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $path 
    )
    return invoke-sumo -path "content/path" -params @{ 'path' = $path; } -session $sumo_session
}


<#
    .DESCRIPTION
    get path of an item using id

    .PARAMETER id
    content id

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    get-ContentPath -id '0000000000123526'

    .OUTPUTS
    System.String. returns string path for object such as: /Library/Users/user@acme.com/folder/item
#>
function get-ContentPath {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $id 
    )
    return (invoke-sumo -path "content/$id/path" -session $sumo_session).path 
}


<#
    .DESCRIPTION
    Start a content export job using content id

    .PARAMETER id
    content id

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    Hashtable. keys: contentid; jobId
#>
function start-ContentExportJob {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $id 
    )
    return @{'contentId' = $id; 'jobId' = (invoke-sumo -path "content/$id/export/" -method 'POST' -session $sumo_session).id } 
}


<#
    .DESCRIPTION
    Get status of a content export job

    .PARAMETER id
    content id

    .PARAMETER job
    export job id

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    get-contentExportJobStatus -job '4EA1C8F29371B157'-id '0000000000AB8526'

    .OUTPUTS
    PSCustomObject. Job status, including 'status' field

    #>
function get-ContentExportJobStatus {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $job,
        [parameter(Mandatory = $true)][string] $id

    )
    return invoke-sumo -path "content/$id/export/$job/status" -method 'GET' -session $sumo_session
}


<#
    .DESCRIPTION
    Get generated output of a completed export job.
    Use with ConvertTo-Json -Depth 100 to export as importable JSON.

    .PARAMETER id
    content id

    .PARAMETER job
    export job id

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    get-ContentExportJobResult -job '4EA1C8F29371B157'-id '0000000000AB8526' | Convertto-JSON Depth 100

    .OUTPUTS
    PSCustomObject. Content of the export job. 
#>
function get-ContentExportJobResult {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $job,
        [parameter(Mandatory = $true)][string] $id

    )
    return invoke-sumo -path "content/$id/export/$job/result" -method 'GET' -session $sumo_session
}


<#
    .DESCRIPTION
    Start a content export job, poll for completion and return the completed export object.

    .PARAMETER id
    content id

    .PARAMETER poll_secs
    sleep time for status poll
    
    .PARAMETER max_tries
    number of polling attempts before giving up.

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    (get-ExportContent -id $export_id ) | ConvertTo-Json -Depth 100

    .OUTPUTS
    PSCustomObject. Content of the export job. 
#>
function get-ExportContent {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $id ,
        [parameter(Mandatory = $false)][string] $poll_secs = 1,
        [parameter(Mandatory = $false)][string] $max_tries = 15
    )
    $job = start-ContentExportJob -id $id -sumo_session $sumo_session
    $tries = 0

    While (($job) -and ($max_tries -gt $tries)) {
        $tries = $tries + 1     
        Write-Verbose "polling id: $id $($job['jobId']). try: $tries of $max_tries"
        $job_state = get-ContentExportJobStatus -job $job['jobId'] -id $id -sumo_session $sumo_session
        Write-Verbose  ($job_state.status)
        # stop on any terminal state, not only Success, so a failed job is reported straight away
        if ($job_state.status -in @('Success', 'Failed')) {
            break
        }
        else {
            Start-Sleep -Seconds $poll_secs
        }
    }   
    Write-Verbose "job poll completed: status: $($job_state.status) contentId: $id jobId: $($job['jobId'])"
    if ($job_state.status -eq 'Success') {
        $result = get-ContentExportJobResult -job $job['jobId'] -id $id -sumo_session $sumo_session
    }
    else { Write-Error (_GetSumoJobFailureMessage -what "content export job $($job['jobId']) for content $id" -jobState $job_state -tries $tries) }
    return  $result
}


<#
    .DESCRIPTION
    Start a content copy job 

    .PARAMETER id
    content id

    .PARAMETER destinationFolder
    destinationFolder id

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    gestartt-contentCopyJob -id '0000000000AB8526'

    .OUTPUTS
    Hashtable. keys: contentid; jobId, destinationFolder
#>
function start-ContentCopyJob {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $id ,
        [parameter(Mandatory = $true)][string] $destinationFolder 
    )
    return @{'contentId'    = $id; 
        'jobId'             = (invoke-sumo -path "content/$id/copy" -method 'POST' -session $sumo_session  -params @{ 'destinationFolder' = $destinationFolder; }).id ; 
        'destinationFolder' = $destinationFolder;
    } 
}

<#
    .DESCRIPTION
    Get status of a content copy job

    .PARAMETER id
    content id

    .PARAMETER job
    copy job id

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    get-contentCopyJobStatus -job '4EA1C8F29371B157' -id '0000000000AB8526'

    .OUTPUTS
    PSCustomObject. Job status, including 'status' field

    #>
function get-ContentCopyJobStatus {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $job,
        [parameter(Mandatory = $true)][string] $id

    )
    return invoke-sumo -path "content/$id/copy/$job/status" -method 'GET' -session $sumo_session
}

<#
    .DESCRIPTION
    Start a content Import job using content id

    .PARAMETER id
    content id

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER contentJSON
    Content in JSON format sent as body. Note if this is from a file use gc -Path ./temp.json -Raw

    .PARAMETER overwrite
    bool string defaults to false, sets true to overwrite.

    .OUTPUTS
    Hashtable. keys: folderId; jobId
#>
function start-ContentImportJob {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $folderId ,
        [parameter(Mandatory = $true)] $contentJSON ,
        [parameter(Mandatory = $false)][string] $overwrite = 'false'

    )
    return @{'folderId' = $folderId; 'jobId' = (invoke-sumo -path "content/folders/$folderId/import" -method 'POST' -session $sumo_session -Body $contentJSON -params @{ 'overwrite' = $overwrite ; }).id } 
}

<#
    .DESCRIPTION
    /v2/content/folders/{folderId}/import/{jobId}/status,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER folderId
    folderId for get

    .PARAMETER jobId
    jobId for get

    .OUTPUTS
    PSCustomObject.
#>


function Get-ContentFoldersImportStatusById {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$folderId,
         [parameter(mandatory=$True)]$jobId
     )
     return (invoke-sumo -path "content/folders/$folderId/import/$jobId/status" -method GET -session $sumo_session -v 'v2')
 }

<#
    .DESCRIPTION
    /v2/content/{id}/move,post

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    id for post

    .PARAMETER destinationFolderId
    id of target folder to move to

    .OUTPUTS
    PSCustomObject.
#>

function Move-ContentById {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$destinationFolderId
    )
    return (invoke-sumo -path "content/$id/move" -method POST -session $sumo_session -v 'v2' -body $body -params @{"destinationFolderId" = $destinationFolderId })
}
 
 <#
    .DESCRIPTION
    /v2/content/folders/{id},get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    id for get

    .EXAMPLE
    Get-ContentFolderById -id ((get-personalfolder).children | where {$_.name -match '^api-create-test$'}).id

    .OUTPUTS
    PSCustomObject.
#>


function Get-ContentFolderById {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "content/folders/$id" -method GET -session $sumo_session -v 'v2')
 }
 

<#
    .DESCRIPTION
    /v2/content/folders/{id},put

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    id for put

    .PARAMETER body
    PSCustomObject body for put

    .OUTPUTS
    PSCustomObject.
#>


function Set-ContentFoldersById {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "content/folders/$id" -method PUT -session $sumo_session -v 'v2' -body $body )
 }
#endregion content.ps1

#region dashboards.ps1


<#
    .DESCRIPTION
    v2/dashboards

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>


function Get-Dashboards {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter()][string] $limit = 100
     )
     return (invoke-sumo -path "dashboards" -method GET -session $sumo_session -v 'v2' -params @{'limit' = $limit} -keyName 'dashboards' )
 }

<#
    .DESCRIPTION
    /v2/dashboards,post

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER body
    PSCustomObject body for post

    .OUTPUTS
    PSCustomObject.
#>


function New-Dashboard {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "dashboards" -method POST -session $sumo_session -v 'v2' -body $body )
}
 
<#
     .DESCRIPTION
     /v2/dashboards/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Remove-DashboardById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "dashboards/$id" -method DELETE -session $sumo_session -v 'v2')
}
 
<#
     .DESCRIPTION
     /v2/dashboards/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Get-DashboardById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "dashboards/$id" -method GET -session $sumo_session -v 'v2')
}
 
<#
     .DESCRIPTION
     /v2/dashboards/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Set-DashboardById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "dashboards/$id" -method PUT -session $sumo_session -v 'v2' -body $body )
}
 
 


<#
    .DESCRIPTION
    undocumented api to map content id to dashboard id.
    /v2/dashboard/contentId,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    id for get. note this is a url id string e.g Tfj7djZozne6odId5iT8uONiSHtITxRCbhsXNEJ3mtvUxcChTdRHCaIQNsd8 not a content id format.

    .EXAMPLE
    Get-DashboardById -id Tfj7djZozne6odId5iT8uONiSHtITxRCbhsXNEJ3mtvUxcChTdRHCaIQNsd8 -sumo_session $be 

    .OUTPUTS
    PSCustomObject.
#>


function Get-DashboardContentIdById {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    $decimalid = (invoke-sumo -path "dashboard/contentId/$id" -method GET -session $sumo_session -v 'v1alpha')
    return (convertSumoDecimalContentIdToHexId $decimalid )
}

<#
    .DESCRIPTION
    substitute all strings matching a regular expression in panels with a new string.

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER pattern
    the regular expression pattern that we are going to match in each panel query.

    .PARAMETER replacewith
    the string to replace the matching pattern with.

    .EXAMPLE
    Get-DashboardById -id Tfj7djZozne6odId5iT8uONiSHtITxRCbhsXNEJ3mtvUxcChTdRHCaIQNsd8 -sumo_session $be 

    .OUTPUTS
    PSCustomObject. A new dashboard object with substitutions.
#>
function Edit-DashboardPanelQueries {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$dashboard,
        [parameter(mandatory = $True)][string]$pattern,
        [parameter(mandatory = $True)][string]$replacewith

    )

    if ($dashboard.panels) {

        # make a fresh dashboard so we don't trash the origional one in memory.
        $newdash = $dashboard | convertto-json -depth 100 | ConvertFrom-Json -Depth 100

        $p = -1
        foreach ($panel in $dashboard.panels) {
            $p = $p + 1
            $q = -1
            $changes = 0
            foreach ($query in $panel.queries) {
                $q = $q + 1
                $query_instance = $query.queryString
                if ($query_instance -match $pattern) {
                    Write-Verbose "matching panel: $p, query $q replacement: $pattern in $query_instance`n"
                    $changes = $changes + 1
                    $newdash.panels[$p].queries[$q].queryString = $query_instance -replace $pattern, $replacewith
                }
            }
        }
        Write-Verbose "made $changes changes in $($p + 1) panels in $($q +1 ) queries found."
        return $newdash 
    }
    else {
        Write-Error "Dashboard is invalid must be a dashboard object with panels attribute."
    }
}

<#
    .DESCRIPTION
    /v2/dashboards/reportJobs,post

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER body
    PSCustomObject body for post

    .OUTPUTS
    PSCustomObject.
#>


function New-DashboardReportJob {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "dashboards/reportJobs" -method POST -session $sumo_session -v 'v2' -body $body )
}
 
<#
     .DESCRIPTION
     /v2/dashboards/reportJobs/{jobId}/result,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER jobId
     jobId for get

     .PARAMETER filepath
     FilePath - path to save output files. defaults to local dir/exports
 
     .PARAMETER writefile
     boolean defaults true. if false will return object but not write an export file.

     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Get-DashboardReportJobsResultById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$jobId,
        [parameter()][string] $filepath,
        [parameter()][string] $format = 'Pdf',
        [parameter()][bool]$writefile = $true 
    )

    if ($filepath) {
        # we have a filepath already
    }
    else {
        $filepath = $scriptDir
        new-item -ItemType Directory "$filepath/exports" -ErrorAction SilentlyContinue | Out-Null
        $filepath = "$filepath/exports"
    }

    $filename = "$filepath/$jobid.$($format.tolower())"
    $result = invoke-sumo -path "dashboards/reportJobs/$jobId/result" -method GET -session $sumo_session -v 'v2' -returnResponse 1 #-filepath $filename

    $job_output = @{
        'id'          = $jobId;
        'type'        = $result.Headers["Content-Type"][0];
        'content'     = $result.Content;
        'http_status' = $result.StatusCode;
        'filepath'    = $filename
    }
    if ($writefile) {
        Write-Verbose "writing output file $filename"
        [System.IO.File]::WriteAllBytes("$filename", $result.Content)
    }

    return $job_output
}

<#
     .DESCRIPTION
     /v2/dashboards/reportJobs/{jobId}/status,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER jobId
     jobId for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Get-DashboardReportJobsStatusById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$jobId
    )
    return (invoke-sumo -path "dashboards/reportJobs/$jobId/status" -method GET -session $sumo_session -v 'v2')
}
 
<#
    .DESCRIPTION
    creates an asynchronous job to generate a report from a template, polls for completion and exports a file

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER format
    pdf or png

    .PARAMETER filepath
    optional file path defaults to ./export

    .PARAMETER timezone
    see tz list as per https://api.au.sumologic.com/docs/#operation/generateDashboardReport

    .PARAMETER templateType
    only DashboardTemplate is implemented at this point

    .PARAMETER id
    the dashboard template id as per the UI address bar.

    .PARAMETER writefile
     boolean defaults true. if false will return object but not write an export file.
    
    .PARAMETER maxTries
    number of polling attempts before timeout

    .PARAMETER pollSeconds
    sleep time between polling attempts

    .OUTPUTS
    PSCustomObject.
#>

function Export-DashboardReport {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $filepath,
        [parameter()][string] $exportFormat = 'Pdf',
        [parameter()][string] $timezone = "America/Los_Angeles",
        [parameter()][string] $templateType = 'DashboardTemplate',
        [parameter(mandatory = $True)][string] $id,
        [parameter()][bool]$writefile = $true ,
        [parameter()]$maxTries = 60,
        [parameter()]$pollSeconds = 1

    )

    if ($templateType -eq 'DashboardTemplate') {
        $exportbody = '{"action":{"actionType":"DirectDownloadReportAction"},"exportFormat":"Pdf","timezone":"America/Los_Angeles","template":{"templateType":"DashboardTemplate"}}' | convertfrom-json -depth 10
        $exportbody.exportFormat = $exportFormat
        $exportbody.timezone = $timezone
        $exportbody.template.templateType = $templateType
        $exportbody.template | Add-Member -NotePropertyName id -NotePropertyValue $id
    }
    
    $exportJob = New-DashboardReportJob -body $exportbody -sumo_session $sumo_session #-verbose
    if ($exportjob.id) {
        $jobid = $exportjob.id
    }
    else {
        write-error "Failed to get a valid dashboard report id"
        return @()
    }
    
    write-verbose "export: $jobid "
    $exportstatus = Get-DashboardReportJobsStatusById -jobid $jobid -sumo_session $sumo_session #-verbose

    Write-verbose "status: $($exportstatus | out-string)"

    $tries = 1
    $last = "none"
    
    While ($jobid -and ($maxTries -gt $tries)) {
        $tries = $tries + 1     
        Write-Verbose "polling export job $jobid try: $tries of $maxTries"
        
        try {
            $job_state = Get-DashboardReportJobsStatusById -jobid $jobid -sumo_session $sumo_session
            if ($last -ne $job_state.status) {
                Write-Verbose "change status: from: $last to $($job_state.status) at $($tries * $pollSeconds) seconds."
                $last = "$($job_state.status)"
            }
            else {
                Write-Verbose  ($job_state.status)
            }
            
            if ($job_state.status -eq 'Success') {
                write-verbose "job: $jobid $($job_state.status) after $($tries * $pollSeconds) seconds."
                break
            }
            elseif ($job_state.status -eq 'Failed') {
                break
            }
            else {
                Start-Sleep -Seconds $pollSeconds
            }
        }
        catch {
            Write-Error "Job status poll error: $jobid `n $($job_state | out-string)"
            Write-Error $_.ScriptStackTrace
        }
    }   
    Write-Verbose "job poll completed: status: $($job_state.status) jobId: $jobid"
    if ($job_state.status -ne 'Success') {
        Write-Error "$(_GetSumoJobFailureMessage -what "dashboard report job $jobid" -jobState $job_state -tries $tries)`n$($job_state | out-string)" -ErrorAction Stop; 
        return 
    }
    else {
        Write-Verbose "export job $jobid is: ($job_state.status) after $($tries * $pollSeconds) seconds)"
    }
    
    $export_result = Get-DashboardReportJobsResultById -jobid $jobid -sumo_session $sumo_session -format $exportFormat
    if ($export_result.http_status -ne 200) {
        Write-Error "dashboard report job $jobid result download returned HTTP $($export_result.http_status)"
    }
    write-verbose "exported: $($export_result.filepath)"

    return $export_result
    
}
#endregion dashboards.ps1

#region fieldextrationrules.ps1
# auto generated by srcgen extractionRules 11/17/2020 2:22:05 PM 



<#
    .DESCRIPTION
    /v1/extractionRules,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER limit
    rows to return max 1000

    .PARAMETER token
    Continuation token to get the next page of results. A page object with the next continuation token is returned in the response body. Subsequent GET requests should specify the continuation token to get the next page of results

    .OUTPUTS
    PSCustomObject.
#>


function Get-ExtractionRules {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter()][string] $limit = 200,
         [parameter()][string] $token
         
     )
     if ($token) {
         $params = @{'limit' = $limit; 'token' = $offset }
     } else {
         $params = @{'limit' = $limit; }
     }
     return (invoke-sumo -path "extractionRules" -method GET -session $sumo_session -v 'v1' -params $params)
 }
 
 
 <#
     .DESCRIPTION
     /v1/extractionRules,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function New-ExtractionRule {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "extractionRules" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/extractionRules/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Remove-ExtractionRuleById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "extractionRules/$id" -method DELETE -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/extractionRules/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-ExtractionRuleById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "extractionRules/$id" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/extractionRules/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-ExtractionRuleById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "extractionRules/$id" -method PUT -session $sumo_session -v 'v1' -body $body )
 }
#endregion fieldextrationrules.ps1

#region fields.ps1
# auto generated by srcgen fields 11/16/2020 5:28:46 PM 


<#
    .DESCRIPTION
    /v1/fields,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>


function Get-Fields {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "fields" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/fields,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function New-Field {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$name
     )
     return (invoke-sumo -path "fields" -method POST -session $sumo_session -v 'v1' -body @{ "fieldName" = $name} )
 }
 
 <#
     .DESCRIPTION
     /v1/fields/builtin,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-FieldsBuiltin {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "fields/builtin" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/fields/builtin/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-FieldBuiltinById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "fields/builtin/$id" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/fields/dropped,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-FieldsDropped {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "fields/dropped" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/fields/quota,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-FieldsQuota {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "fields/quota" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/fields/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Remove-FieldById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "fields/$id" -method DELETE -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/fields/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-FieldById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "fields/$id" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/fields/{id}/disable,delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-FieldDisableById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "fields/$id/disable" -method DELETE -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/fields/{id}/enable,put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-FieldEnableById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "fields/$id/enable" -method PUT -session $sumo_session -v 'v1' -body ($body | ConvertTo-Json -depth 10) )
 }
#endregion fields.ps1

#region folders.ps1
<#
    .DESCRIPTION
    get /v2/content/folders/{id}

    .PARAMETER id
    content id

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    get-Folder -id '0000000000123526'

    .OUTPUTS
    PSCustomObject. returns personal folder object
#>
function get-Folder {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $id 
        
    )
    return invoke-sumo -path "content/folders/$id" -session $sumo_session
}


<#
    .DESCRIPTION
    get personal folder as an object.
        
    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    get-PersonalFolder

    .EXAMPLE
    $parent_folder = get-PersonalFolder
    $FolderNameToExport = "MyFolder"
    $export_id = ($parent_folder.children | where {$_.ItemType -eq "Folder" -and $_.name -eq $FolderNameToExport}).id

    .OUTPUTS
    PSCustomObject. returns personal folder object
#>
function get-PersonalFolder {
    param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session
    )
    return invoke-sumo -path "content/folders/personal" -session $sumo_session
}


<#
    .DESCRIPTION
    get global folder /v2/content/folders/global
        
    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    get-GlobalFolder

    .EXAMPLE
    $parent_folder = get-GlobalFolder

    .OUTPUTS
    PSCustomObject. returns GlobalFolder object
#>
function get-GlobalFolder {
    param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session
    )
    return invoke-sumo -path "content/folders/global" -session $sumo_session -keyName 'id'
}

<#
    .DESCRIPTION
    get global folder /v2/content/folders/adminRecommended
        
    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    get-adminRecommended

    .EXAMPLE
    $parent_folder = get-adminRecommended

    .OUTPUTS
    PSCustomObject. returns adminRecommended object
#>
function get-adminRecommended {
    param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session
    )
    return invoke-sumo -path "content/folders/adminRecommended" -session $sumo_session -keyName 'id'
}


<#
    .DESCRIPTION
    Get status of a folder job

    .PARAMETER jobid
    export job id

    .PARAMETER type
    global or adminRecommended

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    get-folderJobStatus -jobid '4EA1C8F29371B157'

    .OUTPUTS
    PSCustomObject. Job status, including 'status' field

    #>
function get-folderJobStatus {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $jobid,
        [parameter(Mandatory = $false)][ValidateSet('global', 'adminRecommended')][string] $type = "global"
    
    )
    return invoke-sumo -path "content/folders/$type/$jobid/status" -method 'GET' -session $sumo_session
}
    
<#
        .DESCRIPTION
        Get generated output of a global folder job.
    
        .PARAMETER jobid
        jobid 
    

        .PARAMETER type
        global or adminRecommended

        .PARAMETER sumo_session
        Specify a session, defaults to $sumo_session
    
        .EXAMPLE
        get-folderJobResult -jobid '4EA1C8F29371B157'
    
        .OUTPUTS
        PSCustomObject. Content of the export job, includes a data key
    #>
function get-folderJobResult {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $jobid,
        [parameter(Mandatory = $false)][ValidateSet('global', 'adminRecommended')][string] $type = "global"
    
    )
    return invoke-sumo -path "content/folders/$type/$jobid/result" -method 'GET' -session $sumo_session
}
    
    
<#
        .DESCRIPTION
        Start a global folder job, poll for completion and return the completed export object.
        global returns list of children, isadminRecommended returns a folder object with children property.
        as per https://api.au.sumologic.com/docs/#operation/getAdminRecommendedFolderAsyncResult

        .PARAMETER type
        global or adminRecommended

         .PARAMETER poll_secs
        sleep time for status poll
        
        .PARAMETER max_tries
        number of polling attempts before giving up.
    
        .PARAMETER sumo_session
        Specify a session, defaults to $sumo_session
    
        .EXAMPLE
        get-folderGlobalContent -type global
    
        .OUTPUTS
        PSCustomObject. Content of the export job. 
    #>
function get-folderGlobalContent {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $false)][string] $poll_secs = 1,
        [parameter(Mandatory = $false)][string] $max_tries = 15,
        [parameter(Mandatory = $false)][ValidateSet('global', 'adminRecommended')][string] $type = "global"
    )
    if ($type -eq 'global') {
        $jobid = get-GlobalFolder -sumo_session $sumo_session
    }
    else {
        $jobid = get-adminRecommended -sumo_session $sumo_session 
    }

    $tries = 0
    
    While (($jobid) -and ($max_tries -gt $tries)) {
        $tries = $tries + 1     
        Write-Verbose "polling $jobid try: $tries of $max_tries"
        $job_state = get-folderJobStatus -job $jobid  -type $type -sumo_session $sumo_session
        Write-Verbose  ($job_state.status)
        # stop on any terminal state, not only Success, so a failed job is reported straight away
        if ($job_state.status -in @('Success', 'Failed')) {
            break
        }
        else {
            Start-Sleep -Seconds $poll_secs
        }
    }   
    Write-Verbose "job poll completed: status: $($job_state.status) jobId: $($jobid)"
    if ($job_state.status -eq 'Success') {
        $result = get-folderJobResult -job $jobid  -type $type  -sumo_session $sumo_session
    }
    else { Write-Error (_GetSumoJobFailureMessage -what "$type folder job $jobid" -jobState $job_state -tries $tries); return $false }
    Write-Verbose ($result | convertto-json -depth 10)
    if ($type -eq 'global') { return $result } else { return $result }
}


<#
    .DESCRIPTION
    create a new folder
        
    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .EXAMPLE
    new-folder -parentId (get-PersonalFolder -sumo_session $s3).id -name 'api-create-test'

    .OUTPUTS
    PSCustomObject. 
#>
function new-folder {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $parentId,  
        [parameter(Mandatory = $true)][string] $name, 
        [parameter(Mandatory = $false)][string] $description = 'no description' ,
        [parameter(Mandatory = $false)][bool] $checkfirst = $false
    )

    $body = @{ 
        "name"        = $name;
        "parentId"    = $parentId; 
        "description" = $description;
    } 

    if ($checkfirst) {
        $itemPath = (get-ContentPath -id $parentId ) + "/" + $name
        if (get-ContentByPath -path $itemPath -ErrorAction SilentlyContinue ) { return $true } 
    }
    
    return invoke-sumo -path "content/folders" -method 'POST' -session $sumo_session -Body $body 

}
#endregion folders.ps1

#region healthevents.ps1
# auto generated by srcgen healthEvents 11/17/2020 2:22:05 PM 
# modified nov 20 with custom code for query strings.

<#
    .DESCRIPTION
    /v1/healthEvents,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER limit
    rows to return max 1000

    .PARAMETER token
    Continuation token to get the next page of results. A page object with the next continuation token is returned in the response body. Subsequent GET requests should specify the continuation token to get the next page of results

    .OUTPUTS
    PSCustomObject.
#>


function Get-HealthEvents {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $limit,
        [parameter()][string] $token
    )
    $params = @{}
    if ($limit) {
        $params['limit'] = $limit
    }
    if ($token) {
        $params['token'] = $token 
    }
    return (invoke-sumo -path "healthEvents" -method GET -session $sumo_session -v 'v1' -params $params)
}
 
<#
     .DESCRIPTION
     /v1/healthEvents/resources,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER body
     PSCustomObject body for post

    .PARAMETER limit
    rows to return max 1000

    .PARAMETER token
     Continuation token to get the next page of results. A page object with the next continuation token is returned in the response body. Subsequent GET requests should specify the continuation token to get the next page of results

    .EXAMPLE
     Get-HealthEventResources -sumo_session $be -body @{'data'=@(@{'id'='00000000234561C1'; 'name'='sumo'; 'type'='Source';})}
 
    .OUTPUTS
     PSCustomObject.
 #>
 
 
function Get-HealthEventResources {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$body,
        [parameter()][string] $limit,
        [parameter()][string] $token
    )
    $params = @{}

    if ($limit) {
        $params['limit'] = $limit
    }
    if ($token) {
        $params['token'] = $token 
    }

    return (invoke-sumo -path "healthEvents/resources" -method POST -session $sumo_session -v 'v1' -body $body -params $params)
}
#endregion healthevents.ps1

#region hierarchies.ps1
# entities/hierarchies API

<#
    .DESCRIPTION
    /v1/entities/hierarchies,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>

function Get-hierarchies {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session
    )
    return (invoke-sumo -path "entities/hierarchies" -method GET -session $sumo_session -v 'v1')
}
 
<#
     .DESCRIPTION
     /v1/entities/hierarchies,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
function New-hierarchy {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "entities/hierarchies" -method POST -session $sumo_session -v 'v1' -body $body )
}
 
function Remove-hierarchyById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "entities/hierarchies/$id" -method DELETE -session $sumo_session -v 'v1')
}
 
<#
     .DESCRIPTION
     /v1/entities/hierarchies/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
function Get-hierarchyById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "entities/hierarchies/$id" -method GET -session $sumo_session -v 'v1')
}
#endregion hierarchies.ps1

#region ingestbudgets.ps1
# auto generated by srcgen ingestBudgets 11/20/2020 9:17:49 AM 
# custom code added for query strings nov 20

<#
    .DESCRIPTION
    /v1/ingestBudgets,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER limit
    rows to return max 1000

    .PARAMETER token
     Continuation token to get the next page of results. A page object with the next continuation token is returned in the response body. Subsequent GET requests should specify the continuation token to get the next page of results

    .OUTPUTS
    PSCustomObject.
#>


function Get-IngestBudgetsv1 {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $limit,
        [parameter()][string] $token
    )
    $params = @{}
 
    if ($limit) {
        $params['limit'] = $limit
    }
    if ($token) {
        $params['token'] = $token 
    }
 
    return (invoke-sumo -path "ingestBudgets" -method GET -session $sumo_session -v 'v1' -params $params)
}
 
<#
     .DESCRIPTION
     /v1/ingestBudgets,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function New-IngestBudgetsv1 {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "ingestBudgets" -method POST -session $sumo_session -v 'v1' -body $body )
}
 
<#
     .DESCRIPTION
     /v1/ingestBudgets/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Remove-IngestBudgetv1ById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "ingestBudgets/$id" -method DELETE -session $sumo_session -v 'v1')
}
 
<#
     .DESCRIPTION
     /v1/ingestBudgets/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Get-IngestBudgetv1ById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "ingestBudgets/$id" -method GET -session $sumo_session -v 'v1')
}
 
<#
     .DESCRIPTION
     /v1/ingestBudgets/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Set-IngestBudgetv1ById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "ingestBudgets/$id" -method PUT -session $sumo_session -v 'v1' -body $body )
}
 
<#
     .DESCRIPTION
     /v1/ingestBudgets/{id}/collectors,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Get-IngestBudgetv1CollectorsById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "ingestBudgets/$id/collectors" -method GET -session $sumo_session -v 'v1')
}
 
<#
     .DESCRIPTION
     /v1/ingestBudgets/{id}/collectors/{collectorId},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .PARAMETER collectorId
     collectorId for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Remove-IngestBudgetv1CollectorsById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$collectorId
    )
    return (invoke-sumo -path "ingestBudgets/$id/collectors/$collectorId" -method DELETE -session $sumo_session -v 'v1')
}
 
<#
     .DESCRIPTION
     /v1/ingestBudgets/{id}/collectors/{collectorId},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER collectorId
     collectorId for put

     .EXAMPLE
     Set-IngestBudgetv1CollectorsById -id 0000000000002A13 -collectorId 109028144
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Set-IngestBudgetv1CollectorsById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$collectorId
    )

    return (invoke-sumo -path "ingestBudgets/$id/collectors/$collectorId" -method PUT -session $sumo_session -v 'v1' )
}
 
<#
     .DESCRIPTION
     /v1/ingestBudgets/{id}/usage/reset,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post

     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Reset-IngestBudgetv1UsageResetById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "ingestBudgets/$id/usage/reset" -method POST -session $sumo_session -v 'v1'  )
}
 
<#
     .DESCRIPTION
     /v2/ingestBudgets,get
 
    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER limit
    rows to return max 1000

    .PARAMETER token
     Continuation token to get the next page of results. A page object with the next continuation token is returned in the response body. Subsequent GET requests should specify the continuation token to get the next page of results

    .OUTPUTS
    PSCustomObject.
#>
 
 
function Get-IngestBudgetsv2 {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $limit,
        [parameter()][string] $token
        )
        $params = @{}
     
        if ($limit) {
            $params['limit'] = $limit
        }
        if ($token) {
            $params['token'] = $token 

        }    return (invoke-sumo -path "ingestBudgets" -method GET -session $sumo_session -v 'v2' -params $params)
}
 
<#
     .DESCRIPTION
     /v2/ingestBudgets,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function New-IngestBudgetsv2 {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "ingestBudgets" -method POST -session $sumo_session -v 'v2' -body $body )
}
 
<#
     .DESCRIPTION
     /v2/ingestBudgets/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Remove-IngestBudgetv2ById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "ingestBudgets/$id" -method DELETE -session $sumo_session -v 'v2')
}
 
<#
     .DESCRIPTION
     /v2/ingestBudgets/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Get-IngestBudgetv2ById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "ingestBudgets/$id" -method GET -session $sumo_session -v 'v2')
}
 
<#
     .DESCRIPTION
     /v2/ingestBudgets/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Set-IngestBudgetv2ById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "ingestBudgets/$id" -method PUT -session $sumo_session -v 'v2' -body $body )
}
 
<#
     .DESCRIPTION
     /v2/ingestBudgets/{id}/usage/reset,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Reset-IngestBudgetv2UsageResetById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "ingestBudgets/$id/usage/reset" -method POST -session $sumo_session -v 'v2'  )
}
#endregion ingestbudgets.ps1

#region logssearchestimatedusage.ps1

function Get-LogSearchesEstimatedUsage {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "logSearches/estimatedUsage" -method POST -session $sumo_session -v 'v1' -body $body )
 }
#endregion logssearchestimatedusage.ps1

#region lookuptables.ps1
# auto generated by srcgen lookupTables 11/20/2020 9:17:48 AM 
# much custom coding in here too

<#
    .DESCRIPTION
    /v1/lookupTables,post

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER parentFolderId
    parentFolderId such as (get-personalfolder).id

    .PARAMETER description
    description

    .PARAMETER columns
    an arraylist of columns in format:
    @("columna","columnb","columnc")
    which defaults to string type for each or:
     @("columna","columnb=boolean","columnc")
    for a non default data type
    
    .PARAMETER primaryKeys
    primaryKeys arrayLIst. @("a")

    .PARAMETER ttl
    optional ttl nteger <int32> [ 0 .. 525600 ]
    0 default is no ttl.

    .PARAMETER sizeLimitAction
    optional StopIncomingMessages or DeleteOldData

    .PARAMETER dryrum
    set to $true to output a table schema rather than create it.

    .OUTPUTS
    PSCustomObject.
#>

function New-LookupTable {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)][string]$name,
        [parameter(mandatory = $True)][string]$parentFolderId,
        [parameter(mandatory = $True)][string]$description,
        [parameter(mandatory = $True)][System.Collections.ArrayList]$columns,
        [parameter(mandatory = $True)][System.Collections.ArrayList]$primaryKeys,
        [parameter(mandatory = $false)][bigint]$ttl = 0,
        [parameter(mandatory = $false)][string]$sizeLimitAction = 'DeleteOldData',
        [parameter(mandatory = $false)][bool]$dryrun = $false
    )

    $newlookup = '{"description":"sample","fields":[{"fieldName":"a","fieldType":"boolean"}],"primaryKeys":["a"],"ttl":100,"sizeLimitAction":"DeleteOldData","name":"SampleLookupTable","parentFolderId":"01234"}' | ConvertFrom-Json -Depth 10

    [System.Collections.ArrayList]$fields = @()
    foreach ($col in $columns) {
        if ($col -match '=') {
            $fieldName=($col -split '=')[0]
            $fieldType=($col -split '=')[1]
        } else {
            $fieldName=$col 
            $fieldType='string'
        }
        $fields += @{"fieldName"=$fieldName;"fieldType" = $fieldType}
    }

    $newlookup.description = $description
    $newlookup.fields = $fields
    $newlookup.primaryKeys = $primaryKeys
    if ($ttl) { $newlookup.ttl = $ttl }
    if ($sizeLimitAction) { $newlookup.sizeLimitAction = $sizeLimitAction }
    $newlookup.name = $name
    $newlookup.parentFolderId = $parentFolderId
    if ($dryrun) {
        return ($newlookup | ConvertTo-Json -Depth 10)
    } else {
        return (invoke-sumo -path "lookupTables" -method POST -session $sumo_session -v 'v1' -body $newlookup )
    }
}
 
<#
     .DESCRIPTION
     /v1/lookupTables/jobs/{jobId}/status,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER jobId
     jobId for get
 
     .EXAMPLE
     Get-LookupTableJobsStatusById -jobId 64D4336596622921 -sumo_session $abc

     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Get-LookupTableJobsStatusById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$jobId
    )
    return (invoke-sumo -path "lookupTables/jobs/$jobId/status" -method GET -session $sumo_session -v 'v1')
}
 
<#
     .DESCRIPTION
     /v1/lookupTables/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Remove-LookupTableById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "lookupTables/$id" -method DELETE -session $sumo_session -v 'v1')
}
 
<#
     .DESCRIPTION
     /v1/lookupTables/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Get-LookupTableById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "lookupTables/$id" -method GET -session $sumo_session -v 'v1')
}
 
<#
     .DESCRIPTION
     /v1/lookupTables/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Set-LookupTableById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "lookupTables/$id" -method PUT -session $sumo_session -v 'v1' -body $body )
}
 
<#
     .DESCRIPTION
     /v1/lookupTables/{id}/deleteTableRow,put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Remove-LookupTableRowById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "lookupTables/$id/deleteTableRow" -method PUT -session $sumo_session -v 'v1' -body $body )
}
 
<#
     .DESCRIPTION
     /v1/lookupTables/{id}/row,put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function New-LookupTableRowById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "lookupTables/$id/row" -method PUT -session $sumo_session -v 'v1' -body $body )
}
 
<#
     .DESCRIPTION
     /v1/lookupTables/{id}/truncate,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function New-LookupTableTruncateById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "lookupTables/$id/truncate" -method POST -session $sumo_session -v 'v1' -body $body )
}
 
<#
     .DESCRIPTION
     /v1/lookupTables/{id}/upload,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post
 
     .PARAMETER filepath
     path to csv file. 
 
     .PARAMETER merge
     false default
 
     .PARAMETER fileEncoding
     default "UTF-8"
 
     .EXAMPLE 
     update a lokup table using a csv.
     Set-LookupTableFromCsv -id 0000000001111111 -sumo_session $abc -filepath ./library/lookuptable-example2.csv -Verbose

     .OUTPUTS
     PSCustomObject. ID of job such as 64D4336596622921
 #>
 
 
function Set-LookupTableFromCsv {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$filepath,
        [parameter()][string] $merge,
        [parameter()][string] $fileEncoding = "UTF-8"
    )
    if ($merge) {
        $params['merge'] = $merge
    }
    if ($token) {
        $params['fileEncoding'] = $fileEncoding 
    }
 
    $multipartContent = New-MultipartContent -FilePath $filepath
    $customheaders = @{
        'Content-Type' = "multipart/form-data; boundary=$($multipartContent['boundary'])";
        "accept"       = "application/json"
    }

    return (invoke-sumo -path "lookupTables/$id/upload" -method POST -session $sumo_session -v 'v1' -body $multipartContent['multipartBody'] -params $params -headers $customheaders)
}
#endregion lookuptables.ps1

#region metricalertmonitors.ps1
# auto generated by srcgen metricsAlertMonitors 11/20/2020 9:17:48 AM 
# WARNING this code is auto generated and not tested yet.

<#
    .DESCRIPTION
    /v1/metricsAlertMonitors,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>


function Get-MetricsAlertMonitors {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "metricsAlertMonitors" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/metricsAlertMonitors,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function New-MetricsAlertMonitor {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "metricsAlertMonitors" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/metricsAlertMonitors/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Remove-MetricsAlertMonitorById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "metricsAlertMonitors/$id" -method DELETE -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/metricsAlertMonitors/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-MetricsAlertMonitorById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "metricsAlertMonitors/$id" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/metricsAlertMonitors/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-MetricsAlertMonitorById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "metricsAlertMonitors/$id" -method PUT -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/metricsAlertMonitors/{id}/mute,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function New-MetricsAlertMonitorMuteById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "metricsAlertMonitors/$id/mute" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/metricsAlertMonitors/{id}/unmute,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function New-MetricsAlertMonitorUnmuteById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "metricsAlertMonitors/$id/unmute" -method POST -session $sumo_session -v 'v1' -body $body )
 }
#endregion metricalertmonitors.ps1

#region metricsearch.ps1
# auto generated by srcgen metricsSearches 11/20/2020 9:17:48 AM 


<#
    .DESCRIPTION
    /v1/metricsSearches,post

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER body
    PSCustomObject body for post

    .OUTPUTS
    PSCustomObject.
#>


function New-MetricsSearch {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "metricsSearches" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/metricsSearches/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Remove-MetricsSearchById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "metricsSearches/$id" -method DELETE -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/metricsSearches/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-MetricsSearchById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "metricsSearches/$id" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/metricsSearches/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-MetricsSearchById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "metricsSearches/$id" -method PUT -session $sumo_session -v 'v1' -body $body )
 }
#endregion metricsearch.ps1

#region monitors.ps1
# auto generated by srcgen monitors 11/20/2020 9:17:48 AM 
# signifigant custom non apigen in this file!

<#
     .DESCRIPTION
     /v1/monitors,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session

     .PARAMETER ids
     a list of ids
 
     .OUTPUTS
     PSCustomObject.

     .EXAMPLE
    Get-MonitorsBulkByIds -ids "0000000000000001,0000000000000002,0000000000000003"
 #>
 
 
 function Get-MonitorsBulkByIds {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(Mandatory=$true)][string]$ids 
     )

    $params =@{'ids' = $ids}

    return (invoke-sumo -path "monitors" -method GET -session $sumo_session -v 'v1' -params $params )
 }


<#
     .DESCRIPTION
     /v1/monitors/path,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session

     .PARAMETER path
     montor or monitor folder object path
 
     .OUTPUTS
     PSCustomObject.

     .EXAMPLE
        Get-MonitorsObjectByPath -path '/Monitor/LB Demo Alerts'
 #>
 
 
 function Get-MonitorsObjectByPath {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(Mandatory=$true)][string]$path 
     )

    if ($path) { 
        $params =@{'path' = $path}
    } else {
        $params =@{}
    }

    return (invoke-sumo -path "monitors/path" -method GET -session $sumo_session -v 'v1' -params $params)
 }
 
 <#
     .DESCRIPTION
     /v1/monitors/root,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-MonitorsRoot {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "monitors/root" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/monitors/search,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER query
        Example: "createdBy:000000000000968B Test"
        The search query to find monitor or folder. Below is the list of different filters with examples:

        createdBy : Filter by the user's identifier who created the content. Example: createdBy:000000000000968B.
        createdBefore : Filter by the content objects created before the given timestamp(in milliseconds). Example: createdBefore:1457997222.
        createdAfter : Filter by the content objects created after the given timestamp(in milliseconds). Example: createdAfter:1457997111.
        modifiedBefore : Filter by the content objects modified before the given timestamp(in milliseconds). Example: modifiedBefore:1457997222.
        modifiedAfter : Filter by the content objects modified after the given timestamp(in milliseconds). Example: modifiedAfter:1457997111.
        type : Filter by the type of the content object. Example: type:folder.
        monitorStatus : Filter by the status of the monitor: Normal, Critical, Warning, MissingData, Disabled, AllTriggered. Example: monitorStatus:Normal.
        You can also use multiple filters in one query. For example to search for all content objects created by user with identifier 000000000000968B with creation timestamp after 1457997222 containing the text Test, the query would look like:

        createdBy:000000000000968B createdAfter:1457997222 Test

     .PARAMETER limit
    rows to return max 1000

    .PARAMETER token
    Continuation token to get the next page of results. A page object with the next continuation token is returned in the response body. Subsequent GET requests should specify the continuation token to get the next page of results


     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-MonitorsSearch {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(Mandatory=$true)][string] $query ,
        [parameter()][string] $limit = 100,
         [parameter()][string] $offset = 0
     )

     $params = @{'limit' = $limit; 'token' = $offset; 'query' = $query }

     return (invoke-sumo -path "monitors/search" -method GET -session $sumo_session -v 'v1' -params $params )
 }
 
 <#
     .DESCRIPTION
     /v1/monitors/usageInfo,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-MonitorsUsageInfo {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "monitors/usageInfo" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/monitors/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Remove-MonitorById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "monitors/$id" -method DELETE -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/monitors/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-MonitorsObjectById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "monitors/$id" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/monitors/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-MonitorById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "monitors/$id" -method PUT -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/monitors/{id}/copy,post
     Copy a monitor or folder in the monitors library
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post
 
     .PARAMETER parentid
     id of new parent object

     .PARAMETER name
     optional new name

     .PARAMETER description
     optional new description
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Copy-MonitorById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)][string] $parentid,
         [parameter(mandatory=$false)][string] $name,
         [parameter(mandatory=$false)][string] $description
     )
    $body = @{ "parentId" = $parentid; }
    if ($name) { $body['name'] = $name }
    if ($description) { $body['description'] = $description }

     return (invoke-sumo -path "monitors/$id/copy" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/monitors/{id}/export,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-MonitorExportById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "monitors/$id/export" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/monitors/{id}/move,post
     move a monitor or folder in the monitors library
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post
 
     .PARAMETER parentid
     id of new parent object

     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Move-MonitorById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)][string] $parentid
     )
    $body = @{ "parentId" = $parentid; }

     return (invoke-sumo -path "monitors/$id/move" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
 
 <#
     .DESCRIPTION
     /v1/monitors/{id}/path,get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-MonitorsObjectPathById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "monitors/$id/path" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/monitors/{parentId}/import,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER parentId
     parentId for post
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function New-MonitorImportById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$parentId,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "monitors/$parentId/import" -method POST -session $sumo_session -v 'v1' -body $body )
 }
#endregion monitors.ps1

#region oauth.ps1
# OAuth Management (Beta) cmdlets
# NOTE: These are Beta APIs - paths and schemas may change.
# Assumed base path: /v1/oauthScopes, /v1/oauthClients, /v1/oauthConsents


<#
    .DESCRIPTION
    /v1/oauthScopes,get - List available OAuth scopes (Beta)

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>
function Get-OAuthScopes {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session
    )
    return (invoke-sumo -path "oauthScopes" -method GET -session $sumo_session -v 'v1')
}


<#
    .DESCRIPTION
    /v1/oauthClients,get - List OAuth clients (Beta)

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER limit
    Max number of results to return. Defaults to 100.

    .PARAMETER token
    Continuation token for paginating through results.

    .OUTPUTS
    PSCustomObject.
#>
function Get-OAuthClients {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][int]$limit = 100,
        [parameter()][string]$token
    )
    $params = @{'limit' = $limit }
    if ($token) { $params['token'] = $token }
    return (invoke-sumo -path "oauthClients" -method GET -session $sumo_session -v 'v1' -params $params)
}


<#
    .DESCRIPTION
    /v1/oauthClients/{clientId},get - Get an OAuth client by ID (Beta)

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    The OAuth client ID.

    .OUTPUTS
    PSCustomObject.
#>
function Get-OAuthClientById {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "oauthClients/$id" -method GET -session $sumo_session -v 'v1')
}


<#
    .DESCRIPTION
    /v1/oauthClients,post - Create an OAuth client (Beta)

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER body
    PSCustomObject body for post. Expected fields:
      name        (string, required) - Display name of the OAuth client.
      description (string)           - Description of the OAuth client.
      redirectUris (string[])        - Allowed redirect URIs.
      oauthScopes  (string[])        - List of OAuth scope identifiers to grant.

    .OUTPUTS
    PSCustomObject.
#>
function New-OAuthClient {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "oauthClients" -method POST -session $sumo_session -v 'v1' -body $body)
}


<#
    .DESCRIPTION
    /v1/oauthClients/{clientId},put - Update an OAuth client (Beta)

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    The OAuth client ID.

    .PARAMETER body
    PSCustomObject body for put. Expected fields:
      name         (string)   - Display name of the OAuth client.
      description  (string)   - Description of the OAuth client.
      redirectUris (string[]) - Allowed redirect URIs.
      oauthScopes  (string[]) - List of OAuth scope identifiers to grant.

    .OUTPUTS
    PSCustomObject.
#>
function Set-OAuthClientById {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "oauthClients/$id" -method PUT -session $sumo_session -v 'v1' -body $body)
}


<#
    .DESCRIPTION
    /v1/oauthClients/{clientId},delete - Delete an OAuth client (Beta)

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    The OAuth client ID to delete.

    .OUTPUTS
    PSCustomObject.
#>
function Remove-OAuthClientById {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "oauthClients/$id" -method DELETE -session $sumo_session -v 'v1')
}


<#
    .DESCRIPTION
    /v1/oauthClients/{clientId}/secret/rotate,post - Rotate the client secret for an OAuth client (Beta)

    Returns a new client secret. The previous secret is immediately invalidated.

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    The OAuth client ID whose secret will be rotated.

    .OUTPUTS
    PSCustomObject. Contains the new clientSecret.
#>
function Reset-OAuthClientSecretById {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "oauthClients/$id/secret/rotate" -method POST -session $sumo_session -v 'v1')
}


<#
    .DESCRIPTION
    /v1/oauthConsents,get - List OAuth consents (Beta)

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER clientId
    Filter consents by OAuth client ID.

    .PARAMETER userId
    Filter consents by user ID.

    .PARAMETER limit
    Max number of results to return. Defaults to 100.

    .PARAMETER token
    Continuation token for paginating through results.

    .OUTPUTS
    PSCustomObject.
#>
function Get-OAuthConsents {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string]$clientId,
        [parameter()][string]$userId,
        [parameter()][int]$limit = 100,
        [parameter()][string]$token
    )
    $params = @{'limit' = $limit }
    if ($clientId) { $params['clientId'] = $clientId }
    if ($userId) { $params['userId'] = $userId }
    if ($token) { $params['token'] = $token }
    return (invoke-sumo -path "oauthConsents" -method GET -session $sumo_session -v 'v1' -params $params)
}


<#
    .DESCRIPTION
    /v1/oauthConsents/{consentId},delete - Delete (revoke) an OAuth consent (Beta)

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    The OAuth consent ID to delete/revoke.

    .OUTPUTS
    PSCustomObject.
#>
function Remove-OAuthConsentById {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "oauthConsents/$id" -method DELETE -session $sumo_session -v 'v1')
}
#endregion oauth.ps1

#region partitions.ps1
# auto generated by srcgen partitions 11/17/2020 2:22:05 PM 


<#
    .DESCRIPTION
    /v1/partitions,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>


function Get-Partitions {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "partitions" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/partitions,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER name
     The name of the partition.

     .PARAMETER routingExpression
     The query that defines the data to be included in the partition.

     .PARAMETER analyticsTier
     optional: 'frequent','infrequent','continuous','security', default continuous

    .PARAMETER retentionPeriod
    optional int days

    .PARAMETER dataForwardingId
    An optional ID of a data forwarding configuration to be used by the partition.
 
    .PARAMETER dryrun
    boolean - set to true to output the parition definition as JSON rather that post to sumo.

     .OUTPUTS
     PSCustomObject or json (if dryrun)
 #>
 
 
 function New-Partition {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)][string]$name,
         [parameter(mandatory=$True)][string]$routingExpression,
         [parameter(mandatory=$false)][string][ValidateSet('frequent','infrequent','continuous','security')]$analyticsTier = 'continuous',
         [parameter(mandatory=$false)][int]$retentionPeriod,
         [parameter(mandatory=$false)][string]$dataForwardingId,
         [parameter(mandatory=$false)][bool]$dryrun=$false

     )

     $partition = '{  "name": "apache", "routingExpression": "_sourcecategory=*/Apache", "analyticsTier": "continuous" }' | convertfrom-json -depth 10
     $partition.name = $name
     $partition.routingExpression = $routingExpression
     $partition.analyticsTier = $analyticsTier
     if ($retentionPeriod) {
       $partition | Add-Member -NotePropertyName retentionPeriod -NotePropertyValue $retentionPeriod
     }

     if ($dataForwardingId) {
        $partition | Add-Member -NotePropertyName dataForwardingId -NotePropertyValue $dataForwardingId
      }

    # isCompliant is not supported yet as it's a restricted feature.
      if ($dryrun) { return ($partition | convertto-json)} else {

          return (invoke-sumo -path "partitions" -method POST -session $sumo_session -v 'v1' -body $partition )
      }
 }
 
 <#
     .DESCRIPTION
     /v1/partitions/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-PartitionById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "partitions/$id" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/partitions/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-PartitionById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "partitions/$id" -method PUT -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/partitions/{id}/cancelRetentionUpdate,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function New-PartitionCancelRetentionUpdateById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "partitions/$id/cancelRetentionUpdate" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/partitions/{id}/decommission,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-PartitionDecommissionById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "partitions/$id/decommission" -method POST -session $sumo_session -v 'v1' )
 }
#endregion partitions.ps1

#region permissions.ps1
<#
    .DESCRIPTION
    /v2/content/{id}/permissions,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    id for get

    .OUTPUTS
    PSCustomObject.
#>

function Get-ContentPermissionsById {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $false)]$explicitOnly = $false       
    )
    $params = @{'explicitOnly' = $explicitOnly}
    return (invoke-sumo -path "content/$id/permissions" -method GET -session $sumo_session -v 'v2' -params $params)
}
 
<#
     .DESCRIPTION
     /v2/content/{id}/permissions/add,put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Set-ContentPermissionsAddById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "content/$id/permissions/add" -method PUT -session $sumo_session -v 'v2' -body $body )
}
 
<#
     .DESCRIPTION
     /v2/content/{id}/permissions/remove,put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Set-ContentPermissionsRemoveById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "content/$id/permissions/remove" -method PUT -session $sumo_session -v 'v2' -body $body )
}
#endregion permissions.ps1

#region roles.ps1
# auto generated by srcgen roles 11/20/2020 9:17:48 AM 


<#
    .DESCRIPTION
    /v1/roles,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>


function Get-Roles {

    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $limit = 100,
        [parameter()][string] $sortBy,
        [parameter()][string] $name,
        [parameter()][string] $token
         
    )
    $params = @{'limit' = $limit; }

    if ($token) { $params['token'] = $token }
    if ($name) { $params['name'] = $name }
    if ($sortBy) { $params['sortBy'] = $sortBy }

    return (invoke-sumo -path "roles" -method GET -session $sumo_session -v 'v1' -params $params)
}
 
<#
     .DESCRIPTION
     /v1/roles,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function New-Role {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "roles" -method POST -session $sumo_session -v 'v1' -body $body )
}
 
<#
     .DESCRIPTION
     /v1/roles/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Remove-RoleById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "roles/$id" -method DELETE -session $sumo_session -v 'v1')
}
 
<#
     .DESCRIPTION
     /v1/roles/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Get-RoleById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "roles/$id" -method GET -session $sumo_session -v 'v1')
}
 
<#
     .DESCRIPTION
     /v1/roles/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Set-RoleById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id,
        [parameter(mandatory = $True)]$body
    )
    return (invoke-sumo -path "roles/$id" -method PUT -session $sumo_session -v 'v1' -body $body )
}
 
<#
     .DESCRIPTION
     /v1/roles/{roleId}/users/{userId},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER roleId
     roleId for delete
 
     .PARAMETER userId
     userId for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Remove-RoleUserById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$roleId,
        [parameter(mandatory = $True)]$userId
    )
    return (invoke-sumo -path "roles/$roleId/users/$userId" -method DELETE -session $sumo_session -v 'v1')
}
 
<#
     .DESCRIPTION
     /v1/roles/{roleId}/users/{userId},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER roleId
     roleId for put
 
     .PARAMETER userId
     userId for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Set-RoleUserById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$roleId,
        [parameter(mandatory = $True)]$userId
    )
    return (invoke-sumo -path "roles/$roleId/users/$userId" -method PUT -session $sumo_session -v 'v1'  )
}
#endregion roles.ps1

#region scheduledviews.ps1

# /v1/scheduledViews

<#
    .DESCRIPTION
    get /v1/scheduledViews

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject. returns list
#>
function get-scheduledViews {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session
        
    )
    return (invoke-sumo -path "scheduledViews" -session $sumo_session -v 'v1')
}
#endregion scheduledviews.ps1

#region searchjob.ps1
# an alternative to the sumologic powerhshell sdk start-searchjob

<#
.SYNOPSIS
returns an epch time in ms or not from a date string provided.

.PARAMETER epochDate
Optinoal date, if not provided returns now

.PARAMETER format
can be auto in which case powershell tries default casting or a foramt string for ParseExact.

.OUTPUTS
long object as a ms or non ms ecoch time.

#>

Function get-epochDate () { 
    Param(
        [parameter(Mandatory = $false)][string] $epochDate,
        [parameter(Mandatory = $false)][string] $format = 'auto', # or say 'MM/dd/yyyy HH:mm:ss',
        [parameter(Mandatory = $false)][bool] $ms = $true

    )
    if ($epochDate) {
        try { 
            if ($format -eq 'auto') {
                $date = [datetime]$epochDate
            }
            else {
                $date = [Datetime]::ParseExact($epochDate, $format, $null)
            }
            $dateUTC = $date.ToUniversalTime()
            [int]$epoch = Get-Date $dateUTC -UFormat %s
        }
        catch {
            Write-Error "An error occurred parsing $epochDate using format string: $format"
            Write-Error $_.ScriptStackTrace
        }
    }
    else {
        $epoch = [int][double]::Parse((Get-Date (get-date).touniversaltime() -UFormat %s))
    }
    if ($ms) { [long]$epoch = $epoch * 1000 }
    return $epoch
}

# return a date string represenation of a epochtime
Function get-DateStringFromEpoch ($epoch) { 
    if ($epoch.toString() -match '[0-9]{13,14}' ) {
        $epoch = [long]($epoch / 1000)
    }
    return [string][timezone]::CurrentTimeZone.ToLocalTime(([datetime]'1/1/1970').AddSeconds($epoch)) 
}

# an alternative to the sumologic powerhshell sdk start-searchjob

<#
.SYNOPSIS
Returns an array of start and end times. ideally to run a query on.

.PARAMETER start
Optinoal date, if not provided returns now

.PARAMETER end
can be auto in which case powershell tries default casting or a foramt string for ParseExact.

.PARAMETER intervalms
an interval for timeslices expressessed as ms. default is 1 hour

.OUTPUTS
long object as a ms or non ms ecoch time.
example timeslice object:
Name                           Value
----                           -----
interval_ms                    3600000
startString                    04/05/2021 00:00:00
endString                      04/05/2021 01:00:00
start                          1617537600000
end                            1617541200000

#>

Function get-timeslices () { 
    Param(
        [parameter(Mandatory = $true)] $start,
        [parameter(Mandatory = $true)] $end,
        [parameter(Mandatory = $false)] [long]$intervalms = (1000 * 60 * 60)
    )

    $startEpocUtc = get-epochDate -epochDate $start
    $endEpochUtc = get-epochDate -epochDate $end

    $slices = @()
    $remaining = $endEpochUtc - $startEpocUtc
    $s = $startEpocUtc
    Write-Verbose "$start $startEpocUtc $end $endEpochUtc $s $remaining"

    while ($remaining -gt 0) {
        $e = $s + $intervalms

        if ($e -gt $endEpochUtc) { 
            $e = $endEpochUtc;
            $intervalms = $endEpochUtc - $s
        }
        else {
            $e = $s + $intervalms
        }

        $slices = $slices + @{ 
            'start'       = [long]$s; 
            'end'         = [long]$e; 
            'intervalms'  = [long]$intervalms; 
            "startString" = get-DateStringFromEpoch -epoch $s; 
            "endString"   = get-DateStringFromEpoch -epoch $e 
        }

        $s = $e + 0
        $remaining = $endEpochUtc - $e
    }

    return $slices
}

# note we return 1s 10 digit epoc times (not ms epcotimes)
function sumotime([string]$time) {
    
    if ($time -match 'm') {
        $multiplier = 60 
    }
    elseif ($time -match 's') {
        $multiplier = 1
    }
    elseif ($time -match 'h') {
        $multiplier = 60 * 60 
    }
    elseif ($time -match 'd') {
        $multiplier = 60 * 60 * 24
    }
    else { Write-Error "invalid sumo timespec must be m s h d (minutes, seconds, hours or days" }
    $t = $time -replace 'h|m|d|s|-', ''

    [long]$offset = ($t -as [int] ) * $multiplier 
    $now = [long][double]::Parse((Get-Date (get-date).touniversaltime() -UFormat %s)) 
    return [long]($now - $offset)
}
# this function would evaluate sumo time range expressions such as -15m or -1h to -5m
# note we return 1s 10 digit epoc times (not ms epcotimes)
function sumolast($last) {
    $last = $last.tolower()
    If ($last -match '^[^ ]+ [^ ]+$') {
        $f, $t = $last -split ' '
        $from = sumotime($f)
        $to = sumotime($t)
    }
    elseif ($last -match '^-[0-9]+[hmsd]$' ) {
        $from = sumotime($last)
        $to = [int][double]::Parse((Get-Date (get-date).touniversaltime() -UFormat %s))
    }
    else {
        Write-Error "Sumo last expression failed validation must be -<digit>[hmsd] or -<range><space>-<range> where range is -<digit>[hmsd]"
        return $false, $false
    }
    return $from, $to
}


function epocvalidation ($epoc) {
    if ($epoc.toString() -match '[0-9]{13}' ) {
        return [long]($epoc / 1000)
    }
    elseif ($epoc.toString() -match '[0-9]{10}' ) {
        return [long]($epoc )
    }
    else {
        write-error "epoc $epoc failed validation"
        return $false
    }
}


<#
.SYNOPSIS
Start a search job

.DESCRIPTION
Start a search job or create schema for a search job with -dryrun
Time can be specified with aboslute epoc for from, to or with last such as -last -5m or -last '-1h -7m'

.PARAMETER Query
The query used for the search in string. You can also use -File

.PARAMETER File
path to a file containing the query (alternative to -query)

.PARAMETER Last
A time span for query recent results. This is same as sumo search UI you can use a single range for a start and end range separated by a space for example:
-5m
-1h -7m

.PARAMETER From
Supply an aboslute epoc start time

.PARAMETER To
Supply an aboslute epoc end time

.PARAMETER TimeZone
Time zone used for time range query defaults to UTC

.PARAMETER byReceiptTime
string boolean Define as true to run the search using receipt time. By default, searches do not run by receipt time.

.PARAMETER autoParsingMode
This enables dynamic parsing, when specified as intelligent, Sumo automatically runs field extraction on your JSON log messages when you run a search. By default, searches run in performance mode.

.PARAMETER dryrun
if set to true function returns the query object that wouuld be submitted as -body
if set to false starts the search job and add's an id property to the return object.

.PARAMETER sumo_session
Specify a session, defaults to $sumo_session

.PARAMETER substitutions
an array of substitution hashes for parameterized queries. Each hash should have a replace and with key.
Each sub is replaced in the query text block.
Note the substitution is vs a json-ified version of the query object.
replace: is the regular expression to match the replace text
with: is the string to substitute for the matching pattern.
-substitutions @(@{'replace'='foo';'with'='bar'},@{'replace'='red';'with'='blue'};)

.EXAMPLE
New-SearchQuery -query 'error' -last '-5m' -sumo_session $be 

.OUTPUTS
PSObject for the search job which as id and link properties.

#>
function New-SearchQuery {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][long]$from,
        [parameter()][long]$to,
        [parameter()][string]$query,   
        [parameter()][string]$file, 
        [parameter()][string]$last,
        [parameter()][string]$timeZone = 'UTC',
        [parameter()][string]$byReceiptTime = 'False',
        [parameter()][string]$autoParsingMode = 'performance',
        [parameter(mandatory = $false)][bool]$dryrun = $true,
        [Parameter(Mandatory = $false)][array]$substitutions

    )

    $utcNow = [long][double]::Parse((Get-Date (get-date).touniversaltime() -UFormat %s)) * 1000

    # we must have a valid query
    if ($query) {
    }
    elseif ($file) {
        [string]$query = Get-Content -Path $file -Raw
    }
    else {
        Write-Error "New-SearchJob requires either -query or -file"
        return $null
    }

    if ($substitutions) {
        Write-Verbose 'activating substitutions'
        $query = batchReplace -in $query -substitutions $substitutions
    }

    if ($last) { 
        $from, $to = sumolast($last)
        if ($from -and $to ) {} else {
            Write-Error "sumo -last value vailed validation"
            return $null
        }

    }
    elseif ($from -and $to ) {
        $from = epocvalidation($from)
        $to = epocvalidation($to)
        if ($from -and $to) {
            Write-Verbose "from and to passed validation"
        }
        else {
            Write-Error "-from and -to of $from and $to do not match millisecond epoc time validation."
            return $null
        }
    }
    else {
        Write-Verbose "using default time range -5m"
        $from = $utcNow - (1000 * 60 * 5)
        $to = $utcNow
    }

    # in case it's not ms times which often it might be.
    if ($from -lt 10000000000) {
        $from = $from * 1000
    }

    if ($to -lt 10000000000) {
        $to = $to * 1000
    }

    $body = @{
        "query"           = $query
        "from"            = "$from"
        "to"              = "$to"
        "timeZone"        = $timeZone
        "byReceiptTime"   = $byReceiptTime
        "autoParsingMode" = $autoParsingMode
    }

    if ($dryrun ) {
        return $body
    }
    else {
        return (invoke-sumo -path "search/jobs" -method 'POST' -session $sumo_session  -body $body -v 'v1')
    }

}

<#
.SYNOPSIS
Start a search job using a body object, not to be confused with start-searchjob in powershell sdk

.DESCRIPTION
Start a search job with just a compliant body object.

.PARAMETER sumo_session
Specify a session, defaults to $sumo_session

.PARAMETER body
search job query body as per api spec, or produced with new-searchjobquery -dryrun $true

.OUTPUTS
PSObject for the search job which as id and link properties.

#>
function New-SearchJob {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)] $body
    )

    return (invoke-sumo -path "search/jobs" -method 'POST' -session $sumo_session  -body $body -v 'v1')
}

<#
.SYNOPSIS
call job status api 

.DESCRIPTION
call job status api for job id

.PARAMETER sumo_session
Specify a session, defaults to $sumo_session

.PARAMETER jobid
job id

.OUTPUTS
PSObject for the search job which as id and link properties.

#>
function get-SearchJobStatus {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)][string] $jobId

    )
    $j = invoke-sumo -path "search/jobs/$jobId" -method 'GET' -session $sumo_session -v 'v1'
    $j | Add-Member -NotePropertyName id -NotePropertyValue $jobId

    return $j
}

<#
.SYNOPSIS
export the records or messages from an search job that has finished.

.DESCRIPTION
get results of a search job.

.PARAMETER sumo_session
Specify a session, defaults to $sumo_session

.PARAMETER job
A job object from a previous search result that has an id property.

.PARAMETER  return
type of result to return in object from records or messages. defaults to records.

.PARAMETER limit
page size to poll results, defaults to 1000

.OUTPUTS
PSObject for the search job which as id and link properties.

#>
function Export-SearchJobEvents {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $true)] $job, 
        [parameter(Mandatory = $false)][string]  [ValidateSet("records", "messages")] $return = "records",
        [parameter(Mandatory = $false)][int] $limit = 1000

    )

    if ($job.id -and ($job.PSobject.Properties.name -match "messageCount") -and ($job.PSobject.Properties.name -match "recordCount") ) {

    }
    else { 
        Write-Error "passed -job object is missing required properties"
        return @()
    }

    $offset = 0

    if ($return -eq "records") {
        $totalresults = $job.recordCount
    }
    elseif ($return -eq "messages") {
        $totalresults = $job.messageCount
    }
    $remaining = $totalresults
    $resultSet = '{  "fields":[],  "records":[] , "messages": [] }' | ConvertFrom-Json

    While ($totalresults -gt 0 -and $remaining -gt 0) {
        $params = @{
            "offset" = $offset
            "limit"  = $limit
        }
        # get the page
        $page = (invoke-sumo -path "search/jobs/$($job.id)/$return" -method 'GET' -session $sumo_session   -v 'v1' -params $params)

        $resultSet.fields = $page.fields
        $resultSet.$return = $resultSet.$return + $page.$return

        $remaining = $remaining - $offset
        $offset = $offset + $limit
    }

    return $resultSet
}

<#
.SYNOPSIS
wrapper to poll for completion and return results either from a query or exisitng job.

.DESCRIPTION
wrapper to poll for completion and return results either from a query or exisitng job.

.PARAMETER sumo_session
Specify a session, defaults to $sumo_session

.PARAMETER query
optional query object from New-SearchQuery -dryrun

.PARAMETER jobid
optional id of an existing job

.PARAMETER job
optional job object with id of exiting job

.PARAMETER poll_secs
default 1, the poll interval to check for job completion.

.PARAMETER max_tries
default 60, the maximumum number of poll cycles to wait for completion

.PARAMETER return
"status","records","messages"
status returns on the job result object
records adds a records property contining the records results pages
messages adds a messages property containing the messages results pages

.EXAMPLE
$q = New-SearchQuery -query 'error| count by _sourcecategory | limit 7' -dryrun $true -last '-15m'
get-SearchJobResult -query $q -return status  

.OUTPUTS
PSObject for the search job which as id. May have records or messages properties.

#>
function get-SearchJobResult {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $false)] $query, # query object from New-SearchQuery -dryrun
        [parameter(Mandatory = $false)] $jobid, # job id of an existing completed job
        [parameter(Mandatory = $false)] $job, # job object
        [parameter(Mandatory = $false)][int] $poll_secs = 1,
        [parameter(Mandatory = $false)][int] $max_tries = 120,
        [parameter(Mandatory = $false)][string]  [ValidateSet("status", "records", "messages")] $return = "status"

    )

    if ($jobid) {
        Write-Verbose 'run by job id'

    }
    elseif ($job) {
        Write-Verbose 'run by job object'
        if ($job.id) {
            $jobid = $job.id
        }
        else { 
            Write-Error 'job object has no id property';
            return $job
        }
    }
    elseif ($query ) {
        Write-Verbose 'run by query'
        Write-Verbose "query: `n$($query | convertto-json -depth 10) `n"
        $job = New-SearchJob -body $query -sumo_session $sumo_session
        $jobid = $job.id
    }
    else {
        Write-Error 'you must provide a new -query object or -jobid of an existing job, or a -job object with id.'
    }
    
    $tries = 1
    $last = "none"

    While ($jobid -and ($max_tries -gt $tries)) {
        $tries = $tries + 1     
        Write-Verbose "polling job $jobid try: $tries of $max_tries"
        
        try {
            $job_state = get-SearchJobStatus -jobId $jobid -sumo_session $sumo_session
            if ($last -ne $job_state.state) {
                Write-Verbose "change status: from: $last to $($job_state.state) at $($tries * $poll_secs) seconds."
                $last = "$($job_state.state)"
            }
            else {
                Write-Verbose  ($job_state.state)
            }
    
            if ($job_state.state -eq 'DONE GATHERING RESULTS') {
                write-host "job: $jobid $($job_state.state) after $($tries * $poll_secs) seconds."
                break
            }
            elseif ($job_state.state -in @('CANCELLED', 'FORCE PAUSED')) {
                # terminal: the job will never reach DONE GATHERING RESULTS, so stop polling now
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

        # add the jobid 
        
    }   
    Write-Verbose "job poll completed: status: $($job_state.state) jobId: $jobid"
    if ($job_state.state -ne 'DONE GATHERING RESULTS') {
        Write-Error "$(_GetSumoJobFailureMessage -what "search job $jobid" -jobState $job_state -tries $tries -status $job_state.state)`n$($job_state | out-string)" -ErrorAction Stop; 
        return 
    }
    $job_state  | Add-Member -NotePropertyName id -NotePropertyValue $jobid -Force

    if ($return -eq "messages" ) {
        $job_state | Add-Member -NotePropertyName messages -NotePropertyValue (Export-SearchJobEvents -job $job_state -return 'messages')
    }
    elseif ($return -eq "records") {
        $job_state | Add-Member -NotePropertyName records -NotePropertyValue (Export-SearchJobEvents -job $job_state -return 'records')
    }

    return  $job_state
}



<#
.SYNOPSIS
Creates a query batch for repeating queries over a series of timeslices.

.DESCRIPTION
Run a query lots of times in series, useful for bulk data operationas such as export or building a view.
Creates an output job folder for example: ./output/jobs/bf512d66-6261-4cfd-bdbc-9d0c94a86e50  
This folder contains as queries folder of each query object to execute, and if dryrun=false each query is executed and output stored in the completed folder.

.PARAMETER sumo_session
Specify a session, defaults to $sumo_session

.PARAMETER query
the query string to run in the batch job.

.PARAMETER file
alternative to -query you can specify a file path of a query text file.

.PARAMETER outputPath
writes each job output to a path specified. Defaults to ./output

.PARAMETER startTimeString
start time  for the job

.PARAMETER endTimeString
end time  for the job

.PARAMETER intervalMs
ms intervals for batching start and end times.

.PARAMETER byReceiptTime
string boolean Define as true to run the search using receipt time. By default, searches do not run by receipt time.

.PARAMETER autoParsingMode
This enables dynamic parsing, when specified as intelligent, Sumo automatically runs field extraction on your JSON log messages when you run a search. By default, searches run in performance mode.

.PARAMETER poll_secs
default 1, the poll interval to check for job completion.

.PARAMETER max_tries
default 120, the maximumum number of poll cycles to wait for completion

.PARAMETER return
"status","records","messages"
status returns on the job result object
records adds a records property contining the records results pages
messages adds a messages property containing the messages results pages

.EXAMPLE
Create a batch job of queries 
New-SearchBatchJob -query 'error | limit 1'  -dryrun $false -return records

.EXAMPLE
batch job with more options
New-SearchBatchJob -query 'error | limit 5' -dryrun $false -return records -startTimeString ((Get-Date).AddMinutes(-60)) -endTimeString (Get-Date) -sumo_session $sanbox

.EXAMPLE
Run a query with query string in a text file.
New-SearchBatchJob -file './library/example.sumo' -dryrun $true  -return records -startTimeString ((Get-Date).AddMinutes(-180)) -endTimeString 'Wednesday, May 5, 2021 5:15:22 PM'

.OUTPUTS
returns the path of the batch job output and other properites as an object
for example:
Name                           Value                                                                                                                         ----                           -----                                                                                                                         
errors                         2
recordCount                    0
outputPath                     ./output/jobs/d3f059e6-c77f-432d-8631-29915c66d0a0
messageCount                   0
queries                        2
query                          some query
executed                       2
pendingWarnings                {}
pendingErrors                  {Field org_id not found, please check the spelling and try again. (520)}

#>
function New-SearchBatchJob {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(Mandatory = $false)] [string]$query, 
        [parameter(Mandatory = $false)] [string]$file, 
        [parameter(Mandatory = $false)] [string]$outputPath = './output', 
        [parameter(Mandatory = $false)] [string]$startTimeString = (Get-Date).AddMinutes(-60),
        [parameter(Mandatory = $false)] [string]$endTimeString = (Get-Date), 
        [parameter(Mandatory = $false)] [int]$intervalMs = (1000 * 60 * 60), 
        [parameter()] [string][ValidateSet("true", "false")] $byReceiptTime = 'False',
        [parameter()] [string][ValidateSet("performance", "intelligent")]$autoParsingMode = 'performance',
        [parameter(Mandatory = $false)][int] $poll_secs = 1,
        [parameter(Mandatory = $false)][int] $max_tries = 120,
        [parameter(Mandatory = $false)][string][ValidateSet("status", "records", "messages")] $return = "status",
        [parameter(mandatory = $false)][bool]$dryrun = $true
    )

    $batchJob = new-guid
    $yyyymmdd = (get-date).tostring("yyyyMMdd_hhmmss")
    $batchJob = "$($yyyymmdd)_$($batchJob)"

    # we must have a valid query
    if ($query) {
    }
    elseif ($file) {
        [string]$query = Get-Content -Path $file -Raw
    }
    else {
        Write-Error "New-SearchJob requires either -query or -file"
        return $null
    }

    write-host "Starting Batch Job: $batchjob at $(get-date)"
    Write-Verbose "start: $startTimeString end: $endTimeString intervalms: $intervalMs byreceittime: $byReceiptTime autoparsemode: $autoParsingMode poll_secs: $poll_secs retries: $max_tries"

    try {
        $timeslices = get-timeslices -start $startTimeString -end $endTimeString -intervalms $intervalMs
    }
    catch {
        Write-Error "An error occurred generating timeslices for $startTimeString to endTimeString with interval: intervalMs"
        Write-Error $_.ScriptStackTrace
    }

    New-Item -path "$outputPath" -Type Directory -ErrorAction SilentlyContinue -force | out-null
    New-Item -path "$outputPath/jobs/$batchjob/queries" -Type Directory -ErrorAction SilentlyContinue -force | out-null
    New-Item -path "$outputPath/jobs/$batchjob/completed" -Type Directory -ErrorAction SilentlyContinue -force | out-null

    $i = 0
    $executed = 0
    $errors = 0
    $messageCount=0
    $recordCount=0
    $pendingWarnings=@{}
    $pendingErrors=@{}


    foreach ($slice in $timeslices) {
        $i = $i + 1
        Write-Host "$i  from: $($slice['startString'])    to: $($slice['endString'])    file: $outputPath/jobs/$batchjob/queries/query_$($slice['start'])_$($slice['end']).json"
        try {
            $sliceQuery = new-searchQuery -query $query -from $slice['start'] -to $slice['end'] $query -byReceiptTime $byReceiptTime -autoParsingMode $autoParsingMode -sumo_session $sumo_session -dryrun $true #-verbose
            $sliceQuery | convertto-json -depth 10 | out-file -filepath "$outputPath/jobs/$batchjob/queries/query_$($slice['start'])_$($slice['end']).json"

            if ($dryrun -eq $false ) {
                write-host "Executing job: $i from $($slice['startString']) end $($slice['endString'])"
                $result = get-SearchJobResult -query $sliceQuery -sumo_session $sumo_session -poll_secs $poll_secs -max_tries $max_tries -return $return
                $jobpath = "$outputPath/jobs/$batchjob/completed/query_$($slice['start'])_$($slice['end']).json"
                write-verbose "writing output to: $jobpath"
                $result | convertto-json -depth 10| out-file -filepath $jobpath
                $executed = $executed + 1 
                if ($result.messagecount) { $messageCount=$result.messageCount+ 0}
                if ($result.recordcount) { $recordcount=$result.recordcount}
                if ($result.pendingWarnings) { 
                    foreach ($warning in $result.pendingWarnings) {
                        if($pendingWarnings["$warning"]) {
                            $pendingWarnings["$warning"]=$pendingWarnings["$warning"] + 1
                        } else {
                            $pendingWarnings["$warning"]=1
                        }
                    }
                }

                if ($result.pendingErrors) { 
                    foreach ($pendingError in $result.pendingErrors) {
                        if($pendingErrors["$pendingError"]) {
                            $pendingErrors["$pendingError"]=$pendingErrors["$pendingError"] + 1
                        } else {
                            $pendingErrors["$pendingError"]=1
                        }
                        $errors = $errors + 1
                    }
                }
            }
        }
        catch {
            Write-Error "An error occurred executing query slice from $($slice['startString']) end $($slice['endString'])"
            Write-Error $_.ScriptStackTrace
            $errors = $errors + 1
        }
    }

    $result  = @{
        "queries" = $i;
        "executed" =  $executed;
        "errors"  = $errors;
        "messageCount" = $messageCount;
        "recordCount" = $recordCount;
        "pendingWarnings" = $pendingWarnings;
        "pendingErrors" = $pendingErrors;
        "outputPath" = "$outputPath/jobs/$batchjob";
        "query" = $query;
    }

    Write-Verbose ($result | convertto-json | Out-String)
    return $result 
}
#endregion searchjob.ps1

#region slos.ps1

<#
    .DESCRIPTION
    Get the root folder of Slos Library
    v1/slos/root

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>


function Get-SlosRootFolder {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session
     )
     return (invoke-sumo -path "slos/root" -method GET -session $sumo_session -v 'v1' )
 }

 <#
     .DESCRIPTION
     /v1/slos/{id},get
     Get and SLO or SLO Folder by it's id.
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
function Get-SloById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "slos/$id" -method GET -session $sumo_session -v 'v1')
}



 <#
     .DESCRIPTION
     v1/slos/{id}/path,get
     Get path of slo object by id.
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-SloPathById {
 
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter(mandatory = $True)]$id
    )
    return (invoke-sumo -path "slos/$id/path" -method GET -session $sumo_session -v 'v1' )
}

<#
    .DESCRIPTION
    Get SlO object by Path.
    v1/slos/path

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>


function Get-SloByPath {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory = $True)]$path
     )
     return (invoke-sumo -path "slos/path" -method GET -session $sumo_session -v 'v1' -params @{'path' = $path} )
 }

 <#
    .DESCRIPTION
    Recursively return the entire SLO Tree starting at the id node (or root)

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    Id of parent node to start recursion. If empty will start are root SLO folder using Get-SlosRootFolder.

    .PARAMETER slos
    This is used for recursion to pass the parent object

    .PARAMETER childrenProperty
    defaults to $True. Set to false which removes the children property from the output for each node.
    
    .PARAMETER pathProperty
    defaults to $True. For each node a path property is added using Get-SloPathById

    .OUTPUTS
    PSCustomObject.
#>

function Get-SloTree {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory = $False)]$id,
         [parameter(Mandatory = $False)][Array]$slos = @(),
         [parameter(Mandatory = $False)][bool]$childrenProperty = $True,
         [parameter(Mandatory = $False)][bool]$pathProperty = $True
     )

     if ($null -eq $id) {
        $node = Get-SlosRootFolder
     } else {
        $node = Get-SloById -id $id
     }

    if ($pathProperty -eq $True) {
         $node | Add-Member -MemberType NoteProperty -Name path -Value ((Get-SloPathById -id $node.id).path)
    } 

    Write-Verbose "SLO Node: $($node.id) children: $($node.children.count) path $($node.path) slds: $($slos.count)"

    if ($childrenProperty -eq $False) {
        $slos += ($node | Select-Object -ExcludeProperty children) 
    } else {
        $slos += $node    
    }

    if ( $node.children.count -gt 0) {
        foreach ($child in $node.children) {
            $slos += Get-SloTree -id $child.id -sumo_session $sumo_session 
        }
    }
     return [Array]$slos
}
#endregion slos.ps1

#region sources.ps1
<#
    .DESCRIPTION
    get /collectors/[collectorId]/sources

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    Collector id.

    .PARAMETER Download
    Return the sources in local configuration (JSON file) format: { "api.version": "v1", "sources": [...] },
    as used by installed collectors with sourceSyncMode Json.

    .EXAMPLE
    get-sources -id 123 -Download | ConvertTo-Json -Depth 100 | Out-File ./sources.json

    .OUTPUTS
    PSCustomObject.
#>
function get-sources {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'existing public name, kept for compatibility')]
    [CmdletBinding()]
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $v = "v1",
        [parameter(Mandatory = $true)] $id,
        [parameter()][switch] $Download
    )
    if ($Download) {
        $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$id/sources" -params @{ download = 'true' }
        if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $id; return }
        return $r.Content
    }
    return (invoke-sumo -path "collectors/$id/sources" -session $sumo_session -v $v )
}



<#
    .DESCRIPTION
    get /collectors/[collectorId]/sources/[sourceId]

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>
function get-sourceById {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $v = "v1",
        [parameter(Mandatory = $true)] $id,
        [parameter(Mandatory = $true)] $sourceid


    )
    return (invoke-sumo -path "collectors/$id/sources/$sourceid" -session $sumo_session -v $v )
}

<#
    .DESCRIPTION
    POST /v1/collectors/{collectorId}/sources: adds one source to a collector.
    To add a source to many collectors, see Add-SourceToCollector.

    .PARAMETER CollectorId
    Collector id.

    .PARAMETER Body
    The source: an object, hashtable or JSON string, wrapped ({ "source": {...} }) or bare.

    .PARAMETER Path
    A .json file with the source.

    .EXAMPLE
    New-Source -CollectorId 123 -Body @{ sourceType = 'HTTP'; name = 'my-http'; category = 'prod/app' }

    .EXAMPLE
    New-Source -CollectorId 123 -Path ./library/source-hostmetrics.json

    .OUTPUTS
    PSCustomObject. the new source
#>
function New-Source {
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Body')]
    param(
        [Parameter(Mandatory)] $CollectorId,
        [Parameter(Mandatory, ParameterSetName = 'Body')] $Body,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string] $Path,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    $wrapped = _ConvertToSumoBody -InputObject $Body -Path $Path -Root source
    if (-not $PSCmdlet.ShouldProcess("collector $CollectorId", "add source '$($wrapped.source.name)'")) { return }
    $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$CollectorId/sources" -method POST -body $wrapped
    if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $CollectorId; return }
    return $r.Content.source
}

<#
    .DESCRIPTION
    PUT /v1/collectors/{collectorId}/sources/{sourceId}: replaces a source definition.
    Gets the source's current ETag first and sends it as If-Match, so the update fails (HTTP 412) if the
    source changed in the meantime. The body's id is set to -SourceId, as the API requires.
    To update a source on many collectors, see Update-SourceOnCollector.

    .PARAMETER CollectorId
    Collector id.

    .PARAMETER SourceId
    Source id.

    .PARAMETER Body
    The full source definition: an object, hashtable or JSON string, wrapped or bare. Usually the output
    of get-sourceById with properties changed.

    .PARAMETER Path
    A .json file with the source definition.

    .EXAMPLE
    $s = get-sourceById -id 123 -sourceid 456; $s.category = 'prod/new'; Set-Source -CollectorId 123 -SourceId 456 -Body $s

    .OUTPUTS
    PSCustomObject. the updated source
#>
function Set-Source {
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Body')]
    param(
        [Parameter(Mandatory)] $CollectorId,
        [Parameter(Mandatory)] $SourceId,
        [Parameter(Mandatory, ParameterSetName = 'Body')] $Body,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string] $Path,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    $wrapped = _ConvertToSumoBody -InputObject $Body -Path $Path -Root source
    $wrapped.source | Add-Member -NotePropertyName id -NotePropertyValue $SourceId -Force
    if (-not $PSCmdlet.ShouldProcess("source $SourceId on collector $CollectorId", 'update')) { return }
    $current = _GetSumoV1WithEtag -session $sumo_session -path "collectors/$CollectorId/sources/$SourceId" -key source
    $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$CollectorId/sources/$SourceId" -method PUT -body $wrapped -etag $current.ETag
    if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $SourceId; return }
    return $r.Content.source
}

<#
    .DESCRIPTION
    DELETE /v1/collectors/{collectorId}/sources/{sourceId}.

    .PARAMETER CollectorId
    Collector id. Bound from Get-CollectorSource output in the pipeline.

    .PARAMETER SourceId
    Source id. Bound from Get-CollectorSource output in the pipeline.

    .PARAMETER Force
    Don't ask for confirmation.

    .EXAMPLE
    Remove-Source -CollectorId 123 -SourceId 456

    .EXAMPLE
    get-collectorByName -Name test | Get-CollectorSource | Where-Object Name -like 'tmp-*' | Remove-Source

    .OUTPUTS
    None. Writes an error if the delete fails.
#>
function Remove-Source {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory, ValueFromPipelineByPropertyName)] $CollectorId,
        [Parameter(Mandatory, ValueFromPipelineByPropertyName)] $SourceId,
        [switch] $Force,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin {
        if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
    }
    process {
        if (-not $PSCmdlet.ShouldProcess("source $SourceId on collector $CollectorId", 'delete')) { return }
        $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$CollectorId/sources/$SourceId" -method DELETE
        if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $SourceId }
    }
}
#endregion sources.ps1

#region users.ps1
# auto generated by srcgen users 11/20/2020 9:17:48 AM 


<#
    .DESCRIPTION
    /v1/users,get

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER limit
    default 100 Limit the number of users returned in the response

    .PARAMETER token
    Continuation token to get the next page of results. A page object with the next continuation token is returned in the response body. Subsequent GET requests should specify the continuation token to get the next page of results. token is set to null when no more pages are left.

    .PARAMETER sortBy
    Sort the list of users by the firstName, lastName, or email field.

    .OUTPUTS
    PSCustomObject.
#>


function Get-Users {

    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter()][string] $limit = 100,
         [parameter(mandatory=$false)][string][ValidateSet('firstName','lastName','email')] $sortBy,
         [parameter()][string] $email,
         [parameter()][string] $token
     )
     $params = @{'limit' = $limit; }
     if ($token) { $params['token'] = $token }
     if ($email) { $params['email'] = $email }
     if ($sortBy) { $params['sortBy'] = $sortBy }     
     return (invoke-sumo -path "users" -method GET -session $sumo_session -v 'v1' -params $params)
 }
 
 <#
     .DESCRIPTION
     /v1/users,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function New-User {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "users" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/users/{id},delete
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for delete
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Remove-UserById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "users/$id" -method DELETE -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/users/{id},get
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for get
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Get-UserById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "users/$id" -method GET -session $sumo_session -v 'v1')
 }
 
 <#
     .DESCRIPTION
     /v1/users/{id},put
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-UserById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "users/$id" -method PUT -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/users/{id}/email/requestChange,post
     An email with an activation link is sent to the user’s new email address. The user must click the link in the email within seven days to complete the email address change, or the link will expire.
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function New-UserEmailRequestChangeById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "users/$id/email/requestChange" -method POST -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/users/{id}/mfa/disable,put
     Disable multi-factor authentication for given user.
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for put
 
     .PARAMETER body
     PSCustomObject body for put
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-UserMfaDisableById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id,
         [parameter(mandatory=$True)]$body
     )
     return (invoke-sumo -path "users/$id/mfa/disable" -method PUT -session $sumo_session -v 'v1' -body $body )
 }
 
 <#
     .DESCRIPTION
     /v1/users/{id}/password/reset,post
     Reset a user's password.
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Reset-UserPasswordById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "users/$id/password/reset" -method POST -session $sumo_session -v 'v1' )
 }
 
 <#
     .DESCRIPTION
     /v1/users/{id}/unlock,post
 
     .PARAMETER sumo_session
     Specify a session, defaults to $sumo_session
 
     .PARAMETER id
     id for post
 
     .PARAMETER body
     PSCustomObject body for post
 
     .OUTPUTS
     PSCustomObject.
 #>
 
 
 function Set-UserUnlockById {
 
    Param(
         [parameter()][SumoAPISession]$sumo_session = $sumo_session,
         [parameter(mandatory=$True)]$id
     )
     return (invoke-sumo -path "users/$id/unlock" -method POST -session $sumo_session -v 'v1' )
 }
#endregion users.ps1

Export-ModuleMember -Function @(
    'Add-SourceToCollector'
    'batchReplace'
    'convertSumoDecimalContentIdToHexId'
    'Copy-MonitorById'
    'copy-proppy'
    'Edit-DashboardPanelQueries'
    'epocvalidation'
    'Export-DashboardReport'
    'Export-SearchJobEvents'
    'Find-Collector'
    'Get-AccessKey'
    'Get-AccessKeyPersonal'
    'Get-AccountStatus'
    'Get-AccountSubdomain'
    'Get-AccountUsageForecast'
    'Get-AccountUsageReportJobStatus'
    'get-adminRecommended'
    'Get-AppById'
    'Get-AppInstallStatusById'
    'Get-Apps'
    'get-collectorById'
    'get-collectorByName'
    'Get-CollectorLatestVersion'
    'get-collectors'
    'Get-CollectorSource'
    'Get-CollectorUpgradeStatus'
    'Get-CollectorUpgradeTarget'
    'Get-CollectorVersionReport'
    'Get-ConnectionById'
    'Get-Connections'
    'get-ContentByPath'
    'get-ContentCopyJobStatus'
    'get-ContentExportJobResult'
    'get-ContentExportJobStatus'
    'Get-ContentFolderById'
    'Get-ContentFoldersImportStatusById'
    'get-ContentPath'
    'Get-ContentPermissionsById'
    'Get-DashboardById'
    'Get-DashboardContentIdById'
    'Get-DashboardReportJobsResultById'
    'Get-DashboardReportJobsStatusById'
    'Get-Dashboards'
    'get-DateStringFromEpoch'
    'get-epochDate'
    'get-ExportContent'
    'Get-ExtractionRuleById'
    'Get-ExtractionRules'
    'Get-FieldBuiltinById'
    'Get-FieldById'
    'Get-Fields'
    'Get-FieldsBuiltin'
    'Get-FieldsDropped'
    'Get-FieldsQuota'
    'get-Folder'
    'get-folderGlobalContent'
    'get-folderJobResult'
    'get-folderJobStatus'
    'get-GlobalFolder'
    'Get-HealthEventResources'
    'Get-HealthEvents'
    'Get-hierarchies'
    'Get-hierarchyById'
    'Get-IngestBudgetsv1'
    'Get-IngestBudgetsv2'
    'Get-IngestBudgetv1ById'
    'Get-IngestBudgetv1CollectorsById'
    'Get-IngestBudgetv2ById'
    'Get-LogSearchesEstimatedUsage'
    'Get-LookupTableById'
    'Get-LookupTableJobsStatusById'
    'Get-MetricsAlertMonitorById'
    'Get-MetricsAlertMonitors'
    'Get-MetricsSearchById'
    'Get-MonitorExportById'
    'Get-MonitorsBulkByIds'
    'Get-MonitorsObjectById'
    'Get-MonitorsObjectByPath'
    'Get-MonitorsObjectPathById'
    'Get-MonitorsRoot'
    'Get-MonitorsSearch'
    'Get-MonitorsUsageInfo'
    'Get-OAuthClientById'
    'Get-OAuthClients'
    'Get-OAuthConsents'
    'Get-OAuthScopes'
    'get-offlineCollectors'
    'Get-PartitionById'
    'Get-Partitions'
    'get-PersonalFolder'
    'Get-RoleById'
    'Get-Roles'
    'get-scheduledViews'
    'get-SearchJobResult'
    'get-SearchJobStatus'
    'Get-SloById'
    'Get-SloByPath'
    'Get-SloPathById'
    'Get-SlosRootFolder'
    'Get-SloTree'
    'get-sourceById'
    'get-sources'
    'get-timeslices'
    'Get-UpgradableCollector'
    'Get-UserById'
    'Get-Users'
    'getArrayIndex'
    'getQueryString'
    'Hide-SumoSecrets'
    'Install-SumoApp'
    'Invoke-CollectorUpgrade'
    'invoke-sumo'
    'Move-ContentById'
    'Move-MonitorById'
    'New-AccessKey'
    'New-AppInstallById'
    'New-Connection'
    'New-ConnectionTest'
    'new-ContentSession'
    'New-Dashboard'
    'New-DashboardReportJob'
    'New-ExtractionRule'
    'New-Field'
    'new-folder'
    'New-hierarchy'
    'New-HostedCollector'
    'New-IngestBudgetsv1'
    'New-IngestBudgetsv2'
    'New-LookupTable'
    'New-LookupTableRowById'
    'New-LookupTableTruncateById'
    'New-MetricsAlertMonitor'
    'New-MetricsAlertMonitorMuteById'
    'New-MetricsAlertMonitorUnmuteById'
    'New-MetricsSearch'
    'New-MonitorImportById'
    'New-MultipartBoundary'
    'New-MultipartContent'
    'New-OAuthClient'
    'New-Partition'
    'New-PartitionCancelRetentionUpdateById'
    'New-Role'
    'New-SearchBatchJob'
    'New-SearchJob'
    'New-SearchQuery'
    'New-Source'
    'New-User'
    'New-UserEmailRequestChangeById'
    'Remove-AccessKeyById'
    'Remove-Collector'
    'Remove-ConnectionById'
    'Remove-DashboardById'
    'Remove-ExtractionRuleById'
    'Remove-FieldById'
    'Remove-hierarchyById'
    'Remove-IngestBudgetv1ById'
    'Remove-IngestBudgetv1CollectorsById'
    'Remove-IngestBudgetv2ById'
    'Remove-LookupTableById'
    'Remove-LookupTableRowById'
    'Remove-MetricsAlertMonitorById'
    'Remove-MetricsSearchById'
    'Remove-MonitorById'
    'Remove-OAuthClientById'
    'Remove-OAuthConsentById'
    'Remove-OfflineCollectors'
    'Remove-RoleById'
    'Remove-RoleUserById'
    'Remove-Source'
    'Remove-UserById'
    'Reset-IngestBudgetv1UsageResetById'
    'Reset-IngestBudgetv2UsageResetById'
    'Reset-OAuthClientSecretById'
    'Reset-UserPasswordById'
    'Resolve-SumoEndpoint'
    'Set-AccessKeyById'
    'Set-Collector'
    'Set-ConnectionById'
    'Set-ContentFoldersById'
    'Set-ContentPermissionsAddById'
    'Set-ContentPermissionsRemoveById'
    'Set-DashboardById'
    'Set-ExtractionRuleById'
    'Set-FieldDisableById'
    'Set-FieldEnableById'
    'Set-IngestBudgetv1ById'
    'Set-IngestBudgetv1CollectorsById'
    'Set-IngestBudgetv2ById'
    'Set-LookupTableById'
    'Set-LookupTableFromCsv'
    'Set-MetricsAlertMonitorById'
    'Set-MetricsSearchById'
    'Set-MonitorById'
    'Set-OAuthClientById'
    'Set-PartitionById'
    'Set-PartitionDecommissionById'
    'Set-RoleById'
    'Set-RoleUserById'
    'Set-Source'
    'Set-UserById'
    'Set-UserMfaDisableById'
    'Set-UserUnlockById'
    'Start-AccountUsageReport'
    'Start-CollectorUpgrade'
    'start-ContentCopyJob'
    'start-ContentExportJob'
    'start-ContentImportJob'
    'sumolast'
    'sumotime'
    'Update-SourceOnCollector'
)
