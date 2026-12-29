#!powershell

# Copyright: (c) 2017, Liran Nisanov <lirannis@gmail.com>
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

#AnsibleRequires -CSharpUtil Ansible.Basic

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$spec = @{
    options = @{
        automatic = @{ type = 'bool' }
        drive = @{ type = 'str' }
        initial_size = @{ type = 'int' }
        maximum_size = @{ type = 'int' }
        override = @{ type = 'bool'; default = $true }
        remove_all = @{ type = 'bool'; default = $false }
        state = @{ type = 'str'; choices = 'absent', 'present', 'query'; default = 'query' }
        system_managed = @{ type = 'bool'; default = $false }
        test_path = @{ type = 'bool'; default = $true }
    }
    required_if = @(
        , @('state', 'present', @('drive'))
        , @('state', 'absent', @('drive'))
    )
    supports_check_mode = $true
}

$module = [Ansible.Basic.AnsibleModule]::Create($args, $spec)
$automatic = $module.Params.automatic
$drive = $module.Params.drive
$initial_size = $module.Params.initial_size
$maximum_size = $module.Params.maximum_size
$override = $module.Params.override
$remove_all = $module.Params.remove_all
$state = $module.Params.state
$system_managed = $module.Params.system_managed
$test_path = $module.Params.test_path

if ($null -ne $drive -and $drive -notmatch '^[A-Za-z]$') {
    $module.FailJson("drive must be a single drive letter, for example 'C', got '$drive'")
}

if ($state -eq 'present') {
    if ($system_managed) {
        if ($null -ne $initial_size -or $null -ne $maximum_size) {
            $module.FailJson('initial_size and maximum_size cannot be used with system_managed=true')
        }
        $initial_size = 0
        $maximum_size = 0
    }
    else {
        if ($null -eq $initial_size -or $null -eq $maximum_size) {
            $module.FailJson('initial_size and maximum_size are required with state=present unless system_managed=true')
        }
        if ($initial_size -le 0 -or $maximum_size -le 0) {
            $module.FailJson('initial_size and maximum_size must be greater than zero')
        }
        if ($maximum_size -lt $initial_size) {
            $module.FailJson('maximum_size must be greater than or equal to initial_size')
        }
    }
}
else {
    if ($null -ne $initial_size -or $null -ne $maximum_size -or $system_managed) {
        $module.FailJson('initial_size, maximum_size, and system_managed can only be used with state=present')
    }
}

if ($automatic -eq $true -and $state -ne 'query') {
    $module.FailJson('automatic=true cannot be used with state=present or state=absent')
}

$full_path = if ($null -ne $drive) {
    "$($drive.ToUpper()):\pagefile.sys"
}
else {
    $null
}

Function Get-PagefileSetting {
    [CmdletBinding()]
    param(
        [string]$Name
    )

    try {
        $pagefiles = Get-CimInstance -ClassName Win32_PageFileSetting
        if ($Name) {
            $pagefiles = $pagefiles | Where-Object { $_.Name -eq $Name }
        }
        return @($pagefiles | Sort-Object -Property Name)
    }
    catch {
        $module.FailJson("Failed to query the pagefile settings: $($_.Exception.Message)", $_)
    }
}

Function Get-AutomaticManagedPagefile {
    [CmdletBinding()]
    param()

    try {
        $computer_system = Get-CimInstance -ClassName Win32_ComputerSystem
        return [bool]$computer_system.AutomaticManagedPagefile
    }
    catch {
        $module.FailJson("Failed to query automatic managed pagefile state: $($_.Exception.Message)", $_)
    }
}

Function Set-AutomaticManagedPagefile {
    [CmdletBinding()]
    param(
        [bool]$Enabled
    )

    try {
        $computer_system = Get-CimInstance -ClassName Win32_ComputerSystem
        Set-CimInstance -InputObject $computer_system -Property @{ AutomaticManagedPagefile = $Enabled } |
            Out-Null
    }
    catch {
        $module.FailJson("Failed to set AutomaticManagedPagefile to ${Enabled}: $($_.Exception.Message)", $_)
    }
}

Function Remove-PagefileSetting {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, ValueFromPipeline = $true)]
        $Pagefile
    )

    process {
        try {
            Remove-CimInstance -InputObject $_
        }
        catch {
            $module.FailJson("Failed to remove the pagefile setting '$($Pagefile.Name)': $($_.Exception.Message)", $_)
        }
    }
}

Function ConvertTo-PagefileResult {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, ValueFromPipeline = $true)]
        $Pagefile
    )

    process {
        @{
            name = [string]$Pagefile.Name
            initial_size = [int]$Pagefile.InitialSize
            maximum_size = [int]$Pagefile.MaximumSize
            caption = [string]$Pagefile.Caption
            description = [string]$Pagefile.Description
        }
    }
}

Function New-PagefileSetting {
    [CmdletBinding()]
    param(
        [string]$Name,
        [int]$InitialSize,
        [int]$MaximumSize
    )

    try {
        $pagefile = New-CimInstance -ClassName Win32_PageFileSetting -Property @{
            Name = $Name
        }
    }
    catch {
        $module.FailJson(
            "Failed to create the pagefile setting '$Name': $($_.Exception.Message). " +
            'Creating a pagefile requires SeCreatePagefilePrivilege.',
            $_
        )
    }

    try {
        Set-CimInstance -InputObject $pagefile -Property @{
            InitialSize = [uint32]$InitialSize
            MaximumSize = [uint32]$MaximumSize
        } | Out-Null
    }
    catch {
        $original_error = $_.Exception.Message
        try {
            Remove-CimInstance -InputObject $pagefile
        }
        catch {
            $module.FailJson(
                "Failed to set the pagefile setting '$Name' ($original_error), and failed to remove the partially created setting: $($_.Exception.Message)",
                $_
            )
        }

        $module.FailJson("Failed to set the pagefile setting '$Name': $original_error", $_)
    }
}

Function Set-PagefileSetting {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $Pagefile,
        [int]$InitialSize,
        [int]$MaximumSize
    )

    try {
        Set-CimInstance -InputObject $Pagefile -Property @{
            InitialSize = [uint32]$InitialSize
            MaximumSize = [uint32]$MaximumSize
        } | Out-Null
    }
    catch {
        $module.FailJson(
            "Failed to set the pagefile setting '$($Pagefile.Name)': $($_.Exception.Message)",
            $_
        )
    }
}

$current_automatic = Get-AutomaticManagedPagefile
$pagefile_differs_without_override = $false
$desired_automatic = if ($null -ne $automatic) {
    [bool]$automatic
}
elseif ($state -eq 'present') {
    # An explicit pagefile cannot be reliably managed while Windows is automatically managing pagefiles.
    $false
}
else {
    $current_automatic
}

if ($desired_automatic -ne $current_automatic) {
    if (-not $module.CheckMode) {
        Set-AutomaticManagedPagefile -Enabled $desired_automatic
    }
    $module.Result.changed = $true
}

$current_pagefiles = Get-PagefileSetting
$effective_pagefiles = @($current_pagefiles)

if ($remove_all) {
    if ($effective_pagefiles.Count -gt 0) {
        if (-not $module.CheckMode) {
            $effective_pagefiles | Remove-PagefileSetting
        }
        $module.Result.changed = $true
    }
    $effective_pagefiles = @()
}

if ($state -eq 'absent') {
    $matching_pagefiles = @($effective_pagefiles | Where-Object { $_.Name -eq $full_path })
    if ($matching_pagefiles.Count -gt 0) {
        if (-not $module.CheckMode) {
            $matching_pagefiles | Remove-PagefileSetting
        }
        $module.Result.changed = $true
        $effective_pagefiles = @($effective_pagefiles | Where-Object { $_.Name -ne $full_path })
    }
}
elseif ($state -eq 'present') {
    if ($test_path -and -not (Test-Path -LiteralPath "$($drive):\")) {
        $module.FailJson("Unable to access the '$($drive):' drive")
    }

    $driveName = $drive.ToUpper()
    $desired_pagefile = @{
        Name = $full_path
        Caption = "$($driveName):\ 'pagefile.sys'"
        Description = "'pagefile.sys' @ $($driveName):\"
        InitialSize = [uint32]$initial_size
        MaximumSize = [uint32]$maximum_size
    }

    $existing_pagefiles = @($effective_pagefiles | Where-Object { $_.Name -eq $full_path })
    if ($existing_pagefiles.Count -gt 0) {
        $existing_pagefile = $existing_pagefiles[0]
        $initial_size_differs = $existing_pagefile.InitialSize -ne $desired_pagefile.InitialSize
        $maximum_size_differs = $existing_pagefile.MaximumSize -ne $desired_pagefile.MaximumSize
        $pagefile_differs = $initial_size_differs -or $maximum_size_differs

        if ($pagefile_differs) {
            if ($override) {
                if (-not $module.CheckMode) {
                    Set-PagefileSetting -Pagefile $existing_pagefile -InitialSize $initial_size -MaximumSize $maximum_size
                }
                $module.Result.changed = $true
                $effective_pagefiles = @(
                    $effective_pagefiles |
                        ForEach-Object {
                            if ($_.Name -eq $full_path) {
                                $desired_pagefile
                            }
                            else {
                                $_
                            }
                        }
                )
            }
            else {
                $pagefile_differs_without_override = $true
            }
        }
    }
    else {
        if (-not $module.CheckMode) {
            New-PagefileSetting -Name $full_path -InitialSize $initial_size -MaximumSize $maximum_size
        }
        $module.Result.changed = $true
        $effective_pagefiles = @($effective_pagefiles + $desired_pagefile | Sort-Object -Property Name)
    }
}

if ($module.CheckMode) {
    $result_pagefiles = $effective_pagefiles
    $result_automatic = $desired_automatic
}
else {
    $result_pagefiles = if ($state -eq 'query' -and $full_path) {
        Get-PagefileSetting -Name $full_path
    }
    else {
        Get-PagefileSetting
    }
    $result_automatic = Get-AutomaticManagedPagefile
}

if ($module.CheckMode -and $state -eq 'query' -and $full_path) {
    $result_pagefiles = @($result_pagefiles | Where-Object { $_.Name -eq $full_path })
}

$module.Result.automatic_managed_pagefiles = $result_automatic
$module.Result.pagefiles = @($result_pagefiles | ConvertTo-PagefileResult)
$module.Result.reboot_required = $module.Result.changed
$module.Result.msg = if ($module.Result.changed) {
    if ($module.CheckMode) {
        'Pagefile configuration would change'
    }
    else {
        'Pagefile configuration changed'
    }
}
elseif ($pagefile_differs_without_override) {
    'Pagefile configuration differs but override=false'
}
else {
    'Pagefile configuration is up to date'
}

$module.ExitJson()
