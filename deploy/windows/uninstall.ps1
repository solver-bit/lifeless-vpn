#Requires -Version 5.1
<#
.SYNOPSIS
    Удаление Lifeless VPN для Windows 10/11 x64.

.DESCRIPTION
    Останавливает процессы, удаляет задачу планировщика «Lifeless VPN»,
    ярлык из меню «Пуск» и каталог установки. Настройки и журналы в
    %LOCALAPPDATA%\Lifeless по умолчанию сохраняются (удалить их можно
    ключом -PurgeSettings).

.PARAMETER InstallDir
    Каталог установки. По умолчанию %ProgramFiles%\Lifeless.

.PARAMETER PurgeSettings
    Удалить также %LOCALAPPDATA%\Lifeless (settings.json и logs).
#>
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:ProgramFiles 'Lifeless'),
    [switch]$PurgeSettings
)

$ErrorActionPreference = 'Stop'

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($id)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Нужны права администратора: откройте PowerShell от имени администратора и повторите запуск.'
}

Write-Host 'Удаление Lifeless VPN ...'

# 1. Задача автозапуска.
try {
    Unregister-ScheduledTask -TaskName 'Lifeless VPN' -Confirm:$false -ErrorAction Stop
    Write-Host '  задача «Lifeless VPN» удалена'
} catch {
    Write-Host '  задача «Lifeless VPN» не найдена'
}

# 2. Процессы из каталога установки.
$prefix = [IO.Path]::GetFullPath($InstallDir).TrimEnd('\') + '\'
foreach ($name in @('Lifeless', 'sing-box', 'lifeless')) {
    Get-Process -Name $name -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            $path = $_.Path
            if ($path -and $path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                Write-Host "  останавливаю $name (pid $($_.Id))"
                Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
            }
        } catch { }
    }
}
Start-Sleep -Milliseconds 500

# 3. Ярлык.
$shortcutPath = Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'Lifeless VPN.lnk'
if (Test-Path -LiteralPath $shortcutPath) {
    Remove-Item -LiteralPath $shortcutPath -Force
    Write-Host '  ярлык удалён'
}

# 4. Каталог установки.
if (Test-Path -LiteralPath $InstallDir) {
    for ($i = 0; $i -lt 5; $i++) {
        try {
            Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction Stop
            Write-Host "  каталог $InstallDir удалён"
            break
        } catch {
            if ($i -eq 4) {
                Write-Warning "Не удалось полностью удалить $InstallDir: $($_.Exception.Message)"
                Write-Warning 'Возможно, файл занят: перезагрузите Windows и удалите каталог вручную.'
            } else {
                Start-Sleep -Milliseconds 600
            }
        }
    }
}

# 5. Настройки и журналы (по желанию).
if ($PurgeSettings) {
    $data = Join-Path $env:LOCALAPPDATA 'Lifeless'
    if (Test-Path -LiteralPath $data) {
        Remove-Item -LiteralPath $data -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "  настройки и журналы удалены ($data)"
    }
} else {
    Write-Host 'Настройки и журналы сохранены в %LOCALAPPDATA%\Lifeless'
}

Write-Host 'Готово.'
