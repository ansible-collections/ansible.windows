#!powershell

# Copyright: (c) 2026, Ansible Project
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

#AnsibleRequires -CSharpUtil Ansible.Basic
#AnsibleRequires -PowerShell ansible_collections.ansible.windows.plugins.module_utils.Process

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$spec = @{
    options = @{
        section = @{ type = 'str'; required = $true }
        key = @{ type = 'str'; required = $true }
    }
    supports_check_mode = $true
}
$module = [Ansible.Basic.AnsibleModule]::Create($args, $spec)

$section = $module.Params.section
$key = $module.Params.key

Function ConvertFrom-SecEditIni {
    param (
        [Parameter(Mandatory = $true)]
        [String]
        $Path
    )

    $ini = @{}
    $currentSection = $null
    foreach ($line in (Get-Content -LiteralPath $Path -Encoding Unicode)) {
        if ($line -match '^\[(?<section>[^\]]+)\]$') {
            $currentSection = $Matches.section
            if (-not $ini.ContainsKey($currentSection)) {
                $ini[$currentSection] = @{}
            }
        }
        elseif ($null -ne $currentSection -and $line -match '^(?<key>[^=]+?)\s*=\s*(?<value>.*)$') {
            $name = $Matches.key.Trim()
            $rawValue = $Matches.value.Trim()

            $integerValue = 0
            if ([Int32]::TryParse(
                    $rawValue,
                    [System.Globalization.NumberStyles]::Integer,
                    [System.Globalization.CultureInfo]::InvariantCulture,
                    [ref]$integerValue)) {
                $parsedValue = $integerValue
            }
            elseif ($rawValue.Length -ge 2 -and $rawValue.StartsWith('"') -and $rawValue.EndsWith('"')) {
                $parsedValue = $rawValue.Substring(1, $rawValue.Length - 2)
            }
            else {
                $parsedValue = $rawValue
            }

            $ini[$currentSection][$name] = $parsedValue
        }
    }

    $ini
}

$seceditPath = [IO.Path]::GetTempFileName()
try {
    # SecEdit uses the encoding of an existing configuration file. Seed the
    # file with a UTF-16-LE BOM so the helper reads it back consistently.
    Set-Content -LiteralPath $seceditPath -Value '' -Encoding Unicode
    $export = Start-AnsibleWindowsProcess -FilePath 'secedit.exe' -ArgumentList @(
        '/export', '/cfg', $seceditPath, '/quiet'
    )

    if ($export.ExitCode -ne 0) {
        $module.Result.rc = $export.ExitCode
        $module.Result.stdout = $export.Stdout
        $module.Result.stderr = $export.Stderr
        $module.FailJson("Failed to export the SecEdit configuration to $seceditPath")
    }

    $ini = ConvertFrom-SecEditIni -Path $seceditPath
    $module.Result.exists = $ini.ContainsKey($section) -and $ini[$section].ContainsKey($key)
    $module.Result.value = $null
    if ($module.Result.exists) {
        $module.Result.value = $ini[$section][$key]
    }

    $module.ExitJson()
}
finally {
    Remove-Item -LiteralPath $seceditPath -Force -ErrorAction SilentlyContinue
}
