param(
    [Parameter(Mandatory)][ValidateSet('register','pair','check','login')][string]$Action,
    [string]$Origin,
    [string]$EnrollmentId,
    [string]$SecretFile,
    [string]$DeviceId,
    [int]$ChannelPort = 8766,
    # Accepted for compatibility with earlier clients. WebAuthn always requires UV.
    [switch]$SkipVerify
)
$ErrorActionPreference = 'Stop'
function Resolve-LocuGardOrigin([string]$Value) {
    if ([string]::IsNullOrWhiteSpace($Value)) { throw 'LocuGard HTTPS origin is required (-Origin)' }
    $uri = $null
    if (-not [Uri]::TryCreate($Value.Trim(), [UriKind]::Absolute, [ref]$uri)) {
        throw 'Invalid LocuGard origin'
    }
    if ($uri.Scheme -cne 'https' -or [string]::IsNullOrEmpty($uri.Host) -or
        -not [string]::IsNullOrEmpty($uri.UserInfo) -or -not [string]::IsNullOrEmpty($uri.Query) -or
        -not [string]::IsNullOrEmpty($uri.Fragment) -or ($uri.AbsolutePath -ne '' -and $uri.AbsolutePath -ne '/')) {
        throw 'LocuGard origin must be a bare https://host[:port] URL'
    }
    $hostPart = $uri.Host.ToLowerInvariant()
    if ($uri.IsDefaultPort) { return "https://$hostPart" }
    return "https://${hostPart}:$($uri.Port)"
}
function Get-LocuGardKeyName([string]$NormalizedOrigin) {
    $canonical = Resolve-LocuGardOrigin $NormalizedOrigin
    $uri = [uri]$canonical
    if ($uri.Port -eq 8443 -and $uri.HostNameType -ne [UriHostNameType]::IPv6) {
        return "Apogeus-LocuGard-$($uri.Host.ToLowerInvariant())"
    }
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hash = ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($canonical)) | ForEach-Object { $_.ToString('x2') }) -join ''
    } finally {
        $sha.Dispose()
    }
    return "Apogeus-LocuGard_v2_$hash"
}
function Post($path, $body) {
    Invoke-RestMethod "$origin$path" -Method Post -ContentType application/json -MaximumRedirection 0 -Body ($body | ConvertTo-Json -Depth 8 -Compress)
}
function HexBytes([string]$hex) {
    if ($hex -notmatch '^(?:[0-9a-fA-F]{2})+$') { throw 'Invalid hex' }
    for ($i=0; $i -lt $hex.Length; $i+=2) { [Convert]::ToByte($hex.Substring($i,2),16) }
}
function DerInteger([byte[]]$value) {
    $i = 0
    while ($i -lt $value.Length-1 -and $value[$i] -eq 0) { $i++ }
    $bytes = $value[$i..($value.Length-1)]
    if ($bytes[0] -ge 128) { $bytes = @(0) + $bytes }
    @(2,$bytes.Length) + $bytes
}
function Get-PlatformAssertion($rpId, $clientData, $timeoutMs, [string[]]$allowed) {
    Add-Type -Path (Join-Path $PSScriptRoot 'LocuGardPasskey.cs')
    [LocuGardPasskey]::Get($rpId, $clientData, [uint32]$timeoutMs, $allowed)
}
function Submit-AppLogin($challenge, $deviceId, $signature, [string]$TargetOrigin = $origin) {
    $resolvedOrigin = Resolve-LocuGardOrigin $TargetOrigin
    $options = $challenge.passkey_options
    $expected = [Convert]::ToBase64String([byte[]](HexBytes $challenge.challenge_hex)).TrimEnd('=').Replace('+','-').Replace('/','_')
    if ($null -eq $options -or $options.rpId -cne ([uri]$resolvedOrigin).Host.ToLowerInvariant() -or $challenge.rp_id -cne $options.rpId -or
        $options.challenge -cne $expected -or $options.userVerification -cne 'required') {
        throw 'Invalid LocuGard passkey request'
    }
    $clientData = @{type='webauthn.get'; challenge=$expected; origin=$resolvedOrigin; crossOrigin=$false} | ConvertTo-Json -Compress
    [string[]]$allowed = @(foreach ($entry in $options.allowCredentials) {
        if ($entry.type -cne 'public-key' -or $entry.id -cnotmatch '^[A-Za-z0-9_-]+$') { throw 'Invalid credential descriptor' }
        $entry.id
    })
    $assertion = Get-PlatformAssertion $options.rpId $clientData $options.timeout $allowed
    Post '/auth/app/login/verify' @{device_id=$deviceId; challenge_id=$challenge.challenge_id; signature_b64=$signature; passkey_assertion=$assertion; audience='apogeus'}
}
if ($MyInvocation.InvocationName -eq '.') { return }
$origin = Resolve-LocuGardOrigin $Origin
$provider = [Security.Cryptography.CngProvider]::new('Microsoft Platform Crypto Provider')
if ($Action -eq 'register') {
    if (!$EnrollmentId -or !$SecretFile) { throw 'EnrollmentId and SecretFile required' }
    $registration = @{enrollment_id=$EnrollmentId; secret=[IO.File]::ReadAllText($SecretFile).Trim()}
    $challenge = Post '/auth/app/register/options' $registration
    $subject = $EnrollmentId
    $operation = 'app_register'
} elseif ($Action -eq 'pair') {
    $challenge = Post '/auth/app/pair/start' @{device_name="Apogeus Windows ($env:COMPUTERNAME)"; hardware_binding=$true}
    $subject = $challenge.pair_id
    $operation = 'app_pair'
} else {
    if (!$DeviceId) { throw 'DeviceId required' }
    $challenge = Post '/auth/app/login/options' @{device_id=$DeviceId}
    $subject = $DeviceId
    $operation = 'app_login'
}
$name = Get-LocuGardKeyName $origin
if (![Security.Cryptography.CngKey]::Exists($name,$provider) -and ($Action -eq 'register' -or $Action -eq 'pair')) {
    $parameters = [Security.Cryptography.CngKeyCreationParameters]::new()
    $parameters.Provider = $provider
    $key = [Security.Cryptography.CngKey]::Create([Security.Cryptography.CngAlgorithm]::ECDsaP256,$name,$parameters)
} else {
    $key = [Security.Cryptography.CngKey]::Open($name,$provider)
}
$signer = [Security.Cryptography.ECDsaCng]::new($key)
try {
    $prefix = [Text.Encoding]::UTF8.GetBytes("locugard:${operation}:$($challenge.rp_id):${subject}:")
    $raw = $signer.SignData([byte[]]($prefix + (HexBytes $challenge.challenge_hex)), [Security.Cryptography.HashAlgorithmName]::SHA256)
    $ints = @(DerInteger $raw[0..31]) + @(DerInteger $raw[32..63])
    $signature = [Convert]::ToBase64String([byte[]](@(48,$ints.Length) + $ints))
    if ($Action -eq 'register') {
        $xy = $key.Export([Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob)
        $spki = @(HexBytes '3059301306072a8648ce3d020106082a8648ce3d03010703420004') + $xy[8..71]
        $pem = "-----BEGIN PUBLIC KEY-----`n" + [Convert]::ToBase64String([byte[]]$spki) + "`n-----END PUBLIC KEY-----"
        $body = $registration + @{challenge_id=$challenge.challenge_id; device_name="Apogeus Windows ($env:COMPUTERNAME)"; requested_role='owner'; public_key_pem=$pem; signature_b64=$signature; hardware_binding=$true}
        Post '/auth/app/register/submit' $body | Select-Object device_id,request_id,key_fingerprint,state
    } elseif ($Action -eq 'pair') {
        $xy = $key.Export([Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob)
        $spki = @(HexBytes '3059301306072a8648ce3d020106082a8648ce3d03010703420004') + $xy[8..71]
        $pem = "-----BEGIN PUBLIC KEY-----`n" + [Convert]::ToBase64String([byte[]]$spki) + "`n-----END PUBLIC KEY-----"
        $submitted = Post '/auth/app/pair/submit-key' @{pair_id=$challenge.pair_id; poll_secret=$challenge.poll_secret; public_key_pem=$pem; signature_b64=$signature}
        @{
            pair_id = $challenge.pair_id
            poll_secret = $challenge.poll_secret
            user_code = $submitted.user_code
            verification_url = $submitted.verification_url
            key_fingerprint = $submitted.key_fingerprint
            expires_at = $submitted.expires_at
        } | ConvertTo-Json -Compress
    } else {
        $session = Submit-AppLogin $challenge $DeviceId $signature
        if ($Action -eq 'login') {
            $session | Select-Object access_token,refresh_token,access_expires_in | ConvertTo-Json -Compress
            return
        }
        $headers = @{Authorization="Bearer $($session.access_token)"}
        try {
            Invoke-RestMethod "http://127.0.0.1:$ChannelPort/api/v1/session" -MaximumRedirection 0 -Headers $headers | Select-Object account_id,device_id,role,instance_id
        } finally {
            Invoke-RestMethod "$origin/auth/app/logout" -Method Post -MaximumRedirection 0 -Headers $headers | Out-Null
        }
    }
} finally {
    $signer.Dispose()
    $key.Dispose()
}
