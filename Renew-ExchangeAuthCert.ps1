# Renews an expired or missing Exchange Server Auth (OAuth) certificate.
# By ErkmenHost - https://erkmenhost.com/exchange-server-auth-certificate-expired
#
# Run in PowerShell as administrator on an Exchange Mailbox server:
#   powershell -ExecutionPolicy Bypass -File C:\Temp\Renew-ExchangeAuthCert.ps1
#
# - If the current Auth certificate is still valid, nothing is changed.
# - No certificate is deleted. IIS bindings and your public certificate are not touched.
# - It asks for confirmation before making changes.
# Provided as is, without warranty. Read it before you run it.

$ErrorActionPreference = 'Stop'
$server = $env:COMPUTERNAME
$name   = 'Microsoft Exchange Server Auth Certificate'

function Say($text, $color = 'Gray') { Write-Host $text -ForegroundColor $color }
function Stop-Here($text) { Say ''; Say "STOPPED: $text" 'Red'; exit 1 }
function Get-LocalCert($thumb) {
    if (-not $thumb) { return $null }
    Get-Item -Path "Cert:\LocalMachine\My\$thumb" -ErrorAction SilentlyContinue
}
function Get-ReadyTime($cert) {
    # Estimate only: some admins report that Exchange accepts the new certificate
    # later by the server's UTC offset. Microsoft does not document this.
    $offset = [TimeZoneInfo]::Local.GetUtcOffset((Get-Date))
    if ($offset -lt [TimeSpan]::Zero) { $offset = [TimeSpan]::Zero }
    $cert.NotBefore.Add($offset).AddMinutes(3)
}

try {
    # --- 1. Running as administrator?
    $me = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    $isAdmin = $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) { Stop-Here 'PowerShell is not running as administrator. Right-click > Run as administrator.' }

    # --- 2. Load the Exchange commands
    if (-not (Get-Command Get-AuthConfig -ErrorAction SilentlyContinue)) {
        if (-not $env:ExchangeInstallPath) { Stop-Here 'Exchange was not found on this computer.' }
        Say 'Loading the Exchange commands, this can take a while...'
        . "$env:ExchangeInstallPath\bin\RemoteExchange.ps1"
        Connect-ExchangeServer -auto -ClientApplication:ManagementShell
    }
    if (-not (Get-Command Get-AuthConfig -ErrorAction SilentlyContinue)) {
        Stop-Here 'The Exchange commands could not be loaded. Try again in the Exchange Management Shell.'
    }

    # --- 3. Current state
    $servers  = @(Get-ExchangeServer | Where-Object { "$($_.ServerRole)" -notmatch 'Edge' })
    $oldThumb = (Get-AuthConfig).CurrentCertificateThumbprint
    $old      = Get-LocalCert $oldThumb

    Say ''
    Say 'Exchange Auth certificate renewal - erkmenhost.com' 'Cyan'
    Say ''
    Say "Server               : $server" 'Cyan'
    Say "Exchange servers     : $(($servers | ForEach-Object { $_.Name }) -join ', ')"
    Say "Server time          : $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
    Say "Auth certificate     : $oldThumb"
    if ($old) { Say "Expires              : $($old.NotAfter.ToString('yyyy-MM-dd HH:mm'))" }
    else      { Say 'Expires              : (not found on this server)' 'Yellow' }

    # --- 4. Still valid: change nothing
    if ($old -and $old.NotAfter -gt (Get-Date)) {
        Say ''
        Say 'The Auth certificate is VALID. Nothing was changed.' 'Green'
        $ready = Get-ReadyTime $old
        if ($ready -gt (Get-Date)) {
            Say "The certificate is new. Try OWA after this time (estimate): $($ready.ToString('yyyy-MM-dd HH:mm'))" 'Yellow'
        }
        exit 0
    }

    # Missing here but valid on another server: do not create a new one
    if (-not $old -and $oldThumb) {
        foreach ($s in ($servers | Where-Object { $_.Name -ne $server })) {
            $remote = $null
            try { $remote = Get-ExchangeCertificate -Server $s.Name -Thumbprint $oldThumb -ErrorAction Stop } catch { }
            if ($remote -and $remote.NotAfter -gt (Get-Date)) {
                Stop-Here "A valid certificate exists on $($s.Name). Do not create a new one, copy it from there."
            }
        }
    }

    # --- 5. Confirmation
    Say ''
    Say 'The Auth certificate has expired or is missing. A new one will be created.' 'Yellow'
    Say 'The OWA and ECP application pools will be restarted. No certificate will be deleted.'
    if ((Read-Host 'Continue? (Y/N)') -notmatch '^[yY]') { Say 'Cancelled, nothing was changed.'; exit 0 }

    $smtpBefore = (Get-TransportService $server).InternalTransportCertificateThumbprint

    # --- 6. New certificate
    Say ''
    Say '**************************************************************' 'Yellow'
    Say '  If you are asked about the default SMTP certificate, type N.' 'Yellow'
    Say '  (Do NOT just press Enter: the default answer is Y)' 'Yellow'
    Say '**************************************************************' 'Yellow'
    $new = New-ExchangeCertificate -Server $server -KeySize 2048 -PrivateKeyExportable $true `
        -SubjectName "cn=$name" -FriendlyName $name -DomainName @()
    $newThumb = $new.Thumbprint
    if (-not $newThumb) { Stop-Here 'The new certificate was not created. The Auth configuration was not changed.' }
    Say "New certificate      : $newThumb" 'Green'

    # If Y was pressed by mistake, put the SMTP certificate back
    $smtpAfter = (Get-TransportService $server).InternalTransportCertificateThumbprint
    if ($smtpBefore -and $smtpAfter -ne $smtpBefore) {
        Say 'The SMTP certificate was changed, putting the old one back...' 'Yellow'
        Enable-ExchangeCertificate -Server $server -Thumbprint $smtpBefore -Services SMTP -Force
    }

    # --- 7. Set and publish
    Set-AuthConfig -NewCertificateThumbprint $newThumb -NewCertificateEffectiveDate (Get-Date) -Force
    Set-AuthConfig -PublishCertificate
    $current = (Get-AuthConfig).CurrentCertificateThumbprint
    if ($current -ne $newThumb) { Stop-Here "The new certificate did not become active. Active one: $current" }

    # --- 8. Services
    Say 'Restarting the service and application pools...'
    Restart-Service MSExchangeServiceHost
    Import-Module WebAdministration -ErrorAction SilentlyContinue
    Restart-WebAppPool MSExchangeOWAAppPool
    Restart-WebAppPool MSExchangeECPAppPool

    # --- 9. Result
    $cert = Get-LocalCert $newThumb
    Say ''
    Say 'DONE: the new Auth certificate is active.' 'Green'
    if ($cert) {
        Say "Expires              : $($cert.NotAfter.ToString('yyyy-MM-dd HH:mm'))"
        Say "Try OWA after        : $((Get-ReadyTime $cert).ToString('yyyy-MM-dd HH:mm')) (estimate)" 'Yellow'
    }
    Say 'If the error is still there at that time, run:'
    Say '  Restart-WebAppPool MSExchangeOWAAppPool'
    Say '  Restart-WebAppPool MSExchangeECPAppPool'
    if ($servers.Count -gt 1) {
        Say 'There are other Exchange servers in this organization. Do NOT create another certificate there;' 'Yellow'
        Say 'only restart the MSExchangeServiceHost service and the two application pools.' 'Yellow'
    }
    if (Get-HybridConfiguration -ErrorAction SilentlyContinue) {
        Say 'Microsoft 365 hybrid setup found: run the Hybrid Configuration Wizard again.' 'Yellow'
    }
}
catch {
    Stop-Here $_.Exception.Message
}
