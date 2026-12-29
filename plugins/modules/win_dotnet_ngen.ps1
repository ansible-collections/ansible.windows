#!powershell

# Copyright: (c) 2026, Ansible Project
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

#AnsibleRequires -CSharpUtil Ansible.Basic
#AnsibleRequires -PowerShell ..module_utils.Process

$spec = @{
    supports_check_mode = $true
}
$module = [Ansible.Basic.AnsibleModule]::Create($args, $spec)

$module.Result.changed = $false

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object -TypeName Security.Principal.WindowsPrincipal -ArgumentList $identity
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $module.FailJson("win_dotnet_ngen requires administrative privileges")
}

function Invoke-Ngen {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [String]
        $Architecture
    )

    $prefix = if ($Architecture) {
        "dotnet_ngen$Architecture"
    }
    else {
        "dotnet_ngen"
    }

    $ngenPath = Join-Path -Path $env:windir -ChildPath "Microsoft.NET\Framework$Architecture\v4.0.30319\ngen.exe"
    if (-not (Test-Path -LiteralPath $ngenPath -PathType Leaf)) {
        return
    }

    $commands = @(
        @{
            Name = 'update'
            Arguments = @('update', '/force')
        }
        @{
            Name = 'eqi'
            Arguments = @('executeQueuedItems')
        }
    )

    foreach ($command in $commands) {
        $resultPrefix = "$($prefix)_$($command.Name)"
        $commandLine = "$ngenPath $($command.Arguments -join ' ')"

        if ($module.CheckMode) {
            $module.Result."$($resultPrefix)_exit_code" = 0
            $module.Result."$($resultPrefix)_stdout" = "check mode: $commandLine"
            $module.Result."$($resultPrefix)_stderr" = ''
        }
        else {
            try {
                $processResult = Start-AnsibleWindowsProcess -FilePath $ngenPath -ArgumentList $command.Arguments -WorkingDirectory $env:windir
            }
            catch {
                $module.Result."$($resultPrefix)_exit_code" = -1
                $module.Result."$($resultPrefix)_stdout" = ''
                $module.Result."$($resultPrefix)_stderr" = $_.Exception.Message
                $module.FailJson("failed to execute '$commandLine': $($_.Exception.Message)", $_)
            }

            $module.Result."$($resultPrefix)_exit_code" = $processResult.ExitCode
            $module.Result."$($resultPrefix)_stdout" = $processResult.Stdout
            $module.Result."$($resultPrefix)_stderr" = $processResult.Stderr

            if ($processResult.ExitCode -ne 0) {
                $module.FailJson("NGen command '$commandLine' returned exit code $($processResult.ExitCode)")
            }
        }

        $module.Result.changed = $true
    }
}

Invoke-Ngen -Architecture ''
Invoke-Ngen -Architecture '64'

$module.ExitJson()
