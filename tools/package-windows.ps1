param(
  [Parameter(Mandatory)][string]$RunnerDirectory,
  [Parameter(Mandatory)][string]$Thumbprint,
  [Parameter(Mandatory)][string]$Version,
  [Parameter(Mandatory)][string]$OutputDirectory
)
$ErrorActionPreference = 'Stop'
$cert = Get-Item "Cert:\CurrentUser\My\$Thumbprint"
if (-not $cert.HasPrivateKey) { throw 'Signing key unavailable' }
$toolRoot = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
$sdk = Get-ChildItem $toolRoot -Directory | Where-Object {
    $_.Name -match '^\d+\.\d+\.\d+\.\d+$' -and
    (Test-Path "$($_.FullName)\x64\makeappx.exe") -and (Test-Path "$($_.FullName)\x64\signtool.exe")
} | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
if (-not $sdk) { throw 'Windows SDK packaging tools required' }
$layout = Join-Path $env:TEMP ("Apogeus-msix-" + [guid]::NewGuid())
New-Item -ItemType Directory $layout | Out-Null
Copy-Item "$RunnerDirectory\*" $layout -Recurse
New-Item -ItemType Directory -Force "$layout\data" | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'locugard-windows.ps1') "$layout\data\locugard-windows.ps1" -Force
Copy-Item (Join-Path $PSScriptRoot 'LocuGardPasskey.cs') "$layout\data\LocuGardPasskey.cs" -Force
if (-not $env:APOGEUS_CORE_ROOT) { throw 'Set APOGEUS_CORE_ROOT to the matching Apogeus server checkout' }
& python (Join-Path $PSScriptRoot 'package-provider-runtime.py') $env:APOGEUS_CORE_ROOT "$layout\data\providers"
if ($LASTEXITCODE) { throw 'Provider runtime packaging failed' }
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -Directory | Sort-Object { [version]$_.Parent.Parent.Name } -Descending | Select-Object -First 1
if (-not $crt) { throw 'Visual C++ x64 redistributable required' }
Copy-Item "$($crt.FullName)\*.dll" $layout
New-Item -ItemType Directory "$layout\Assets" | Out-Null
Add-Type -AssemblyName System.Drawing
$source = [Drawing.Bitmap]::new((Join-Path $PSScriptRoot '..\windows\runner\resources\app_icon.png'))
foreach ($size in 44,50,150) {
    $bitmap = [Drawing.Bitmap]::new($source, $size, $size)
    $bitmap.Save("$layout\Assets\logo$size.png", [Drawing.Imaging.ImageFormat]::Png)
    $bitmap.Dispose()
}
$source.Dispose()
$publisher = [Security.SecurityElement]::Escape($cert.Subject)
@"
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10" xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10" xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities" IgnorableNamespaces="uap rescap">
  <Identity Name="Apogeus.Desktop" Publisher="$publisher" Version="$Version" ProcessorArchitecture="x64" />
  <Properties><DisplayName>Apogeus</DisplayName><PublisherDisplayName>Apogeus</PublisherDisplayName><Logo>Assets\logo50.png</Logo></Properties>
  <Dependencies><TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.17763.0" MaxVersionTested="10.0.22621.0" /></Dependencies>
  <Resources><Resource Language="ru-RU" /></Resources>
  <Applications><Application Id="Apogeus" Executable="apogeus_app.exe" EntryPoint="Windows.FullTrustApplication"><uap:VisualElements DisplayName="Apogeus" Description="Apogeus" BackgroundColor="transparent" Square44x44Logo="Assets\logo44.png" Square150x150Logo="Assets\logo150.png" /></Application></Applications>
  <Capabilities><rescap:Capability Name="runFullTrust" /><DeviceCapability Name="microphone" /></Capabilities>
</Package>
"@ | Set-Content -Encoding utf8 "$layout\AppxManifest.xml"
New-Item -Force -ItemType Directory $OutputDirectory | Out-Null
$package = Join-Path $OutputDirectory "Apogeus-$Version-x64.msix"
& "$($sdk.FullName)\x64\makeappx.exe" pack /o /d $layout /p $package
if ($LASTEXITCODE) { throw 'MSIX packaging failed' }
& "$($sdk.FullName)\x64\signtool.exe" sign /fd SHA256 /sha1 $Thumbprint $package
if ($LASTEXITCODE) { throw 'MSIX signing failed' }
Export-Certificate -Cert $cert -FilePath "$OutputDirectory\Apogeus-publisher.cer" | Out-Null
$resolved = (Resolve-Path -LiteralPath $layout).Path
if ((Split-Path $resolved) -eq (Resolve-Path $env:TEMP).Path -and
    (Split-Path $resolved -Leaf) -match '^Apogeus-msix-[0-9a-f-]{36}$') {
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
