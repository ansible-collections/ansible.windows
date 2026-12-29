#!powershell

# Copyright: (c) 2019, Thomas Moore (@tmmruk) <hi@tmmr.uk>
# SPDX-License-Identifier: GPL-3.0-only
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

#AnsibleRequires -CSharpUtil Ansible.Basic

$ErrorActionPreference = "Stop"

$spec = @{
    options = @{
        state = @{ type = "str"; choices = @("enabled", "disabled", "default"); required = $true }
        adapter_names = @{ type = "list"; elements = "str" }
    }
    supports_check_mode = $true
}

$module = [Ansible.Basic.AnsibleModule]::Create($args, $spec)
$module.Result.reboot_required = $false

$state = $module.Params.state
$adapter_names = $module.Params.adapter_names

switch ($state) {
    "default" { $netbios_option = 0 }
    "enabled" { $netbios_option = 1 }
    "disabled" { $netbios_option = 2 }
}

$target_adapters = @()

function Add-TargetAdapter {
    param(
        [Parameter(Mandatory = $true)]
        $Configuration,

        [Parameter(Mandatory = $true)]
        [string]$DisplayName
    )

    if ($null -eq $Configuration.TcpipNetbiosOptions) {
        $module.FailJson("Adapter '$DisplayName' does not report a TcpipNetbiosOptions value.")
    }

    $current_option = [int]$Configuration.TcpipNetbiosOptions

    if ($state -eq "default" -and $current_option -ne $netbios_option -and $Configuration.DHCPEnabled -ne $true) {
        $module.FailJson("Cannot change adapter '$DisplayName' to state default because DHCP is not enabled. Use state enabled or disabled instead.")
    }

    $script:target_adapters += [pscustomobject]@{
        DisplayName = $DisplayName
        Configuration = $Configuration
        CurrentOption = $current_option
    }
}

if ($null -eq $adapter_names) {
    try {
        $configurations = @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter "IPEnabled=true")
    }
    catch {
        $module.FailJson("Failed to get the IP-enabled network adapter configurations: $($_.Exception.Message)", $_)
    }

    foreach ($configuration in $configurations) {
        $display_name = if ($configuration.MACAddress) {
            "adapter with MAC address $($configuration.MACAddress)"
        }
        else {
            "adapter configuration at index $($configuration.Index)"
        }

        Add-TargetAdapter -Configuration $configuration -DisplayName $display_name
    }
}
else {
    $adapter_names = @($adapter_names)

    if ($adapter_names.Count -eq 0) {
        $module.FailJson("adapter_names must contain at least one adapter name")
    }

    foreach ($adapter_name in $adapter_names) {
        if ([string]::IsNullOrWhiteSpace($adapter_name)) {
            $module.FailJson("adapter_names must not contain an empty adapter name")
        }
    }

    $unique_names = @($adapter_names | Sort-Object -Unique)
    if ($adapter_names.Count -ne $unique_names.Count) {
        $module.FailJson("adapter_names must not contain duplicate adapter names")
    }

    try {
        $network_adapters = @(Get-CimInstance -ClassName Win32_NetworkAdapter)
    }
    catch {
        $module.FailJson("Failed to get the network adapters: $($_.Exception.Message)", $_)
    }

    $missing_names = @(
        $adapter_names | Where-Object {
            $requested_name = $_
            -not ($network_adapters | Where-Object { $_.NetConnectionID -eq $requested_name })
        }
    )

    if ($missing_names.Count -gt 0) {
        $missing = $missing_names -join ", "
        $module.FailJson("Could not find the following adapter names: $missing. No configuration changes have been made.")
    }

    foreach ($adapter_name in $adapter_names) {
        $adapter_matches = @(
            $network_adapters | Where-Object { $_.NetConnectionID -eq $adapter_name }
        )

        if ($adapter_matches.Count -gt 1) {
            $module.FailJson("Expected one adapter named '$adapter_name' but found $($adapter_matches.Count). No configuration changes have been made.")
        }

        try {
            $configurations = @(
                Get-CimAssociatedInstance -InputObject $adapter_matches[0] -ResultClassName Win32_NetworkAdapterConfiguration |
                    Where-Object { $_.IPEnabled -eq $true }
            )
        }
        catch {
            $module.FailJson("Failed to get the IP-enabled configuration for adapter '$adapter_name': $($_.Exception.Message)", $_)
        }

        if ($configurations.Count -eq 0) {
            $module.FailJson("Adapter '$adapter_name' is not IP-enabled. No configuration changes have been made.")
        }

        if ($configurations.Count -ne 1) {
            $message = "Expected one IP-enabled network adapter configuration for adapter '$adapter_name' "
            $message += "but found $($configurations.Count). No configuration changes have been made."
            $module.FailJson($message)
        }

        Add-TargetAdapter -Configuration $configurations[0] -DisplayName $adapter_name
    }
}

foreach ($target_adapter in $target_adapters) {
    $configuration = $target_adapter.Configuration
    $display_name = $target_adapter.DisplayName
    $current_option = $target_adapter.CurrentOption

    if ($current_option -eq $netbios_option) {
        continue
    }

    if (-not $module.CheckMode) {
        try {
            $set_result = Invoke-CimMethod -InputObject $configuration -MethodName SetTcpipNetbios -Arguments @{ TcpipNetbiosOptions = $netbios_option }
        }
        catch {
            $module.FailJson("Failed to set NetBIOS options on adapter '$display_name': $($_.Exception.Message)", $_)
        }

        if ($null -eq $set_result -or $null -eq $set_result.ReturnValue) {
            $module.FailJson("Setting NetBIOS options on adapter '$display_name' returned no result.")
        }

        $return_value = [uint32]$set_result.ReturnValue

        switch ($return_value) {
            0 { }
            1 {
                $module.Result.reboot_required = $true
            }
            # Normally rejected during discovery; retained in case DHCP changes before mutation.
            100 {
                $message = "Windows returned code 100 (DHCP is not enabled) while setting NetBIOS options "
                $message += "on adapter '$display_name'. Use state enabled or disabled for adapters without DHCP."
                $module.FailJson($message)
            }
            default {
                $module.FailJson("Windows returned unexpected code $return_value while setting NetBIOS options on adapter '$display_name'.")
            }
        }
    }

    $module.Result.changed = $true
}

$module.ExitJson()
