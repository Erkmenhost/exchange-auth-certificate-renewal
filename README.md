# Renew an expired Exchange Server Auth certificate

PowerShell script for Exchange Server when OWA and ECP show "Something went wrong" (HTTP 500) but mail still works, and `https://localhost/owa` shows:

    ASSERT: HMACProvider.GetCertificates:protectionCertificates.Length<1

The usual cause is an expired or missing Microsoft Exchange Server Auth Certificate.

## What it does

- Checks the current Auth certificate. If it is still valid, nothing is changed.
- Asks before it makes any change.
- Creates a new certificate, publishes it and restarts the Exchange Service Host and the OWA and ECP application pools.
- Puts the default SMTP certificate back if it was replaced by mistake.
- Does not delete any certificate or touch your public SSL certificate.

## How to run it

Save the file on an Exchange Mailbox server, open PowerShell as administrator and run:

    powershell -ExecutionPolicy Bypass -File C:\Temp\Renew-ExchangeAuthCert.ps1

If Exchange asks about the default SMTP certificate, type `N`. The default answer is Yes.

OWA and ECP may need a few hours before they open again. Don't create a second certificate while you wait.

More than one Exchange server: run it once. Hybrid with Microsoft 365: run the Hybrid Configuration Wizard again afterwards.

## Guide

Step by step, with the manual commands: https://erkmenhost.com/exchange-server-auth-certificate-expired

Microsoft also has a script that monitors and renews this certificate: https://aka.ms/MonitorExchangeAuthCertificate

Read the script and test it on one server first. It comes without warranty.
