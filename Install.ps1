# Копирует виджет в папку пользователя, создаёт ярлык на рабочем столе и запускает.
$target = Join-Path $env:USERPROFILE 'DesktopWidget'
New-Item -ItemType Directory -Force $target | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Widget.ps1') -Destination $target -Force
$run = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File `"$target\Widget.ps1`""
$link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Часы и погода.lnk'))
$link.TargetPath = "$env:SystemRoot\System32\conhost.exe"
$link.Arguments = $run
$link.Save()
Start-Process "$env:SystemRoot\System32\conhost.exe" -ArgumentList $run
Write-Host "Установлено в $target"
