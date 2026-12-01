[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Version,
    [Parameter(Mandatory)][string] $Commit,
    [Parameter(Mandatory)][string] $PackageDirectory,
    [string] $LegacyMsiPath
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($env:GITHUB_ACTIONS -cne 'true' -or -not $IsWindows) {
    throw 'Requires an elevated disposable Windows CI runner.'
}
$root = Join-Path $env:ProgramData 'fleetcfgd'
$installed = Join-Path $env:ProgramFiles 'fleetcfgd'
if ((Get-Service fleetcfgd -ErrorAction SilentlyContinue) -or
    (Test-Path -LiteralPath $root) -or (Test-Path -LiteralPath $installed)) {
    throw 'Refusing to modify an existing installation.'
}
$msi = Join-Path $PackageDirectory "fleetcfgd-$Version-windows-amd64.msi"
$archive = Join-Path $PackageDirectory "fleetcfgd-$Version-windows-amd64.zip"
$log = Join-Path $env:RUNNER_TEMP 'fleetcfgd-msi-install.log'
function Invoke-Msi([string] $Action) {
    $process = Start-Process msiexec.exe -ArgumentList "$Action `"$msi`" /qn /norestart /l*v `"$log`"" -Wait -PassThru
    if ($process.ExitCode -notin @(0, 3010)) { throw "MSI failed ($($process.ExitCode)); see $log" }
}
$legacyRoot = Join-Path $env:ProgramData 'dscregd'
if ($LegacyMsiPath) {
    if ((Get-Service dscregd -ErrorAction SilentlyContinue) -or (Test-Path -LiteralPath $legacyRoot)) {
        throw 'Refusing to modify an existing legacy installation.'
    }
    $legacyMsi = (Resolve-Path -LiteralPath $LegacyMsiPath).Path
    $targetMsi = $msi
    $msi = $legacyMsi
    Invoke-Msi '/i'
    $msi = $targetMsi
    if (-not (Get-Service dscregd -ErrorAction SilentlyContinue)) { throw 'Legacy MSI did not register its service.' }
    $legacyReport = Join-Path $legacyRoot 'reports\migration-fixture.json'
    [IO.File]::WriteAllText($legacyReport, '{}')
}
Invoke-Msi '/i'
try {
    if ($LegacyMsiPath) {
        if ((Get-Service dscregd -ErrorAction SilentlyContinue) -or
            [IO.File]::ReadAllText($legacyReport) -cne '{}') {
            throw 'MSI upgrade left the legacy service or changed its existing data.'
        }
        if (Test-Path (Join-Path $env:ProgramFiles 'dscregd\dscregd.exe')) {
            throw 'MSI upgrade left the legacy binary installed.'
        }
    }
    if (Get-Service fleetcfg -ErrorAction SilentlyContinue) { throw 'CLI must not be installed as a service.' }
    $machinePath = [Environment]::GetEnvironmentVariable('PATH', 'Machine')
    if ($installed.TrimEnd('\') -notin @($machinePath.Split(';') | ForEach-Object { $_.TrimEnd('\') })) {
        throw 'MSI did not add the CLI directory to the machine PATH.'
    }
    $savedPath = $env:PATH
    try {
        $env:PATH = $machinePath
        if ((Get-Command fleetcfg.exe -CommandType Application).Source -ine "$installed\fleetcfg.exe") {
            throw 'CLI is not accessible through PATH.'
        }
    }
    finally { $env:PATH = $savedPath }
    $service = Get-CimInstance Win32_Service -Filter "Name='fleetcfgd'"
    if ($service.StartName -ne 'NT AUTHORITY\LocalService' -or
        $service.StartMode -ne 'Manual' -or $service.State -ne 'Stopped') {
        throw 'Unexpected service identity, startup mode or state.'
    }
    foreach ($directory in @($root, "$root\reports")) {
        $acl = Get-Acl -LiteralPath $directory
        if (-not $acl.AreAccessRulesProtected) { throw 'Data ACL inheritance must be disabled.' }
        $allowed = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-19')
        foreach ($rule in $acl.Access) {
            $sid = $rule.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value
            if ($sid -notin $allowed) { throw "Unexpected data directory ACL: $sid" }
        }
    }
    python .\packaging\verify-installed.py --binary "$installed\fleetcfgd.exe" --archive $archive `
        --root $root --config "$root\config.json" --version $Version --commit $Commit --service windows
    if ($LASTEXITCODE -ne 0) { throw 'Installed package smoke test failed.' }
    # Stop/remove must also work while the service is running.
    Start-Service fleetcfgd
}
finally {
    Invoke-Msi '/x'
}
if ((Get-Service fleetcfgd -ErrorAction SilentlyContinue) -or (Test-Path "$installed\fleetcfgd.exe") -or
    (Test-Path "$installed\fleetcfg.exe")) {
    throw 'Uninstall left the service or executable behind.'
}
$machinePath = [Environment]::GetEnvironmentVariable('PATH', 'Machine')
if ($installed.TrimEnd('\') -in @($machinePath.Split(';') | ForEach-Object { $_.TrimEnd('\') })) {
    throw 'Uninstall left the CLI machine PATH entry behind.'
}
if (-not (Test-Path "$root\registry.db") -or -not (Test-Path "$root\config.json") -or
    -not (Test-Path "$root\reports")) { throw 'Uninstall removed operator data.' }
if (@(Get-ChildItem -LiteralPath "$root\reports" -File).Count -eq 0) { throw 'Uninstall removed stored reports.' }
Write-Output 'MSI service lifecycle, private data ACLs and uninstall preservation passed.'
