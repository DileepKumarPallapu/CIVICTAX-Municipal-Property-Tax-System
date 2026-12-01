[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$CsvPath,
    [Parameter(Mandatory = $true)]
    [string]$TargetOrg,
    [Parameter(Mandatory = $true)]
    [string]$ExpectedOrgId,
    [switch]$Apply,
    [string]$Confirmation
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'CivicTax.Mapping.Common.ps1')

try {
    $result = Get-CivicTaxMappingPreflight -CsvPath $CsvPath `
        -TargetOrg $TargetOrg -ExpectedOrgId $ExpectedOrgId
    Write-Output ('Preflight: PASS (' + $result.Rows.Count + ' mapping rows)')
    Write-Output ('Planned inserts=' + $result.PlannedInserts +
        ', updates=' + $result.PlannedUpdates +
        ', unchanged=' + $result.Unchanged)

    if (-not $Apply) {
        Write-Output 'Dry run only. No Salesforce records were changed.'
        exit 0
    }

    if (-not $result.WriteGuardsReady) {
        throw 'Write blocked: the live Salesforce org must have the active Contact mapping trigger and unique Contact ID field.'
    }

    $requiredConfirmation = 'APPLY CIVICTAX MAPPINGS TO ' + $result.TargetOrgId
    if ($Confirmation -cne $requiredConfirmation) {
        throw "Write blocked: pass -Confirmation '$requiredConfirmation' only after approving every CSV row and its target org."
    }

    if ($result.PlannedInserts + $result.PlannedUpdates -eq 0) {
        Write-Output 'No record changes are required.'
        exit 0
    }

    $apexPath = Join-Path $env:TEMP (
        'civictax-mapping-' + [guid]::NewGuid().ToString('N') + '.apex'
    )
    try {
        $apex = New-CivicTaxMappingAnonymousApex -Rows $result.Rows
        [System.IO.File]::WriteAllText(
            $apexPath,
            $apex,
            [System.Text.UTF8Encoding]::new($false)
        )
        $execution = Invoke-CivicTaxSfJson @(
            'apex', 'run', '--file', $apexPath,
            '--target-org', $TargetOrg, '--json'
        )
        if (-not $execution.result.success) {
            throw 'Salesforce rejected the all-or-none mapping transaction.'
        }

        Write-Output (
            'Approved all-or-none mapping transaction completed. Rows=' +
            ($result.PlannedInserts + $result.PlannedUpdates)
        )
    } finally {
        if (Test-Path -LiteralPath $apexPath) {
            Remove-Item -LiteralPath $apexPath -Force
        }
    }
} catch {
    Write-Error ('Mapping execution: BLOCKED/FAILED - ' + $_.Exception.Message)
    exit 1
}
