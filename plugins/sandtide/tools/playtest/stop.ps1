param([string]$x)
$want = "C:\Users\Jamin\Desktop\WUMFix\testenv\$x\WormsMayhem.exe"
Get-Process WormsMayhem -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $want } | ForEach-Object { Stop-Process -Id $_.Id -Force; "stopped $($_.Id)" }
