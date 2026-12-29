#!powershell

# Copyright: (c) 2015, Peter Mounce <public@neverrunwithscissors.com>
# Copyright: (c) 2026, Ansible Project
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

#AnsibleRequires -CSharpUtil Ansible.Basic
#AnsibleRequires -PowerShell ..module_utils.Process

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$spec = @{
    supports_check_mode = $true
}
$module = [Ansible.Basic.AnsibleModule]::Create($args, $spec)

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object -TypeName Security.Principal.WindowsPrincipal -ArgumentList $identity
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $module.FailJson("win_dotnet_ngen requires administrative privileges")
}

function Invoke-Ngen {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('x86', 'x64')]
        [String]
        $Architecture
    )

    $frameworkPath = if ($Architecture -eq 'x86') {
        'Framework'
    }
    else {
        'Framework64'
    }
    $prefix = if ($Architecture -eq 'x86') {
        'dotnet_ngen'
    }
    else {
        'dotnet_ngen64'
    }
    $ngenPath = Join-Path -Path $env:windir -ChildPath "Microsoft.NET\$frameworkPath\v4.0.30319\ngen.exe"
    if (-not (Test-Path -LiteralPath $ngenPath -PathType Leaf)) {
        return $false
    }

    $commands = @(
        @{
            Name = 'update'
            Arguments = @('update')
        }
        @{
            Name = 'eqi'
            Arguments = @('executeQueuedItems')
        }
    )

    foreach ($command in $commands) {
        $resultPrefix = "$($prefix)_$($command['Name'])"
        $arguments = $command['Arguments']
        $commandLine = "$ngenPath $($arguments -join ' ')"

        if ($module.CheckMode) {
            $module.Result."$($resultPrefix)_exit_code" = 0
            $module.Result."$($resultPrefix)_stdout" = "check mode: $commandLine"
            $module.Result."$($resultPrefix)_stderr" = ''
        }
        else {
            try {
                $processResult = Start-AnsibleWindowsProcess -FilePath $ngenPath -ArgumentList $arguments -WorkingDirectory $env:windir
                if ($null -eq $processResult) {
                    $helperError = if ($Error.Count -gt 0) {
                        $Error[0].Exception.Message
                    }
                    else {
                        "the process helper did not return a result"
                    }
                    throw $helperError
                }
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

    return $true
}

$ngenFound = $false
foreach ($architecture in @('x86', 'x64')) {
    if (Invoke-Ngen -Architecture $architecture) {
        $ngenFound = $true
    }
}

if (-not $ngenFound) {
    $module.FailJson("No supported .NET Framework 4 NGen executable was found under $env:windir")
}

$module.ExitJson()
