# Edge DMA Uninstall Policy

A small PowerShell script that enables the Windows regional policy entry used to expose the official Microsoft Edge uninstall option.

The script is designed for users who want to remove the Microsoft Edge browser while keeping Microsoft Edge WebView2 Runtime available for applications that depend on it.

## What this does

This script patches this Windows policy file:

```text
C:\Windows\System32\IntegratedServicesRegionPolicySet.json
```

It looks for the policy item with this comment:

```text
Edge is uninstallable.
```

Then it enables that policy for one or more region codes.

After a reboot, Windows may expose the normal Microsoft Edge uninstall option under:

```text
Settings -> Apps -> Installed apps -> Microsoft Edge -> Uninstall
```

## What this does not do

This script does not:

* Delete Microsoft Edge files directly
* Delete Microsoft Edge WebView2 Runtime
* Delete Microsoft Edge Update
* Disable EdgeUpdate services or scheduled tasks
* Use force remove scripts
* Use line based text replacement to modify the JSON file
* Install a background service
* Stay resident after execution

## Safety model

The script uses PowerShell built in JSON parsing:

```text
ConvertFrom-Json
ConvertTo-Json
```

It does not patch the policy file by line number, regex replacement, or blind string replacement.

Before modifying the policy file, it creates a backup under:

```text
C:\ProgramData\EdgeUninstallDmaPatch
```

A restore option is provided.

## Requirements

* Windows 10 or Windows 11
* Administrator PowerShell
* PowerShell 5.1 or later

## Usage

Run with the detected system region:

```powershell
powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1
```

Run with one explicit region:

```powershell
powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --region CN
```

Run with multiple regions, comma separated:

```powershell
powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --region CN,JP,US
```

Run with multiple regions, space separated:

```powershell
powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --region CN JP US
```

Restore the original policy file:

```powershell
powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --restore
```

## Optional flags

Set the Edge uninstall registry flag to allow removal:

```powershell
powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --set-no-remove
```

Block Microsoft Edge Stable reinstall through EdgeUpdate policy:

```powershell
powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --block-edge-stable
```

You can combine options:

```powershell
powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --region CN,JP,US --set-no-remove --block-edge-stable
```

## Recommended flow

1. Set your preferred browser as the default browser.
2. Run the script as Administrator.
3. Reboot Windows.
4. Open Settings.
5. Go to Apps -> Installed apps.
6. Find Microsoft Edge.
7. Use the official Uninstall option.
8. Do not remove EdgeWebView, EdgeUpdate, or EdgeCore folders.

## WebView2 warning

Do not remove these folders if you want WebView2 applications to keep working:

```text
C:\Program Files (x86)\Microsoft\EdgeWebView
C:\Program Files (x86)\Microsoft\EdgeUpdate
C:\Program Files (x86)\Microsoft\EdgeCore
```

Many Windows and third party applications use Microsoft Edge WebView2 Runtime to display web content. Removing WebView2 or disabling EdgeUpdate may break those applications or prevent security updates for the runtime.

## Restore

To restore the original policy file from backup:

```powershell
powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --restore
```

After restoring, reboot Windows.

## Integrity

Release artifacts are published with SHA256 checksums.

To verify a downloaded script, run:

```powershell
Get-FileHash -Algorithm SHA256 .\Enable-Edge-Uninstall-DMA.ps1
```
Compare the output with the matching entry in `checksums.txt` from the same GitHub Release.

A matching SHA256 hash means the downloaded file is byte-for-byte identical to the file used to generate the checksum. It does not prove that the script is safe, bug-free, or approved by Microsoft.

## Notes

This project does not claim to permanently remove every trace of Microsoft Edge from Windows.

Feature updates may restore Microsoft Edge or replace the regional policy file. If that happens, run the script again or restore from backup as needed.

The safest goal of this project is:

```text
Enable the official Edge uninstall entry.
Use the official Windows uninstall path.
Keep WebView2 Runtime intact.
Avoid resident tools and force removal scripts.
```

## Disclaimer

This project is not affiliated with Microsoft.

Use at your own risk. System files and registry settings can change between Windows versions. Always keep backups before modifying system components.

## License

MIT
