$script:CivicTaxAllowedRoles = @('CITIZEN', 'OFFICER', 'ADMIN')
$script:CivicTaxAllowedStatuses = @('ACTIVE', 'INACTIVE', 'SUSPENDED', 'PENDING')

function Invoke-CivicTaxSfJson {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    $output = & sf @Arguments 2>$null
    if ($LASTEXITCODE -ne 0) {
        throw "Salesforce CLI operation failed (exit code $LASTEXITCODE)."
    }

    try {
        return ($output -join "`n") | ConvertFrom-Json
    } catch {
        throw 'Salesforce CLI returned an unreadable JSON response.'
    }
}

function Invoke-CivicTaxSoql {
    param(
        [Parameter(Mandatory = $true)]
        [string]$TargetOrg,
        [Parameter(Mandatory = $true)]
        [string]$Query
    )

    $response = Invoke-CivicTaxSfJson @(
        'data', 'query', '--target-org', $TargetOrg,
        '--query', $Query, '--json'
    )
    return @($response.result.records)
}

function ConvertTo-CivicTaxSoqlList {
    param([string[]]$Values)
    return (($Values | ForEach-Object { "'" + $_ + "'" }) -join ',')
}

function Get-CivicTaxMappingPreflight {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CsvPath,
        [Parameter(Mandatory = $true)]
        [string]$TargetOrg,
        [Parameter(Mandatory = $true)]
        [string]$ExpectedOrgId
    )

    $resolvedCsvPath = (Resolve-Path -LiteralPath $CsvPath -ErrorAction Stop).Path
    $importedRows = @(Import-Csv -LiteralPath $resolvedCsvPath -ErrorAction Stop)
    if ($importedRows.Count -eq 0) {
        throw 'The mapping CSV has a header but no mapping rows.'
    }
    if ($importedRows.Count -gt 100) {
        throw 'A mapping batch is limited to 100 rows; split it into separately reviewed batches.'
    }

    $requiredColumns = @(
        'CivicTax_ID__c',
        'Salesforce_Contact_ID__c',
        'Role__c',
        'Account_Status__c'
    )
    $actualColumns = @($importedRows[0].PSObject.Properties.Name)
    foreach ($column in $requiredColumns) {
        if ($actualColumns -notcontains $column) {
            throw "Mapping CSV is missing required column $column."
        }
    }

    $normalizedRows = New-Object 'System.Collections.Generic.List[object]'
    $seenCivicTaxIds = @{}
    $seenContactIds = @{}
    foreach ($row in $importedRows) {
        $civicTaxId = ([string]$row.CivicTax_ID__c).Trim()
        $contactId = ([string]$row.Salesforce_Contact_ID__c).Trim()
        $role = ([string]$row.Role__c).Trim().ToUpperInvariant()
        $status = ([string]$row.Account_Status__c).Trim().ToUpperInvariant()

        if ($civicTaxId -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$') {
            throw 'Each CivicTax identity must be a non-placeholder ID of 1-80 safe characters.'
        }
        if ($contactId -notmatch '^003[A-Za-z0-9]{15}$') {
            throw 'Each row requires a real 18-character Salesforce Contact ID beginning with 003.'
        }
        if ($script:CivicTaxAllowedRoles -notcontains $role) {
            throw 'Role must be CITIZEN, OFFICER, or ADMIN.'
        }
        if ($script:CivicTaxAllowedStatuses -notcontains $status) {
            throw 'Status must match the Salesforce CivicTax user status picklist.'
        }
        if ($seenCivicTaxIds.ContainsKey($civicTaxId)) {
            throw 'A CivicTax identity appears more than once in the CSV.'
        }
        if ($seenContactIds.ContainsKey($contactId.ToLowerInvariant())) {
            throw 'A Contact appears more than once in the CSV.'
        }

        $seenCivicTaxIds[$civicTaxId] = $true
        $seenContactIds[$contactId.ToLowerInvariant()] = $true
        $normalizedRows.Add([pscustomobject]@{
            CivicTaxId = $civicTaxId
            ContactId = $contactId
            Role = $role
            Status = $status
        })
    }

    $org = Invoke-CivicTaxSfJson @(
        'org', 'display', '--target-org', $TargetOrg, '--json'
    )
    if ($ExpectedOrgId -notmatch '^00D[A-Za-z0-9]{15}$' -or
        $org.result.id -ne $ExpectedOrgId) {
        throw 'The selected Salesforce org does not match the approved CivicTax org ID.'
    }

    $organizationRows = Invoke-CivicTaxSoql -TargetOrg $TargetOrg -Query `
        'SELECT Id, IsSandbox, OrganizationType FROM Organization'
    if ($organizationRows.Count -ne 1 -or
        (-not $organizationRows[0].IsSandbox -and
         $organizationRows[0].OrganizationType -ne 'Developer Edition')) {
        throw 'Mapping scripts are restricted to the approved org when it is a sandbox or Developer Edition.'
    }

    $description = Invoke-CivicTaxSfJson @(
        'sobject', 'describe', '--sobject', 'CivicTax_User__c',
        '--target-org', $TargetOrg, '--json'
    )
    $fields = @{}
    foreach ($field in $description.result.fields) {
        $fields[$field.name] = $field
    }
    if (-not $fields.ContainsKey('CivicTax_ID__c') -or
        -not $fields['CivicTax_ID__c'].unique -or
        -not $fields['CivicTax_ID__c'].externalId) {
        throw 'The target org is missing the unique CivicTax identity external ID required for mapping upserts.'
    }

    $contactIdList = ConvertTo-CivicTaxSoqlList @($normalizedRows | ForEach-Object ContactId)
    $contactRecords = Invoke-CivicTaxSoql -TargetOrg $TargetOrg -Query `
        "SELECT Id FROM Contact WHERE Id IN ($contactIdList)"
    if ($contactRecords.Count -ne $normalizedRows.Count) {
        throw 'One or more supplied Contact IDs do not identify existing Contact records.'
    }

    $canonicalContactIds = @{}
    foreach ($contact in $contactRecords) {
        $canonicalContactIds[$contact.Id.ToLowerInvariant()] = $contact.Id
    }
    foreach ($mapping in $normalizedRows) {
        $canonical = $canonicalContactIds[$mapping.ContactId.ToLowerInvariant()]
        if (-not $canonical) {
            throw 'A supplied Contact ID could not be resolved to a Salesforce Contact.'
        }
        $mapping.ContactId = $canonical
    }

    $civicTaxIdList = ConvertTo-CivicTaxSoqlList @($normalizedRows | ForEach-Object CivicTaxId)
    $canonicalContactList = ConvertTo-CivicTaxSoqlList @($normalizedRows | ForEach-Object ContactId)
    $existingMappings = Invoke-CivicTaxSoql -TargetOrg $TargetOrg -Query `
        "SELECT CivicTax_ID__c, Salesforce_Contact_ID__c, Role__c, Account_Status__c FROM CivicTax_User__c WHERE CivicTax_ID__c IN ($civicTaxIdList) OR Salesforce_Contact_ID__c IN ($canonicalContactList)"

    $existingByIdentity = @{}
    $existingByContact = @{}
    foreach ($existing in $existingMappings) {
        if ($existing.CivicTax_ID__c) {
            $existingByIdentity[$existing.CivicTax_ID__c] = $existing
        }
        if ($existing.Salesforce_Contact_ID__c) {
            $contactKey = $existing.Salesforce_Contact_ID__c.ToLowerInvariant()
            if ($existingByContact.ContainsKey($contactKey) -and
                $existingByContact[$contactKey].CivicTax_ID__c -ne $existing.CivicTax_ID__c) {
                throw 'The org already contains a Contact linked to multiple CivicTax identities; resolve it manually.'
            }
            $existingByContact[$contactKey] = $existing
        }
    }

    $inserts = 0
    $updates = 0
    $unchanged = 0
    foreach ($mapping in $normalizedRows) {
        $byContact = $existingByContact[$mapping.ContactId.ToLowerInvariant()]
        if ($byContact -and $byContact.CivicTax_ID__c -ne $mapping.CivicTaxId) {
            throw 'A Contact is already associated with a different CivicTax identity.'
        }

        $byIdentity = $existingByIdentity[$mapping.CivicTaxId]
        if (-not $byIdentity) {
            $inserts++
        } elseif (
            $byIdentity.Salesforce_Contact_ID__c -eq $mapping.ContactId -and
            $byIdentity.Role__c -eq $mapping.Role -and
            $byIdentity.Account_Status__c -eq $mapping.Status
        ) {
            $unchanged++
        } else {
            $updates++
        }
    }

    $triggerQuery = [uri]::EscapeDataString(
        "SELECT Name, Status FROM ApexTrigger WHERE Name = 'CivicTaxUserMappingTrigger'"
    )
    $triggerResponse = Invoke-CivicTaxSfJson @(
        'api', 'request', 'rest',
        "/services/data/v68.0/tooling/query/?q=$triggerQuery",
        '--method', 'GET', '--target-org', $TargetOrg, '--json'
    )
    $triggerRecords = @($triggerResponse.result.body.records)
    $triggerActive = $triggerRecords.Count -eq 1 -and
        $triggerRecords[0].Status -eq 'Active'
    $contactUnique = $fields.ContainsKey('Salesforce_Contact_ID__c') -and
        [bool]$fields['Salesforce_Contact_ID__c'].unique

    return [pscustomobject]@{
        TargetOrg = $TargetOrg
        TargetOrgId = $org.result.id
        Rows = @($normalizedRows)
        PlannedInserts = $inserts
        PlannedUpdates = $updates
        Unchanged = $unchanged
        MappingTriggerActive = $triggerActive
        ContactIdFieldUnique = $contactUnique
        WriteGuardsReady = ($triggerActive -and $contactUnique)
    }
}

function New-CivicTaxMappingAnonymousApex {
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Rows
    )

    $lines = New-Object 'System.Collections.Generic.List[string]'
    $lines.Add('List<CivicTax_User__c> mappings = new List<CivicTax_User__c>();')
    foreach ($row in $Rows) {
        $lines.Add(
            "mappings.add(new CivicTax_User__c(CivicTax_ID__c='$($row.CivicTaxId)', Salesforce_Contact_ID__c='$($row.ContactId)', Role__c='$($row.Role)', Account_Status__c='$($row.Status)'));"
        )
    }
    $lines.Add(
        'Database.UpsertResult[] results = Database.upsert(mappings, CivicTax_User__c.Fields.CivicTax_ID__c, true);'
    )
    $lines.Add(
        "System.debug('CivicTax mapping batch applied. Rows=' + results.size());"
    )
    return ($lines -join "`r`n") + "`r`n"
}
