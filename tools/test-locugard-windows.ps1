$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/locugard-windows.ps1" -Action login -Origin 'https://identity.example:8443'
Add-Type -Path "$PSScriptRoot/LocuGardPasskey.cs"

$rp = ([uri]$origin).Host
$options = @{rpId=$rp; challenge='-_8'; userVerification='required'; timeout=60000}
$challenge = @{rp_id=$rp; challenge_hex='fbff'; challenge_id='attempt'; passkey_options=$options}
$script:verified = 0
$script:cancel = $false
function Get-PlatformAssertion($rpId, $clientData, $timeoutMs, [string[]]$allowed) {
    $data = $clientData | ConvertFrom-Json
    if ($rpId -cne $rp -or $data.origin -cne $origin -or $data.type -cne 'webauthn.get' -or
        $data.challenge -cne '-_8' -or $data.crossOrigin -ne $false -or $timeoutMs -ne 60000 -or
        $allowed.Count -ne @($options.allowCredentials | Where-Object { $_ }).Count) { throw 'Incorrect WebAuthn request' }
    if ($script:cancel) { throw 'Cancelled in platform prompt' }
    return @{type='public-key'; rawId='fixture'; response=@{signature='opaque'}}
}
function Invoke-RestMethod($Uri, $Method, $ContentType, $MaximumRedirection, $Body) {
    $data = $Body | ConvertFrom-Json
    if ($Uri -cne "$origin/auth/app/login/verify" -or $MaximumRedirection -ne 0 -or
        $data.audience -cne 'apogeus' -or $data.challenge_id -cne 'attempt' -or
        $data.device_id -cne 'device' -or $data.signature_b64 -cne 'device-signature' -or
        $data.passkey_assertion.response.signature -cne 'opaque' -or
        $data.PSObject.Properties.Name -contains 'user_verified') { throw 'Incorrect verify request' }
    $script:verified++
}
Submit-AppLogin $challenge 'device' 'device-signature'
$options.allowCredentials = @(@{type='public-key'; id='AQ'})
Submit-AppLogin $challenge 'device' 'device-signature'
$script:cancel = $true
try { Submit-AppLogin $challenge 'device' 'device-signature'; throw 'Unexpected success' }
catch { if ($_.Exception.Message -ne 'Cancelled in platform prompt') { throw } }
$options.rpId = 'other.example'
try { Submit-AppLogin $challenge 'device' 'device-signature'; throw 'Unexpected success' }
catch { if ($_.Exception.Message -ne 'Invalid LocuGard passkey request') { throw } }
if ($script:verified -ne 2) { throw 'Unexpected number of verify requests' }
Write-Output 'Windows app login contract passed'
