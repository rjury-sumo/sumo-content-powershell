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
