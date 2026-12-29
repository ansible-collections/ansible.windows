#!powershell

# Copyright: (c) 2020, ライトウェルの人 <jiro.higuchi@shi-g.com>
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

#AnsibleRequires -CSharpUtil Ansible.Basic

$ErrorActionPreference = 'Stop'
$ConfirmPreference = 'None'

$spec = @{
    options = @{
        interface = @{ type = 'list'; elements = 'str'; required = $true }
        state = @{ type = 'str'; choices = 'enabled', 'disabled'; default = 'enabled' }
        component_id = @{ type = 'list'; elements = 'str'; required = $true }
    }
    supports_check_mode = $true
}
$module = [Ansible.Basic.AnsibleModule]::Create($args, $spec)

function Get-UniqueStringList {
    param (
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]
        $Values,

        [Parameter(Mandatory = $true)]
        [string]
        $OptionName
    )

    $uniqueValues = [System.Collections.Generic.List[string]]::new()
    $seenValues = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($value in $Values) {
        if ([string]::IsNullOrWhiteSpace($value)) {
            $module.FailJson("The '$OptionName' option must not contain an empty or whitespace-only value")
        }

        $value = [string]$value
        if ($seenValues.Add($value)) {
            $uniqueValues.Add($value)
        }
    }

    return $uniqueValues
}

function Get-BindingIndex {
    param (
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]
        $Bindings
    )

    $bindingIndex = @{}
    foreach ($binding in $Bindings) {
        $adapterName = [string]$binding.Name
        $componentId = [string]$binding.ComponentID

        if (-not $bindingIndex.ContainsKey($adapterName)) {
            $bindingIndex[$adapterName] = @{}
        }

        $bindingIndex[$adapterName][$componentId] = $binding
    }

    return $bindingIndex
}

$interfaceValues = @($module.Params.interface)
$componentIdValues = @($module.Params.component_id)
$state = $module.Params.state
$desiredState = $state -eq 'enabled'

if ($interfaceValues.Count -eq 0) {
    $module.FailJson("The 'interface' option must contain at least one network adapter name")
}

if ($componentIdValues.Count -eq 0) {
    $module.FailJson("The 'component_id' option must contain at least one component ID")
}

$interfaceNames = @(Get-UniqueStringList -Values $interfaceValues -OptionName 'interface')
$componentIds = @(Get-UniqueStringList -Values $componentIdValues -OptionName 'component_id')

try {
    $adapters = @(Get-NetAdapter -ErrorAction Stop)
}
catch {
    $module.FailJson("Failed to enumerate network adapters: $($_.Exception.Message)", $_)
}

if ($interfaceNames -contains '*') {
    if ($interfaceNames.Count -ne 1) {
        $module.FailJson("The '*' interface value must be the only entry in 'interface'")
    }

    if ($adapters.Count -eq 0) {
        $module.FailJson("No network adapters were found for the '*' interface value")
    }

    $interfaceNames = @(
        foreach ($adapter in $adapters) {
            [string]$adapter.Name
        }
    )
}
else {
    foreach ($interfaceName in $interfaceNames) {
        $matchingAdapters = @(
            $adapters | Where-Object { [string]$_.Name -eq $interfaceName }
        )

        if ($matchingAdapters.Count -eq 0) {
            $module.FailJson("Invalid network adapter name: $interfaceName")
        }

        if ($matchingAdapters.Count -gt 1) {
            $message = "The network adapter name '$interfaceName' matched $($matchingAdapters.Count) adapters. " +
            'Network adapter names must identify exactly one adapter.'
            $module.FailJson($message)
        }
    }
}

try {
    $bindings = @(Get-NetAdapterBinding -ErrorAction Stop)
}
catch {
    $module.FailJson("Failed to enumerate network adapter bindings: $($_.Exception.Message)", $_)
}

$bindingsByAdapter = Get-BindingIndex -Bindings $bindings

foreach ($interfaceName in $interfaceNames) {
    if (-not $bindingsByAdapter.ContainsKey($interfaceName)) {
        $module.FailJson("No network adapter bindings were found for network adapter: $interfaceName")
    }

    $adapterBindings = $bindingsByAdapter[$interfaceName]
    foreach ($componentId in $componentIds) {
        if (-not $adapterBindings.ContainsKey($componentId)) {
            $module.FailJson("Invalid component ID '$componentId' for network adapter '$interfaceName'")
        }
    }
}

$resultBindings = @()

foreach ($interfaceName in $interfaceNames) {
    $adapterBindings = $bindingsByAdapter[$interfaceName]

    foreach ($componentId in $componentIds) {
        $binding = $adapterBindings[$componentId]
        $enabledBefore = [bool]$binding.Enabled
        $bindingChanged = $enabledBefore -ne $desiredState

        if ($bindingChanged) {
            $module.Result.changed = $true
        }

        $resultBinding = [ordered]@{
            interface = $interfaceName
            component_id = $componentId
            state = $state
            changed = $bindingChanged
            enabled_before = $enabledBefore
            enabled_after = $enabledBefore
        }
        $resultBindings += $resultBinding

        # Keep the partial result available in case a later binding operation fails.
        $module.Result.bindings = $resultBindings

        if ($bindingChanged) {
            try {
                if ($desiredState) {
                    Enable-NetAdapterBinding -InputObject $binding -WhatIf:$module.CheckMode -Confirm:$false -ErrorAction Stop
                }
                else {
                    Disable-NetAdapterBinding -InputObject $binding -WhatIf:$module.CheckMode -Confirm:$false -ErrorAction Stop
                }
            }
            catch {
                $action = if ($desiredState) { 'enable' } else { 'disable' }
                $module.FailJson(
                    "Failed to $action component ID '$componentId' on network adapter '$interfaceName': $($_.Exception.Message)",
                    $_
                )
            }
        }
    }
}

try {
    $bindingsAfter = @(Get-NetAdapterBinding -ErrorAction Stop)
}
catch {
    $module.FailJson("Failed to verify network adapter bindings: $($_.Exception.Message)", $_)
}

$bindingsAfterByAdapter = Get-BindingIndex -Bindings $bindingsAfter

foreach ($resultBinding in $resultBindings) {
    $interfaceName = [string]$resultBinding.interface
    $componentId = [string]$resultBinding.component_id

    if (-not $bindingsAfterByAdapter.ContainsKey($interfaceName)) {
        $module.FailJson("Failed to verify the binding for network adapter '$interfaceName' after the operation")
    }

    $adapterBindingsAfter = $bindingsAfterByAdapter[$interfaceName]
    if (-not $adapterBindingsAfter.ContainsKey($componentId)) {
        $module.FailJson(
            "Failed to verify component ID '$componentId' on network adapter '$interfaceName' after the operation"
        )
    }

    $bindingAfter = $adapterBindingsAfter[$componentId]
    $enabledAfter = [bool]$bindingAfter.Enabled
    $resultBinding.enabled_after = $enabledAfter

    if ($module.CheckMode) {
        if ($enabledAfter -ne [bool]$resultBinding.enabled_before) {
            $module.FailJson(
                "Check mode unexpectedly changed component ID '$componentId' on network adapter '$interfaceName'"
            )
        }
    }
    elseif ($enabledAfter -ne $desiredState) {
        $message = "Component ID '$componentId' on network adapter '$interfaceName' did not reach state '$state' " +
        'after the operation. Check the NetAdapter provider, permissions, and adapter state.'
        $module.FailJson($message)
    }
}

$module.Result.bindings = @($resultBindings)

$module.ExitJson()
