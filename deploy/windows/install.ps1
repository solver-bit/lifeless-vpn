#Requires -Version 5.1
<#
.SYNOPSIS
    Установка Lifeless VPN для Windows 10/11 x64.

.DESCRIPTION
    Копирует приложение, клиент lifeless.exe, sing-box.exe и конфигурацию
    в %ProgramFiles%\Lifeless, создаёт ярлык в меню «Пуск» и задачу
    планировщика «Lifeless VPN» (запуск в трей при входе в систему с правами
    администратора). Запускать из PowerShell, открытой от имени администратора.

.PARAMETER InstallDir
    Каталог установки. По умолчанию %ProgramFiles%\Lifeless.

.PARAMETER OverwriteProfiles
    Перезаписать существующие config\client-quic.conf и config\client.conf
    профилями из пакета (старые файлы будут сохранены с суффиксом .bak).

.PARAMETER NoAutoStart
    Не создавать задачу автозапуска при входе в Windows.

.PARAMETER NoLaunch
    Не запускать приложение после установки.
#>
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:ProgramFiles 'Lifeless'),
    [switch]$OverwriteProfiles,
    [switch]$NoAutoStart,
    [switch]$NoLaunch
)

$ErrorActionPreference = 'Stop'

function Assert-Administrator {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Нужны права администратора: откройте PowerShell от имени администратора и повторите запуск.'
    }
}

function Stop-LifelessProcesses {
    param([string]$Dir)
    $prefix = [IO.Path]::GetFullPath($Dir).TrimEnd('\') + '\'
    foreach ($name in @('Lifeless', 'sing-box', 'lifeless')) {
        Get-Process -Name $name -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                $path = $_.Path
                if ($path -and $path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                    Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
                }
            } catch {
                # путь недоступен — процесс не наш или уже завершился
            }
        }
    }
    Start-Sleep -Milliseconds 400
}

Assert-Administrator

$src = Split-Path -Parent $MyInvocation.MyCommand.Path
$required = @(
    'Lifeless.exe',
    'lifeless.exe',
    'sing-box.exe',
    'config\sing-box.json',
    'config\client-quic.conf',
    'config\client.conf'
)
foreach ($rel in $required) {
    $p = Join-Path $src $rel
    if (-not (Test-Path -LiteralPath $p)) {
        throw "В пакете не найден обязательный файл: $rel"
    }
}

Write-Host "Установка Lifeless VPN в $InstallDir ..."
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
$configDir = Join-Path $InstallDir 'config'
New-Item -ItemType Directory -Force -Path $configDir | Out-Null

# Останавливаем прошлую версию, иначе exe/dll могут быть заняты.
Stop-LifelessProcesses -Dir $InstallDir

# Основные файлы (обновляются всегда).
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
foreach ($file in @('Lifeless.exe', 'lifeless.exe', 'sing-box.exe', 'libcronet.dll', 'LICENSE')) {
    $from = Join-Path $src $file
    if (Test-Path -LiteralPath $from) {
        $to = Join-Path $InstallDir $file
        if ($file -eq 'Lifeless.exe' -and (Test-Path -LiteralPath $to)) {
            Copy-Item -LiteralPath $to -Destination "$to.bak.$stamp" -Force -ErrorAction SilentlyContinue
        }
        Copy-Item -LiteralPath $from -Destination $to -Force
    }
}

# Конфиг sing-box обновляем всегда, профиль пользователя — только если его нет
# или явно передан -OverwriteProfiles.
Copy-Item -LiteralPath (Join-Path $src 'config\sing-box.json') `
    -Destination (Join-Path $configDir 'sing-box.json') -Force

foreach ($profile in @('client-quic.conf', 'client.conf')) {
    $from = Join-Path $src "config\$profile"
    $to = Join-Path $configDir $profile
    if ((-not (Test-Path -LiteralPath $to)) -or $OverwriteProfiles) {
        if (Test-Path -LiteralPath $to) {
            Copy-Item -LiteralPath $to -Destination "$to.bak.$stamp" -Force
        }
        Copy-Item -LiteralPath $from -Destination $to -Force
        Write-Host "  профиль $profile установлен"
    } else {
        Write-Host "  профиль $profile уже есть — оставлен без изменений (для замены: -OverwriteProfiles)"
    }
}

# Ярлык в общем меню «Пуск».
$exe = Join-Path $InstallDir 'Lifeless.exe'
$startMenu = [Environment]::GetFolderPath('CommonPrograms')
$shortcutPath = Join-Path $startMenu 'Lifeless VPN.lnk'
try {
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = $exe
    $shortcut.WorkingDirectory = $InstallDir
    $shortcut.IconLocation = "$exe,0"
    $shortcut.Description = 'Lifeless VPN'
    $shortcut.Save()
    Write-Host '  ярлык в меню «Пуск» создан'
} catch {
    Write-Warning "Не удалось создать ярлык: $($_.Exception.Message)"
}

# Задача планировщика: запуск в трей при входе в систему с правами администратора.
# Имя задачи должно совпадать с тем, что использует приложение («Lifeless VPN»).
if (-not $NoAutoStart) {
    try {
        $who = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $action = New-ScheduledTaskAction -Execute $exe -Argument '--minimized' -WorkingDirectory $InstallDir
        $trigger = New-ScheduledTaskTrigger -AtLogOn -User $who
        $principal = New-ScheduledTaskPrincipal -UserId $who -LogonType Interactive -RunLevel Highest
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
            -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) `
            -MultipleInstances IgnoreNew
        Register-ScheduledTask -TaskName 'Lifeless VPN' -Action $action -Trigger $trigger `
            -Principal $principal -Settings $settings -Force | Out-Null
        Write-Host '  автозапуск при входе включён (задача «Lifeless VPN»)'
    } catch {
        Write-Warning "Не удалось создать задачу автозапуска: $($_.Exception.Message)"
    }
} else {
    Unregister-ScheduledTask -TaskName 'Lifeless VPN' -Confirm:$false -ErrorAction SilentlyContinue
    Write-Host '  автозапуск не настраивался (-NoAutoStart)'
}

Write-Host ''
Write-Host 'Готово. Запуск: меню «Пуск» → Lifeless VPN.'
Write-Host "Профили: $configDir"
Write-Host 'Журналы: %LOCALAPPDATA%\Lifeless\logs'

if (-not $NoLaunch) {
    Write-Host 'Запускаю Lifeless VPN ...'
    Start-Process -FilePath $exe -WorkingDirectory $InstallDir
}
