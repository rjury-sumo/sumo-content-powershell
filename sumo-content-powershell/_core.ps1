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