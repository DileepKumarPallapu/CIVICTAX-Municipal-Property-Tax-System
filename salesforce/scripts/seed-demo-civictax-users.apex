// Safe mapping administration for existing CivicTax accounts and Contact records.
// No Contact is created. Dry-run is the default. Do not enable writes before approval.
Boolean APPLY_CHANGES = false;
Boolean CONFIRM_APPROVED_MAPPINGS = false;
String EXPECTED_ORG_ID = 'REPLACE_WITH_APPROVED_NONPRODUCTION_ORG_ID';

// Add only identities and Contact IDs independently verified by an administrator.
// UPSERT activates or updates a mapping. DEACTIVATE preserves the Contact link.
List<Map<String, String>> requestedChanges = new List<Map<String, String>>{
    new Map<String, String>{
        'action' => 'UPSERT',
        'civicTaxId' => 'REPLACE_WITH_APPROVED_CIVICTAX_ID',
        'contactId' => 'REPLACE_WITH_VERIFIED_18_CHAR_CONTACT_ID',
        'role' => 'CITIZEN'
    }
    // Example deactivation:
    // new Map<String, String>{
    //     'action' => 'DEACTIVATE',
    //     'civicTaxId' => 'REPLACE_WITH_APPROVED_CIVICTAX_ID'
    // }
};

Organization targetOrg = [
    SELECT Id, IsSandbox, OrganizationType
    FROM Organization
    LIMIT 1
];
System.assertEquals(
    EXPECTED_ORG_ID,
    String.valueOf(targetOrg.Id),
    'The target Salesforce org does not match the approved org.'
);
System.assert(
    targetOrg.IsSandbox || targetOrg.OrganizationType == 'Developer Edition',
    'This mapping script is restricted to a sandbox or Developer Edition org.'
);
System.assert(
    !APPLY_CHANGES || CONFIRM_APPROVED_MAPPINGS,
    'Both write flags require explicit administrator approval of every mapping.'
);
System.assert(!requestedChanges.isEmpty(), 'Provide at least one approved mapping change.');

Set<String> civicTaxIds = new Set<String>();
Set<String> contactIdTexts = new Set<String>();
Map<String, Map<String, String>> changeByCivicTaxId = new Map<String, Map<String, String>>();
Map<String, Id> contactIdByCivicTaxId = new Map<String, Id>();
Set<String> allowedRoles = new Set<String>{ 'CITIZEN', 'OFFICER', 'ADMIN' };

for (Map<String, String> change : requestedChanges) {
    String action = change.get('action') == null ? '' : change.get('action').trim().toUpperCase();
    String civicTaxId = change.get('civicTaxId') == null ? '' : change.get('civicTaxId').trim();
    System.assert(
        action == 'UPSERT' || action == 'DEACTIVATE',
        'Each mapping action must be UPSERT or DEACTIVATE.'
    );
    System.assert(
        String.isNotBlank(civicTaxId) && !civicTaxId.startsWith('REPLACE_') && civicTaxId.length() <= 80,
        'Enter an approved CivicTax identity ID.'
    );
    System.assert(
        !changeByCivicTaxId.containsKey(civicTaxId),
        'A CivicTax identity may appear only once in the requested batch.'
    );
    changeByCivicTaxId.put(civicTaxId, change);
    civicTaxIds.add(civicTaxId);

    if (action == 'UPSERT') {
        String contactIdText = change.get('contactId') == null ? '' : change.get('contactId').trim();
        String role = change.get('role') == null ? '' : change.get('role').trim().toUpperCase();
        System.assertEquals(
            18,
            contactIdText.length(),
            'UPSERT requires the real, verified 18-character Salesforce Contact ID.'
        );
        System.assert(
            allowedRoles.contains(role),
            'Role must be CITIZEN, OFFICER, or ADMIN.'
        );

        Id contactId = null;
        try {
            contactId = Id.valueOf(contactIdText);
        } catch (Exception ex) {
            System.assert(false, 'The supplied Contact ID is invalid.');
        }
        System.assertNotEquals(null, contactId, 'The supplied Contact ID is invalid.');
        System.assertEquals(
            Contact.SObjectType,
            contactId.getSObjectType(),
            'The supplied Salesforce ID must identify a Contact.'
        );
        String canonicalContactId = String.valueOf(contactId);
        System.assert(
            !contactIdTexts.contains(canonicalContactId),
            'A Contact may be assigned to only one CivicTax identity in this batch.'
        );
        contactIdTexts.add(canonicalContactId);
        contactIdByCivicTaxId.put(civicTaxId, contactId);
    }
}

Map<Id, Contact> contactsById = new Map<Id, Contact>();
if (!contactIdByCivicTaxId.isEmpty()) {
    Set<Id> contactIds = new Set<Id>(contactIdByCivicTaxId.values());
    contactsById = new Map<Id, Contact>([
        SELECT Id, Name, Email, Phone
        FROM Contact
        WHERE Id IN :contactIds
    ]);
}
System.assertEquals(
    contactIdByCivicTaxId.size(),
    contactsById.size(),
    'One or more supplied Contact IDs do not identify existing Contact records.'
);

Map<String, CivicTax_User__c> existingByCivicTaxId = new Map<String, CivicTax_User__c>();
for (CivicTax_User__c mapping : [
    SELECT Id, CivicTax_ID__c, Salesforce_Contact_ID__c, Full_Name__c,
           Email__c, Phone__c, Role__c, Account_Status__c
    FROM CivicTax_User__c
    WHERE CivicTax_ID__c IN :civicTaxIds
]) {
    System.assert(
        !existingByCivicTaxId.containsKey(mapping.CivicTax_ID__c),
        'Duplicate CivicTax identity mappings already exist; resolve them before proceeding.'
    );
    existingByCivicTaxId.put(mapping.CivicTax_ID__c, mapping);
}

Map<String, CivicTax_User__c> existingByContactId = new Map<String, CivicTax_User__c>();
if (!contactIdTexts.isEmpty()) {
    for (CivicTax_User__c mapping : [
        SELECT Id, CivicTax_ID__c, Salesforce_Contact_ID__c
        FROM CivicTax_User__c
        WHERE Salesforce_Contact_ID__c IN :contactIdTexts
    ]) {
        System.assert(
            !existingByContactId.containsKey(mapping.Salesforce_Contact_ID__c),
            'Duplicate Contact mappings already exist; resolve them before proceeding.'
        );
        existingByContactId.put(mapping.Salesforce_Contact_ID__c, mapping);
    }
}

List<CivicTax_User__c> changesToApply = new List<CivicTax_User__c>();
Integer insertCount = 0;
Integer updateCount = 0;
Integer deactivateCount = 0;

for (String civicTaxId : changeByCivicTaxId.keySet()) {
    Map<String, String> change = changeByCivicTaxId.get(civicTaxId);
    String action = change.get('action').trim().toUpperCase();
    CivicTax_User__c existing = existingByCivicTaxId.get(civicTaxId);

    if (action == 'DEACTIVATE') {
        System.assertNotEquals(
            null,
            existing,
            'DEACTIVATE requires an existing CivicTax identity mapping.'
        );
        if (existing.Account_Status__c != 'INACTIVE') {
            existing.Account_Status__c = 'INACTIVE';
            changesToApply.add(existing);
            updateCount++;
            deactivateCount++;
        }
        continue;
    }

    Id contactId = contactIdByCivicTaxId.get(civicTaxId);
    Contact linkedContact = contactsById.get(contactId);
    String contactIdText = String.valueOf(contactId);
    CivicTax_User__c otherMapping = existingByContactId.get(contactIdText);
    System.assert(
        otherMapping == null || otherMapping.CivicTax_ID__c == civicTaxId,
        'This Contact is already linked to a different CivicTax identity.'
    );

    CivicTax_User__c desired = existing == null
        ? new CivicTax_User__c(CivicTax_ID__c = civicTaxId)
        : existing;
    String role = change.get('role').trim().toUpperCase();
    Boolean changed = existing == null ||
        existing.Salesforce_Contact_ID__c != contactIdText ||
        existing.Full_Name__c != linkedContact.Name ||
        existing.Email__c != linkedContact.Email ||
        existing.Phone__c != linkedContact.Phone ||
        existing.Role__c != role ||
        existing.Account_Status__c != 'ACTIVE';

    if (changed) {
        desired.Salesforce_Contact_ID__c = contactIdText;
        desired.Full_Name__c = linkedContact.Name;
        desired.Email__c = linkedContact.Email;
        desired.Phone__c = linkedContact.Phone;
        desired.Role__c = role;
        desired.Account_Status__c = 'ACTIVE';
        changesToApply.add(desired);
        if (existing == null) {
            insertCount++;
        } else {
            updateCount++;
        }
    }
}

System.debug(
    'Mapping preflight complete. Planned inserts=' + insertCount +
    ', updates=' + updateCount +
    ', deactivations=' + deactivateCount +
    ', unchanged=' + (requestedChanges.size() - changesToApply.size()) + '.'
);
if (APPLY_CHANGES && !changesToApply.isEmpty()) {
    upsert changesToApply CivicTax_ID__c;
    System.debug('Approved identity mapping changes applied. No Contact records were created.');
} else {
    System.debug('Dry run only. No Salesforce records were changed.');
}
