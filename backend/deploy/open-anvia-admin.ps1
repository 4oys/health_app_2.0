$ErrorActionPreference = 'Stop'
$adminUrl = 'http://127.0.0.1:18765/'

function Test-AnviaAdmin {
    try {
        $page = Invoke-WebRequest -Uri $adminUrl -UseBasicParsing -TimeoutSec 2
        return $page.Content -match '<title>[^<]+ ANVIA</title>'
    } catch {
        return $false
    }
}

try {
    if (-not (Test-AnviaAdmin)) {
        $configPath = Join-Path $PSScriptRoot 'anvia-admin.local.psd1'
        if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
            throw 'Укажите SSH-адрес в файле anvia-admin.local.psd1.'
        }
        $sshTarget = (Import-PowerShellDataFile -LiteralPath $configPath).SshTarget
        if ($sshTarget -notmatch '^[a-zA-Z0-9_][a-zA-Z0-9_.-]*@[a-zA-Z0-9][a-zA-Z0-9.-]*$') {
            throw 'Укажите SSH-адрес в формате пользователь@сервер.'
        }
        $keyPath = Join-Path $env:USERPROFILE '.ssh/anvia_servhost'
        if (-not (Test-Path -LiteralPath $keyPath -PathType Leaf)) {
            throw 'SSH-ключ ANVIA отсутствует в папке .ssh.'
        }

        $sshArguments = @(
            '-N', '-o', 'BatchMode=yes', '-o', 'ExitOnForwardFailure=yes',
            '-o', 'StrictHostKeyChecking=yes', '-o', 'ConnectTimeout=8',
            '-o', 'ServerAliveInterval=30', '-o', 'ServerAliveCountMax=2',
            '-i', ('"{0}"' -f $keyPath),
            '-L', '127.0.0.1:18765:127.0.0.1:18765', $sshTarget
        )
        $tunnel = Start-Process -FilePath 'ssh.exe' -ArgumentList $sshArguments -WindowStyle Hidden -PassThru
        $deadline = (Get-Date).AddSeconds(12)
        do {
            $ready = Test-AnviaAdmin
            if ($ready -or $tunnel.HasExited) { break }
            Start-Sleep -Milliseconds 250
        } while ((Get-Date) -lt $deadline)

        if (-not $ready) {
            if (-not $tunnel.HasExited) { Stop-Process -Id $tunnel.Id -ErrorAction SilentlyContinue }
            throw 'Не удалось открыть панель. Проверьте подключение к интернету и статус VPS.'
        }
    }

    Start-Process $adminUrl
} catch {
    Add-Type -AssemblyName System.Windows.Forms
    [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Админка ANVIA')
    exit 1
}
