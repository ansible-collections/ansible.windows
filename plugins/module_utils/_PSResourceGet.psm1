# Copyright: (c) 2026, Ansible Project
# GNU General Public License v3.0+ (see COPYING or https://www.gnu.org/licenses/gpl-3.0.txt)

# This module_util is for internal use only. It is not intended to be used by
# collections outside of ansible.windows.

function Import-AnsibleWindowsPSResourceGet {
    <#
    .SYNOPSIS
    Imports the Microsoft.PowerShell.PSResourceGet module or throws if it is not available.
    #>
    [CmdletBinding()]
    param()

    $importParams = @{
        Name = 'Microsoft.PowerShell.PSResourceGet'
        MinimumVersion = '1.0.0'
        Global = $true
        PassThru = $true
        ErrorAction = 'SilentlyContinue'
        ErrorVariable = 'importError'
    }
    $psResourceGet = Import-Module @importParams
    if (-not $psResourceGet) {
        $message = 'The Microsoft.PowerShell.PSResourceGet module version 1.0.0 or newer is required but could not be imported.'
        if ($importError) {
            $message = "$message $($importError[0].Exception.Message)"
        }
        throw $message
    }
}

function Assert-AnsibleWindowsPSResourceVersion {
    <#
    .SYNOPSIS
    Asserts that a version or NuGet version range is accepted by PSResourceGet.

    .DESCRIPTION
    Rejects wildcard characters and validates the version or range against
    Get-InstalledPSResource so what is allowed never differs from PSResourceGet.

    .PARAMETER Version
    The version string or NuGet version range to validate.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]
        $Version
    )

    if ($Version -match '[*?]') {
        throw "version '$Version' cannot contain wildcard characters. Use an exact version like 1.2.3 " +
        'or a range like [1.0,2.0), with square brackets to include a bound and parentheses to exclude it.'
    }

    try {
        # The name can't match anything, only the -Version argument is checked.
        $null = Get-InstalledPSResource -Name '__ansible_version_check__' -Version $Version -ErrorAction SilentlyContinue
    }
    catch {
        throw "version '$Version' is not a valid version or NuGet version range. Use an exact version like 1.2.3 " +
        "or a range like [1.0,2.0), with square brackets to include a bound and parentheses to exclude it. " +
        "Error: $($_.Exception.Message)"
    }
}

function ConvertTo-AnsibleWindowsPSResourceDate {
    <#
    .SYNOPSIS
    Converts a DateTime to an ISO 8601 UTC string, or $null if it is not set.

    .PARAMETER Date
    The DateTime value to convert.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        $Date
    )

    if ($null -eq $Date -or ([DateTime]$Date).Year -le 1) {
        return $null
    }
    ([DateTime]$Date).ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
}

function ConvertTo-AnsibleWindowsPSResourceString {
    <#
    .SYNOPSIS
    Converts a value to a string, or $null if it is null or empty.

    .PARAMETER Value
    The value to convert to a string.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        $Value
    )

    if ($null -eq $Value) { return $null }
    $str = $Value.ToString()
    if ([string]::IsNullOrEmpty($str)) { return $null }
    $str
}

function Get-AnsibleWindowsPSResourceVersionString {
    <#
    .SYNOPSIS
    Gets the full version of a resource including any prerelease label.

    .PARAMETER Resource
    The PSResourceInfo object to extract the version string from.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $Resource
    )

    $version = $Resource.Version.ToString()
    if ($Resource.Prerelease) {
        $version = "$version-$($Resource.Prerelease)"
    }
    $version
}

function ConvertTo-AnsibleWindowsPSResourceRepositoryInfo {
    <#
    .SYNOPSIS
    Converts a PSRepositoryInfo object to a hashtable to return from a module.

    .PARAMETER Repository
    The PSRepositoryInfo object to convert.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory = $true)]
        $Repository
    )

    $credentialInfo = $null
    if ($Repository.CredentialInfo) {
        $credentialInfo = @{
            vault_name = $Repository.CredentialInfo.VaultName
            secret_name = $Repository.CredentialInfo.SecretName
        }
    }

    @{
        name = $Repository.Name
        uri = if ($Repository.Uri) { $Repository.Uri.OriginalString } else { $null }
        trusted = [bool]$Repository.Trusted
        priority = [int]$Repository.Priority
        api_version = $Repository.ApiVersion.ToString().ToLowerInvariant()
        credential_info = $credentialInfo
    }
}

function ConvertTo-AnsibleWindowsPSResourceInfo {
    <#
    .SYNOPSIS
    Converts an installed PSResourceInfo object to a hashtable to return from a module.

    .PARAMETER Resource
    The PSResourceInfo object to convert.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory = $true)]
        $Resource
    )

    $dependencies = @(
        foreach ($dep in $Resource.Dependencies) {
            @{
                name = $dep.Name
                version_range = ConvertTo-AnsibleWindowsPSResourceString -Value $dep.VersionRange
            }
        }
    )

    @{
        name = $Resource.Name
        type = $Resource.Type.ToString()
        version = $Resource.Version.ToString()
        prerelease = ConvertTo-AnsibleWindowsPSResourceString -Value $Resource.Prerelease
        is_prerelease = [bool]$Resource.IsPrerelease
        full_version = Get-AnsibleWindowsPSResourceVersionString -Resource $Resource
        repository = ConvertTo-AnsibleWindowsPSResourceString -Value $Resource.Repository
        repository_source_location = ConvertTo-AnsibleWindowsPSResourceString -Value $Resource.RepositorySourceLocation
        installed_location = ConvertTo-AnsibleWindowsPSResourceString -Value $Resource.InstalledLocation
        installed_date = ConvertTo-AnsibleWindowsPSResourceDate -Date $Resource.InstalledDate
        published_date = ConvertTo-AnsibleWindowsPSResourceDate -Date $Resource.PublishedDate
        updated_date = ConvertTo-AnsibleWindowsPSResourceDate -Date $Resource.UpdatedDate
        author = ConvertTo-AnsibleWindowsPSResourceString -Value $Resource.Author
        company_name = ConvertTo-AnsibleWindowsPSResourceString -Value $Resource.CompanyName
        copyright = ConvertTo-AnsibleWindowsPSResourceString -Value $Resource.Copyright
        description = ConvertTo-AnsibleWindowsPSResourceString -Value $Resource.Description
        license_uri = ConvertTo-AnsibleWindowsPSResourceString -Value $Resource.LicenseUri
        project_uri = ConvertTo-AnsibleWindowsPSResourceString -Value $Resource.ProjectUri
        icon_uri = ConvertTo-AnsibleWindowsPSResourceString -Value $Resource.IconUri
        release_notes = ConvertTo-AnsibleWindowsPSResourceString -Value $Resource.ReleaseNotes
        tags = @($Resource.Tags | Where-Object { $_ } | ForEach-Object { $_.ToString() })
        dependencies = $dependencies
    }
}

Export-ModuleMember -Function Import-AnsibleWindowsPSResourceGet, Assert-AnsibleWindowsPSResourceVersion, ConvertTo-AnsibleWindowsPSResourceRepositoryInfo, `
    ConvertTo-AnsibleWindowsPSResourceInfo, Get-AnsibleWindowsPSResourceVersionString
