[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$CsvPath,
    [Parameter(Mandatory = $true)]
    [string]$TargetOrg,
    [Parameter(Mandatory = $true)]
    [string]$ExpectedOrgId
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'CivicTax.Mapping.Common.ps1')

try {
    $result = Get-CivicTaxMappingPreflight -CsvPath $CsvPath `
        -TargetOrg $TargetOrg -ExpectedOrgId $ExpectedOrgId
    Write-Output ('Preflight: PASS (' + $result.Rows.Count + ' mapping rows; no records changed)')
    Write-Output ('Planned inserts=' + $result.PlannedInserts +
        ', updates=' + $result.PlannedUpdates +
        ', unchanged=' + $result.Unchanged)
    if ($result.WriteGuardsReady) {
        Write-Output 'Write guards: PASS (active mapping trigger and unique Contact ID field verified)'
    } else {
        Write-Output 'Write guards: BLOCKED (deploy the active mapping trigger and unique Contact ID field before applying mappings)'
    }
} catch {
    Write-Error ('Preflight: FAIL - ' + $_.Exception.Message)
    exit 1
}
