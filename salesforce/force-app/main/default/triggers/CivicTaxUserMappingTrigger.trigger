trigger CivicTaxUserMappingTrigger on CivicTax_User__c (before insert, before update) {
    Set<String> contactIdTexts = new Set<String>();
    Map<String, CivicTax_User__c> incomingByContactId = new Map<String, CivicTax_User__c>();
    Set<Id> mappingsBeingUpdated = new Set<Id>();

    if (Trigger.isUpdate) {
        mappingsBeingUpdated.addAll(Trigger.newMap.keySet());
    }

    for (CivicTax_User__c mapping : Trigger.new) {
        String contactIdText = mapping.Salesforce_Contact_ID__c;
        if (String.isBlank(contactIdText)) {
            continue;
        }

        if (contactIdText.trim().length() != 18) {
            mapping.Salesforce_Contact_ID__c.addError(
                'Salesforce Contact mappings must use an 18-character Contact ID.'
            );
            continue;
        }

        Id contactId;
        try {
            contactId = Id.valueOf(contactIdText.trim());
        } catch (Exception ex) {
            mapping.Salesforce_Contact_ID__c.addError(
                'Salesforce Contact mapping must contain a valid Contact ID.'
            );
            continue;
        }

        if (contactId.getSObjectType() != Contact.SObjectType) {
            mapping.Salesforce_Contact_ID__c.addError(
                'Salesforce Contact mapping must identify a Contact.'
            );
            continue;
        }

        String canonicalContactId = String.valueOf(contactId);
        mapping.Salesforce_Contact_ID__c = canonicalContactId;
        contactIdTexts.add(canonicalContactId);

        CivicTax_User__c firstMapping = incomingByContactId.get(canonicalContactId);
        if (firstMapping != null) {
            firstMapping.Salesforce_Contact_ID__c.addError(
                'A Salesforce Contact can be linked to only one CivicTax account.'
            );
            mapping.Salesforce_Contact_ID__c.addError(
                'A Salesforce Contact can be linked to only one CivicTax account.'
            );
        } else {
            incomingByContactId.put(canonicalContactId, mapping);
        }
    }

    if (contactIdTexts.isEmpty()) {
        return;
    }

    Set<Id> suppliedContactIds = new Set<Id>();
    for (String contactIdText : contactIdTexts) {
        suppliedContactIds.add(Id.valueOf(contactIdText));
    }
    Set<Id> existingContactIds = new Map<Id, Contact>([
        SELECT Id
        FROM Contact
        WHERE Id IN :suppliedContactIds
    ]).keySet();

    for (CivicTax_User__c mapping : Trigger.new) {
        String contactIdText = mapping.Salesforce_Contact_ID__c;
        if (String.isNotBlank(contactIdText) &&
            incomingByContactId.containsKey(contactIdText) &&
            !existingContactIds.contains(Id.valueOf(contactIdText))) {
            mapping.Salesforce_Contact_ID__c.addError(
                'The mapped Salesforce Contact does not exist.'
            );
        }
    }

    for (CivicTax_User__c existingMapping : [
        SELECT Id, Salesforce_Contact_ID__c
        FROM CivicTax_User__c
        WHERE Salesforce_Contact_ID__c IN :contactIdTexts
    ]) {
        if (mappingsBeingUpdated.contains(existingMapping.Id)) {
            continue;
        }

        String existingContactIdText;
        try {
            existingContactIdText = String.valueOf(
                Id.valueOf(existingMapping.Salesforce_Contact_ID__c.trim())
            );
        } catch (Exception ex) {
            continue;
        }
        CivicTax_User__c incomingMapping =
            incomingByContactId.get(existingContactIdText);
        if (incomingMapping != null) {
            incomingMapping.Salesforce_Contact_ID__c.addError(
                'A Salesforce Contact can be linked to only one CivicTax account.'
            );
        }
    }
}
